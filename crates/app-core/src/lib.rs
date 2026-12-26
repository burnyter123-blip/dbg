mod activity;
mod agent_tools;
mod card;
mod catalog;
mod client;
mod console;
mod control;
mod ffi;
mod flasher;
#[cfg(feature = "http")]
mod http;
mod hub;
#[cfg(feature = "http")]
mod mcp;
mod payloads;
mod pipe;
mod screen;
mod serial;
mod share;
#[cfg(feature = "simulator")]
pub mod simulator;
mod text;
mod tools;
mod writer;

use activity::Activity;
use control::Control;
use hub::Hub;
use pipe::{Pipe, PipeEvent};
use rdbg_proto::Request;
use screen::{Seen, Watching};
use serde_json::{Value, json};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use text::clean_terminal;
use writer::Writer;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Channel {
    Control,
    Data,
}

#[derive(Debug, Clone)]
pub enum Outgoing {
    Write { channel: Channel, id: u64, bytes: Vec<u8> },
    StartData,
    Event(Value),
    Picture { width: u32, height: u32, rgba: Vec<u8> },
}

pub type Sink = Arc<dyn Fn(Outgoing) + Send + Sync>;

pub struct Core {
    sink: Sink,
    hub: Arc<Hub>,
    control: Control,
    data: Arc<Writer>,
    pipe: Pipe,
    activity: Activity,
    status: Mutex<Value>,
    chosen_system: Mutex<Value>,
    buttons_held: AtomicU32,
    screen_access: AtomicBool,
    seen: Mutex<Vec<Seen>>,
    watching: Mutex<Option<Watching>>,
    #[cfg(feature = "http")]
    http: tokio::sync::Mutex<Option<http::HttpServer>>,
}

impl Core {
    pub fn new(sink: Sink) -> Arc<Core> {
        let hub = Arc::new(Hub::default());
        let data = Writer::new(Channel::Data, sink.clone());
        Arc::new(Core {
            control: Control::new(sink.clone()),
            pipe: Pipe::spawn(hub.clone(), data.clone(), sink.clone()),
            activity: Activity::new(sink.clone()),
            status: Mutex::new(Value::Null),
            chosen_system: Mutex::new(Value::Null),
            buttons_held: AtomicU32::new(0),
            screen_access: AtomicBool::new(false),
            seen: Mutex::default(),
            watching: Mutex::new(None),
            #[cfg(feature = "http")]
            http: tokio::sync::Mutex::new(None),
            data,
            hub,
            sink,
        })
    }

    pub fn link_up(self: &Arc<Self>, payload: usize) {
        self.control.up(payload);
        self.data.up(payload);
        self.pipe.send(PipeEvent::Up);
        let core = self.clone();
        tokio::spawn(async move {
            if let Err(problem) = core.refresh_status().await {
                core.event(json!({"event": "device_problem", "message": problem}));
            }
        });
    }

    pub fn link_down(&self) {
        self.control.down();
        self.data.down();
        self.pipe.send(PipeEvent::Down);
        self.buttons_held.store(0, Ordering::SeqCst);
        self.set_status(Value::Null);
    }

    pub fn data_started(&self) {
        self.pipe.send(PipeEvent::Started);
    }

    pub fn written(&self, id: u64, success: bool) {
        self.control.writer.written(id, success);
        self.data.written(id, success);
    }

    pub fn received(self: &Arc<Self>, channel: Channel, bytes: &[u8]) {
        match channel {
            Channel::Data => self.pipe.send(PipeEvent::Bytes(bytes.to_vec())),
            Channel::Control => {
                for event in self.control.received(bytes) {
                    self.device_event(event);
                }
            }
        }
    }

    fn event(&self, event: Value) {
        (self.sink)(Outgoing::Event(event));
    }

    fn set_status(&self, status: Value) {
        if let Some(connected) = status.get("agent_connected").and_then(Value::as_bool) {
            self.pipe.send(PipeEvent::Agent(connected));
        }
        *self.status.lock().unwrap() = status.clone();
        self.event(json!({"event": "device", "status": status}));
    }

    fn device_event(self: &Arc<Self>, event: Value) {
        let mut status = self.status.lock().unwrap().clone();
        match event.get("event").and_then(Value::as_str) {
            Some(name @ ("agent_connected" | "agent_disconnected")) => {
                let connected = name == "agent_connected";
                if connected {
                    self.pipe.send(PipeEvent::Opened);
                }
                self.pipe.send(PipeEvent::Agent(connected));
                if status.is_object() {
                    status["agent_connected"] = json!(connected);
                    self.set_status(status);
                }
                if connected {
                    let core = self.clone();
                    tokio::spawn(async move { core.refresh_status().await });
                }
            }
            Some("mode_changed") if status.is_object() => {
                for key in ["os", "layout"] {
                    if let Some(value) = event.get(key) {
                        status[key] = value.clone();
                    }
                }
                self.set_status(status);
            }
            Some("network_changed") if status.is_object() => {
                status["network"] = event["network"].clone();
                self.set_status(status);
            }
            Some("data_limit") => {
                if let Some(bytes) = event["bytes"].as_u64() {
                    self.data.allow(bytes);
                }
            }
            None if event.get("error").is_some() => {
                self.event(json!({"event": "device_problem", "message": event["error"]}));
            }
            _ => {}
        }
    }

    async fn device_request(&self, method: &str, params: Value) -> Result<Value, String> {
        self.control.request(method, params).await
    }

    async fn refresh_status(&self) -> Result<Value, String> {
        let status = self.device_request("get_status", json!({})).await?;
        self.set_status(status.clone());
        Ok(status)
    }

    pub async fn request(self: &Arc<Self>, method: &str, params: Value) -> Result<Value, String> {
        let text = |key: &str| {
            params
                .get(key)
                .and_then(Value::as_str)
                .map(str::to_string)
                .ok_or_else(|| format!("missing `{key}`"))
        };
        let number = |key: &str| {
            params
                .get(key)
                .and_then(Value::as_u64)
                .ok_or_else(|| format!("missing `{key}`"))
        };
        match method {
            "call_tool" => {
                let arguments = params.get("arguments").cloned().unwrap_or(json!({}));
                let output = self.call_tool(&text("source")?, &text("name")?, &arguments).await?;
                if output.images.is_empty() {
                    return Ok(Value::from(output.text));
                }
                let images: Value = output
                    .images
                    .into_iter()
                    .map(|image| json!({"media_type": image.media_type, "data": image.base64}))
                    .collect();
                Ok(json!({"text": output.text, "images": images}))
            }
            "live_input" => self.inject_hid(&params).await.map(Value::from),
            "screens" | "screen_start" | "screen_stop" | "screen_pointer" | "set_screen_access" => {
                self.screen_request(method, &params).await
            }
            "release_mouse" => self.release_mouse().await.map(|()| Value::Null),
            "refresh_status" => self.refresh_status().await,
            "set_network" | "scan_wifi" | "join_wifi" | "forget_wifi" => {
                self.device_request(method, params).await
            }
            "list_images" => self.list_images().await,
            "catalog" => Ok(catalog::all().clone()),
            "choose_system" => self.choose_system(&params).await.map(|()| Value::Null),
            "console_open" | "console_sign_in" | "console_password" => {
                self.console_request(method, &params).await
            }
            "share_open" => self.open_share(&params).await,
            "unlock_volume" => self.unlock_volume(&params).await,
            "reset_password" => self.reset_password(&params).await,
            "type_steps" => {
                let work = self.type_steps(&params["steps"]);
                self.activity
                    .run("operator", "type_steps", &params, work)
                    .await
                    .map(Value::from)
            }
            "follow_command" => {
                let command = text("command")?;
                let (stream, sink) = (number("stream")?, self.sink.clone());
                let watches = params["watch"].as_bool().unwrap_or(false);
                let mut lines = text::Lines::default();
                let show = move |data: &[u8]| {
                    let lines = lines.push(data);
                    if !lines.is_empty() {
                        let event = json!({"event": "lines", "stream": stream, "lines": lines});
                        sink(Outgoing::Event(event));
                    }
                };
                let client = self.hub.client()?;
                let code = std::sync::Mutex::new(None);
                let work = async {
                    let ended = client.exec_live("sh", &command, show).await?;
                    *code.lock().unwrap() = ended;
                    Ok(match ended {
                        Some(code) => format!("Exit code: {code}"),
                        None => "Killed".to_string(),
                    })
                };
                let source = if watches { activity::WATCHER } else { "operator" };
                let arguments = json!({"command": command});
                self.activity.run(source, "run_command", &arguments, work).await?;
                Ok(json!(code.into_inner().unwrap()))
            }
            "list_directory" => {
                let entries = self.hub.client()?.list_directory(&text("path")?).await?;
                Ok(entries
                    .into_iter()
                    .map(|entry| {
                        let stat = entry.stat;
                        json!({
                            "name": entry.name,
                            "directory": stat.as_ref().is_some_and(|s| s.is_dir),
                            "size": stat.as_ref().map(|s| s.size),
                            "modified": stat.as_ref().and_then(|s| s.modified),
                        })
                    })
                    .collect())
            }
            "session_open" => {
                let shell = text("shell")?;
                let size = |key: &str| params[key].as_u64().map(|n| n.clamp(2, 500) as u16);
                let terminal = size("cols").zip(size("rows"));
                let client = self.hub.client()?;
                let open = async { Ok(client.open_session(&shell, None, terminal).await?.to_string()) };
                let arguments = json!({"shell": shell});
                let session = self.activity.run("operator", "session_open", &arguments, open).await?;
                let session: u32 = session.parse().map_err(|_| "bad session id".to_string())?;
                Ok(json!(session))
            }
            "session_write" => {
                let session = number("session")? as u32;
                let input = text("input")?;
                let client = self.hub.client()?;
                if params["keys"] == true {
                    for line in client.typed_lines(session, input.as_bytes()) {
                        let arguments = json!({"session": session, "input": line});
                        let typed = async { Ok(String::new()) };
                        self.activity.run("operator", "session_send", &arguments, typed).await?;
                    }
                    let data = input.into_bytes();
                    return client.request(Request::SessionWrite { session, data }).await.map(|_| Value::Null);
                }
                let arguments = json!({"session": session, "input": input});
                let write = async {
                    let data = input.into_bytes();
                    client.request(Request::SessionWrite { session, data }).await.map(|_| String::new())
                };
                self.activity.run("operator", "session_send", &arguments, write).await.map(Value::from)
            }
            "session_resize" => {
                let size = |key: &str| number(key).map(|n| n.clamp(2, 500) as u16);
                let (session, cols, rows) = (number("session")? as u32, size("cols")?, size("rows")?);
                self.hub.client()?.resize_session(session, cols, rows).await.map(|()| Value::Null)
            }
            "session_read" => {
                let session = number("session")? as u32;
                let wait = Duration::from_millis(number("wait_ms")?);
                let is_raw = params["raw"] == true;
                let idle = Duration::from_millis(if is_raw { 10 } else { 60 });
                let out = self.hub.client()?.read_session(session, idle, wait).await?;
                let ended = json!({"ended": out.exited.is_some(), "code": out.exited.flatten()});
                if is_raw {
                    let data = base64::Engine::encode(&base64::engine::general_purpose::STANDARD, &out.data);
                    return Ok(json!({"data": data, "ended": ended["ended"], "code": ended["code"]}));
                }
                let mut text = clean_terminal(&out.data);
                if out.data.ends_with(b" ") {
                    text.push(' ');
                }
                Ok(json!({"text": text, "ended": ended["ended"], "code": ended["code"]}))
            }
            "session_close" => {
                let session = number("session")? as u32;
                self.hub.client()?.close_session(session).await.map(|()| Value::Null)
            }
            "stop_all" => {
                self.activity.stop_all();
                self.release_mouse().await?;
                Ok(Value::Null)
            }
            #[cfg(feature = "http")]
            "new_token" => new_token().map(Value::from),
            #[cfg(feature = "http")]
            "mcp_start" => {
                let port = u16::try_from(number("port")?).map_err(|_| "bad port".to_string())?;
                let token = text("token")?;
                let mut http = self.http.lock().await;
                if let Some(old) = http.take() {
                    old.stop().await;
                }
                let server = http::HttpServer::start(self.clone(), port, &token).await?;
                let port = server.port;
                *http = Some(server);
                Ok(json!({"port": port}))
            }
            #[cfg(feature = "http")]
            "mcp_stop" => {
                if let Some(server) = self.http.lock().await.take() {
                    server.stop().await;
                }
                Ok(Value::Null)
            }
            other => Err(format!("unknown method `{other}`")),
        }
    }
}

#[cfg(feature = "http")]
fn new_token() -> Result<String, String> {
    let mut bytes = [0u8; 32];
    getrandom::fill(&mut bytes).map_err(|e| format!("no random numbers: {e}"))?;
    Ok(text::hex(&bytes))
}

use crate::{Channel, catalog};
use crate::control::{decode, encode};
use rdbg_agent::conn::{Pretend, serve_as};
use serde_json::{Value, json};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt, DuplexStream, ReadHalf, WriteHalf};
use tokio::sync::mpsc;

mod network;

#[derive(Debug, Clone)]
pub enum FromDevice {
    Notify { channel: Channel, bytes: Vec<u8> },
    Written(u64),
    Closed,
    Log(String),
    Typed(String),
}

pub type DeviceSink = Arc<dyn Fn(FromDevice) + Send + Sync>;

#[derive(Debug, Clone, Copy)]
pub struct Options {
    pub payload: usize,
    pub bytes_per_second: Option<u32>,
    pub sd_card: bool,
}

const RESET_BYTES: usize = 65537;
const USB_BUFFER: usize = 4096;
const DATA_BUFFER: u64 = 16384;
const RESCUE_IMAGE: &str = "rescue";
const IMAGES: [(&str, u64, bool); 3] = [
    ("rescue.iso", 160_432_128, false),
    ("ubuntu-24-04.iso", 6_114_656_256, true),
    ("win11.iso", 5_819_484_160, false),
];
const RESCUE_TIME: Duration = Duration::from_secs(5);
const JOINING_TIME: Duration = Duration::from_millis(900);
const SCAN_TIME: Duration = Duration::from_millis(700);

fn is_key(name: &str) -> bool {
    const NAMES: &[&str] = &[
        "ctrl", "shift", "alt", "gui", "win", "super", "rctrl", "rshift", "altgr", "ralt", "rgui",
        "enter", "esc", "escape", "backspace", "tab", "space", "capslock", "printscreen",
        "scrolllock", "pause", "insert", "home", "pageup", "delete", "end", "pagedown", "right",
        "left", "down", "up", "numlock", "menu",
    ];
    NAMES.contains(&name)
        || matches!(name.as_bytes(), [b'a'..=b'z' | b'0'..=b'9'])
        || name.strip_prefix('f').and_then(|n| n.parse().ok()).is_some_and(|n| (1..=12).contains(&n))
}

const RESCUE_TOOLS: &str = include_str!("simulator/rescue.sh");
const RESCUE_NAMES: [&str; 14] = [
    "rescue", "rescue-job", "rescue-files", "rescue-copy", "rescue-share", "rescue-clone",
    "rescue-repair", "rescue-unlock", "rescue-passwd", "rescue-recover", "rescue-stress", "rescue-erase", "reboot", "poweroff",
];

struct RescuePc(PathBuf);

impl RescuePc {
    fn new() -> std::io::Result<RescuePc> {
        static NUMBER: AtomicU64 = AtomicU64::new(0);
        let number = NUMBER.fetch_add(1, Ordering::Relaxed);
        let folder = std::env::temp_dir().join(format!("rdbg-rescue-{}-{number}", std::process::id()));
        std::fs::create_dir_all(folder.join("jobs"))?;
        let pc = RescuePc(folder);
        for name in RESCUE_NAMES {
            let file = pc.0.join(name);
            std::fs::write(&file, RESCUE_TOOLS)?;
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                std::fs::set_permissions(&file, std::fs::Permissions::from_mode(0o700))?;
            }
        }
        Ok(pc)
    }
}

impl Drop for RescuePc {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

enum ToAgent {
    Write(Vec<u8>),
    Reset,
}

pub struct Simulator {
    sink: DeviceSink,
    options: Options,
    status: Mutex<Value>,
    subscribed: AtomicBool,
    resetting: AtomicBool,
    unanswered: AtomicBool,
    data_written: AtomicU64,
    data_limit: AtomicU64,
    caps_lock: AtomicBool,
    control: mpsc::UnboundedSender<(u64, Vec<u8>)>,
    to_agent: mpsc::UnboundedSender<ToAgent>,
    port: tokio::sync::Mutex<Option<WriteHalf<DuplexStream>>>,
    agent: Mutex<Option<tokio::task::JoinHandle<()>>>,
    rescue: Mutex<Option<RescuePc>>,
    network: Mutex<network::Network>,
}

impl Simulator {
    pub fn new(sink: DeviceSink, options: Options) -> Arc<Simulator> {
        let (control, control_rx) = mpsc::unbounded_channel();
        let (to_agent, to_agent_rx) = mpsc::unbounded_channel();
        let device = Arc::new(Simulator {
            sink,
            options,
            status: Mutex::new(json!({
                "os": "linux",
                "layout": "de",
                "agent_connected": false,
                "msc_image": "agent",
                "msc_as": "disk",
                "firmware": "simulator",
                "sd_present": options.sd_card,
                "layouts": if options.sd_card { catalog::keyboards() } else { Vec::new() },
                "network": network::Network::default().status(),
            })),
            subscribed: AtomicBool::new(false),
            resetting: AtomicBool::new(false),
            unanswered: AtomicBool::new(false),
            data_written: AtomicU64::new(0),
            data_limit: AtomicU64::new(0),
            caps_lock: AtomicBool::new(false),
            control,
            to_agent,
            port: tokio::sync::Mutex::new(None),
            agent: Mutex::new(None),
            rescue: Mutex::new(None),
            network: Mutex::default(),
        });
        tokio::spawn(device.clone().run_control(control_rx));
        tokio::spawn(device.clone().run_to_agent(to_agent_rx));
        device
    }

    pub fn write(&self, channel: Channel, id: u64, bytes: Vec<u8>) {
        if bytes.len() > self.options.payload {
            return self.close("a write is longer than the MTU allows");
        }
        match channel {
            Channel::Control => {
                if self.unanswered.swap(true, Ordering::SeqCst) {
                    return self.close("a write came before the last one was answered");
                }
                let _ = self.control.send((id, bytes));
            }
            Channel::Data => {
                let length = bytes.len() as u64;
                let written = self.data_written.fetch_add(length, Ordering::SeqCst) + length;
                if written > self.data_limit.load(Ordering::SeqCst) {
                    return self.close("the app wrote more than it may");
                }
                let _ = self.to_agent.send(ToAgent::Write(bytes));
                (self.sink)(FromDevice::Written(id));
            }
        }
    }

    pub fn disconnected(&self) {
        self.subscribe_data(false);
        self.data_written.store(0, Ordering::SeqCst);
        self.data_limit.store(0, Ordering::SeqCst);
    }

    fn allow_data(&self, more: u64) {
        let limit = self.data_limit.fetch_add(more, Ordering::SeqCst) + more;
        self.notify(&json!({"event": "data_limit", "bytes": limit}));
    }

    fn close(&self, reason: &str) {
        (self.sink)(FromDevice::Log(format!("connection ended: {reason}")));
        (self.sink)(FromDevice::Closed);
    }

    fn answer(&self, id: u64) {
        self.unanswered.store(false, Ordering::SeqCst);
        (self.sink)(FromDevice::Written(id));
    }

    pub fn subscribe_data(&self, subscribe: bool) {
        self.resetting.store(true, Ordering::SeqCst);
        self.subscribed.store(subscribe, Ordering::SeqCst);
        let _ = self.to_agent.send(ToAgent::Reset);
        if subscribe && self.data_limit.load(Ordering::SeqCst) == 0 {
            self.allow_data(DATA_BUFFER);
        }
    }

    pub async fn stop_agent(&self) {
        let agent = self.agent.lock().unwrap().take();
        if let Some(agent) = agent {
            agent.abort();
            let _ = agent.await;
            *self.port.lock().await = None;
            self.set_agent_connected(false);
        }
    }

    pub fn start_agent(self: &Arc<Self>) {
        let mut agent = self.agent.lock().unwrap();
        if agent.is_none() {
            *agent = Some(tokio::spawn(self.clone().run_agent()));
        }
    }

    fn notify(&self, message: &Value) {
        let frame = encode(message).expect("simulator replies are short");
        for piece in frame.chunks(self.options.payload) {
            (self.sink)(FromDevice::Notify { channel: Channel::Control, bytes: piece.to_vec() });
        }
    }

    async fn throttle(&self, bytes: usize) {
        if let Some(rate) = self.options.bytes_per_second {
            tokio::time::sleep(Duration::from_secs_f64(bytes as f64 / rate as f64)).await;
        }
    }

    async fn run_control(self: Arc<Self>, mut writes: mpsc::UnboundedReceiver<(u64, Vec<u8>)>) {
        let mut buffer = Vec::new();
        while let Some((id, bytes)) = writes.recv().await {
            buffer.extend_from_slice(&bytes);
            self.answer(id);
            loop {
                let request = match decode(&mut buffer) {
                    Ok(Some(request)) => request,
                    Ok(None) => break,
                    Err(problem) => return self.close(&problem),
                };
                if !request["id"].as_i64().is_some_and(|id| (0..=i32::MAX.into()).contains(&id)) {
                    self.notify(&json!({"id": null, "error": "id must be a non-negative integer"}));
                    continue;
                }
                let result = self
                    .handle(request["method"].as_str().unwrap_or(""), &request["params"])
                    .await;
                self.notify(&match result {
                    Ok(result) => json!({"id": request["id"], "result": result}),
                    Err(error) => json!({"id": request["id"], "error": error}),
                });
            }
        }
    }

    async fn handle(self: &Arc<Self>, method: &str, params: &Value) -> Result<Value, String> {
        let log = |line: String| (self.sink)(FromDevice::Log(line));
        let choice = |key: &str, allowed: &[&str]| match params[key].as_str() {
            Some(value) if allowed.is_empty() || allowed.contains(&value) => Ok(value.to_string()),
            _ => Err(format!("bad {key}")),
        };
        let mode_changed = || {
            let status = self.status.lock().unwrap().clone();
            self.notify(&json!({"event": "mode_changed", "os": status["os"], "layout": status["layout"]}));
        };
        match method {
            "get_status" => return Ok(self.status.lock().unwrap().clone()),
            "set_mode" => {
                let os = choice("os", &["windows", "linux"])?;
                self.status.lock().unwrap()["os"] = json!(os);
                mode_changed();
            }
            "set_layout" => {
                let layout = choice("layout", &[])?;
                if !self.options.sd_card {
                    return Err("there is no SD card with keyboard layouts".to_string());
                }
                if !catalog::keyboards().contains(&layout.as_str()) {
                    return Err("the SD card has no such keyboard layout".to_string());
                }
                self.status.lock().unwrap()["layout"] = json!(layout);
                mode_changed();
            }
            "set_msc_image" => {
                let image = choice("image", &[])?;
                let wanted = params.get("as").map_or(Some("auto"), Value::as_str);
                let Some(wanted @ ("auto" | "disk" | "disc")) = wanted else {
                    return Err("as must be \"auto\", \"disk\" or \"disc\"".to_string());
                };
                let found = IMAGES.iter().find(|(name, ..)| *name == image);
                if found.is_none() && !["agent", "none", RESCUE_IMAGE].contains(&image.as_str()) {
                    return Err("there is no such image on the SD card, or its pieces do not fit together".to_string());
                }
                if found.is_some() && self.network.lock().unwrap().is_enabled() {
                    return Err("turn the network for the PC off first".to_string());
                }
                let is_iso = image.ends_with(".iso");
                if wanted == "disc" && !is_iso {
                    return Err("only an .iso file can be a DVD drive".to_string());
                }
                let is_disc = image == RESCUE_IMAGE || found.is_some_and(|(_, _, is_disk)| {
                    wanted == "disc" || (wanted == "auto" && is_iso && !is_disk)
                });
                {
                    let mut status = self.status.lock().unwrap();
                    status["msc_image"] = json!(image);
                    status["msc_as"] = json!(if is_disc { "disc" } else { "disk" });
                }
                if found.is_some() {
                    self.stop_agent().await;
                }
                if image == RESCUE_IMAGE {
                    self.stop_agent().await;
                    tokio::spawn(self.clone().load_rescue_system());
                }
            }
            "fire_payload" => {
                self.check_caps_lock()?;
                let steps = params["steps"].as_array().filter(|steps| (1..=32).contains(&steps.len()));
                let steps = steps.ok_or("steps must be a list of 1 to 32 steps")?;
                let texts: Vec<&str> = steps.iter().filter_map(|step| step["text"].as_str()).collect();
                if !texts.is_empty() && !self.options.sd_card {
                    return Err("there is no SD card with keyboard layouts".to_string());
                }
                for step in steps {
                    let delay = step["delay"].as_u64().unwrap_or(0);
                    tokio::time::sleep(Duration::from_millis(delay.min(400))).await;
                }
                log(format!("typed {}", params["steps"]));
                let has_port = !self.network.lock().unwrap().is_enabled();
                if has_port && texts.iter().any(|text| text.contains("rdbg.")) {
                    self.start_agent();
                }
            }
            "set_network" => {
                let was_enabled = self.network.lock().unwrap().is_enabled();
                self.network.lock().unwrap().set(params)?;
                if !was_enabled && self.network.lock().unwrap().is_enabled() {
                    self.stop_agent().await;
                }
                self.network_changed();
            }
            "list_images" => {
                if !self.options.sd_card {
                    return Err("there is no SD card".to_string());
                }
                let from = params["from"].as_u64().unwrap_or(0) as usize;
                let images: Vec<Value> = IMAGES
                    .iter()
                    .skip(from)
                    .map(|(name, size, is_disk)| json!({"name": name, "size": size, "disk": is_disk}))
                    .collect();
                return Ok(json!({"images": images, "next": null}));
            }
            "scan_wifi" => {
                let found = self.network.lock().unwrap().scan()?;
                tokio::time::sleep(SCAN_TIME).await;
                return Ok(found);
            }
            "join_wifi" => {
                self.network.lock().unwrap().join(params)?;
                self.network_changed();
            }
            "forget_wifi" => {
                self.network.lock().unwrap().forget(params)?;
                self.network_changed();
            }
            "inject_hid" => match params.as_object().and_then(|input| input.iter().next()) {
                Some((kind, Value::Array(keys))) if kind == "keys" => {
                    if !keys.iter().all(|key| key.as_str().is_some_and(is_key)) {
                        return Err("unknown key name".to_string());
                    }
                    if keys.iter().any(|key| key == "capslock") {
                        self.caps_lock.fetch_xor(true, Ordering::SeqCst);
                    }
                    log(format!("keys {}", params["keys"]));
                }
                Some((kind, value)) if ["text", "mouse", "pointer"].contains(&kind.as_str()) => {
                    if let (true, Some(text)) = (kind == "text", value.as_str()) {
                        self.check_caps_lock()?;
                        if !self.options.sd_card {
                            return Err("there is no SD card with keyboard layouts".to_string());
                        }
                        (self.sink)(FromDevice::Typed(text.to_string()));
                    } else {
                        log(format!("{kind} {value}"));
                    }
                }
                _ => return Err("nothing to inject".to_string()),
            },
            _ => return Err(format!("unknown method {method}")),
        }
        Ok(json!({}))
    }

    fn network_changed(self: &Arc<Self>) {
        let (status, attempt) = {
            let network = self.network.lock().unwrap();
            (network.status(), network.attempt)
        };
        self.status.lock().unwrap()["network"] = status.clone();
        self.notify(&json!({"event": "network_changed", "network": status}));
        if status["state"] != "joining" {
            return;
        }
        let device = self.clone();
        tokio::spawn(async move {
            tokio::time::sleep(JOINING_TIME).await;
            {
                let mut network = device.network.lock().unwrap();
                if network.attempt != attempt {
                    return;
                }
                network.finish_joining();
            }
            device.network_changed();
        });
    }

    fn check_caps_lock(&self) -> Result<(), String> {
        if self.caps_lock.load(Ordering::SeqCst) {
            return Err("Caps Lock is on at the PC; send the key capslock first".to_string());
        }
        Ok(())
    }

    async fn load_rescue_system(self: Arc<Self>) {
        tokio::time::sleep(RESCUE_TIME).await;
        {
            let mut status = self.status.lock().unwrap();
            if status["msc_image"] != RESCUE_IMAGE {
                return;
            }
            status["msc_image"] = json!("agent");
        }
        match RescuePc::new() {
            Ok(pc) => *self.rescue.lock().unwrap() = Some(pc),
            Err(problem) => return (self.sink)(FromDevice::Log(format!("no rescue system: {problem}"))),
        }
        self.start_agent();
    }

    async fn run_to_agent(self: Arc<Self>, mut writes: mpsc::UnboundedReceiver<ToAgent>) {
        while let Some(write) = writes.recv().await {
            match write {
                ToAgent::Write(bytes) => {
                    self.throttle(bytes.len()).await;
                    if let Some(port) = &mut *self.port.lock().await {
                        let _ = port.write_all(&bytes).await;
                    }
                    self.allow_data(bytes.len() as u64);
                }
                ToAgent::Reset => {
                    if let Some(port) = &mut *self.port.lock().await {
                        let _ = port.write_all(&vec![0; RESET_BYTES]).await;
                    }
                    self.resetting.store(false, Ordering::SeqCst);
                }
            }
        }
    }

    async fn run_agent(self: Arc<Self>) {
        loop {
            let (agent_end, port) = tokio::io::duplex(USB_BUFFER);
            let (from_agent, to_agent) = tokio::io::split(port);
            *self.port.lock().await = Some(to_agent);
            self.set_agent_connected(true);
            let ui: rdbg_agent::UiSink = Arc::new(|_| {});
            tokio::join!(self.forward(from_agent), async {
                let pretend = self.rescue.lock().unwrap().as_ref().map(|pc| Pretend {
                    name: RESCUE_IMAGE.to_string(),
                    programs: pc.0.clone(),
                });
                let _ = serve_as(agent_end, "simulator".into(), &ui, pretend).await;
            });
            *self.port.lock().await = None;
            self.set_agent_connected(false);
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
    }

    async fn forward(&self, mut from_agent: ReadHalf<DuplexStream>) {
        let mut buffer = vec![0u8; self.options.payload];
        while let Ok(count) = from_agent.read(&mut buffer).await {
            if count == 0 {
                return;
            }
            if self.subscribed.load(Ordering::SeqCst) && !self.resetting.load(Ordering::SeqCst) {
                self.throttle(count).await;
                let bytes = buffer[..count].to_vec();
                (self.sink)(FromDevice::Notify { channel: Channel::Data, bytes });
            }
        }
    }

    fn set_agent_connected(&self, connected: bool) {
        self.status.lock().unwrap()["agent_connected"] = json!(connected);
        let event = if connected { "agent_connected" } else { "agent_disconnected" };
        self.notify(&json!({"event": event}));
    }
}

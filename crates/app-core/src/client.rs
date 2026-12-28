use crate::text::Capture;
use anyhow::{Context, Result};
use rdbg_proto::secure::{FrameReader, FrameWriter};
use rdbg_proto::{
    AgentInfo, AgentMsg, Area, DirEntry, FILE_CHUNK, HubMsg, PING_INTERVAL_SECS, Picture, Request,
    Response, ScreenUpdate, Size, Stream,
};
use std::collections::{HashMap, HashSet};
use std::fmt::{Display, Formatter};
use std::num::NonZero;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::{mpsc, oneshot};

const SESSION_BUFFER: usize = 2 * 1024 * 1024;
const OUTPUT_LIMIT: usize = 40_000;
const LIVE_LIMIT: Duration = Duration::from_secs(30 * 24 * 3600);

pub struct ExecCapture {
    pub stdout: Capture,
    pub stderr: Capture,
}

pub struct ExecResult {
    pub code: Option<i32>,
    pub timed_out: bool,
    pub output: ExecCapture,
}

pub struct Ended(pub Option<i32>);

impl Display for Ended {
    fn fmt(&self, f: &mut Formatter<'_>) -> std::fmt::Result {
        match self.0 {
            Some(code) => write!(f, "Exit code: {code}"),
            None => f.write_str("Killed"),
        }
    }
}

type Show = Box<dyn FnMut(&[u8]) + Send>;

enum Output {
    Capture(ExecCapture),
    Live(Show),
}

type Reply = (Result<Response, String>, Option<Output>);

struct Pending {
    done: oneshot::Sender<Reply>,
    output: Option<Output>,
}

struct KillOnDrop<'a>(&'a Client, Option<u64>);

impl Drop for KillOnDrop<'_> {
    fn drop(&mut self) {
        if let Some(target) = self.1 {
            self.0.pending.lock().unwrap().remove(&target);
            let id = self.0.next_id.fetch_add(1, Ordering::Relaxed);
            let _ = self.0.tx.try_send(HubMsg::Req { id, body: Request::Kill { target } });
        }
    }
}

fn at_least_one(number: u16) -> NonZero<u16> {
    NonZero::new(number).unwrap_or(NonZero::<u16>::MIN)
}

#[derive(Default)]
struct SessionBuf {
    screen: Option<vt100::Parser>,
    typed: Vec<u8>,
    data: Vec<u8>,
    dropped: usize,
    last_output: Option<Instant>,
    exited: Option<Option<i32>>,
}

pub enum ViewEvent {
    Update(ScreenUpdate),
    Ended(String),
}

pub struct View {
    pub number: u32,
    pub picture: Picture,
    pub events: mpsc::UnboundedReceiver<ViewEvent>,
}

pub struct SessionOutput {
    pub screen: Option<String>,
    pub data: Vec<u8>,
    pub dropped: usize,
    pub exited: Option<Option<i32>>,
}

pub struct Client {
    pub info: AgentInfo,
    pub session: String,
    pub connected: Instant,
    tx: mpsc::Sender<HubMsg>,
    next_id: AtomicU64,
    pending: Mutex<HashMap<u64, Pending>>,
    sessions: Mutex<HashMap<u32, SessionBuf>>,
    ended: Mutex<HashSet<u32>>,
    view: Mutex<Option<(u32, mpsc::UnboundedSender<ViewEvent>)>>,
    next_view: AtomicU32,
}

pub fn unexpected(response: Response) -> String {
    format!("unexpected response from client: {response:?}")
}

fn no_session(session: u32) -> String {
    format!("session {session} does not exist or has ended")
}

impl Client {
    pub fn new(info: AgentInfo, session: String) -> (Arc<Client>, mpsc::Receiver<HubMsg>) {
        let (tx, messages) = mpsc::channel(64);
        let client = Arc::new(Client {
            info,
            session,
            connected: Instant::now(),
            tx,
            next_id: AtomicU64::new(1),
            pending: Mutex::default(),
            sessions: Mutex::default(),
            ended: Mutex::default(),
            view: Mutex::default(),
            next_view: AtomicU32::new(1),
        });
        (client, messages)
    }

    pub async fn run<R, W>(
        &self,
        reader: FrameReader<R>,
        mut writer: FrameWriter<W>,
        mut messages: mpsc::Receiver<HubMsg>,
    ) -> Result<()>
    where
        R: AsyncRead + Unpin,
        W: AsyncWrite + Unpin,
    {
        let write = async move {
            while let Some(message) = messages.recv().await {
                if writer.send(&message).await.is_err() {
                    break;
                }
            }
            drop(messages);
            std::future::pending().await
        };
        let ping = async {
            let mut number = 0;
            loop {
                tokio::time::sleep(Duration::from_secs(PING_INTERVAL_SECS)).await;
                number += 1;
                let _ = self.tx.send(HubMsg::Ping(number)).await;
            }
        };
        tokio::select! {
            ended = self.read(reader) => ended,
            never = write => never,
            never = ping => never,
        }
    }

    pub fn fail_requests(&self) {
        self.pending.lock().unwrap().clear();
        *self.view.lock().unwrap() = None;
    }

    async fn read<R>(&self, mut reader: FrameReader<R>) -> Result<()>
    where
        R: AsyncRead + Unpin,
    {
        loop {
            let msg = reader.recv::<AgentMsg>().await.context("lost the client")?;
            match msg {
                AgentMsg::Resp { id, body } => {
                    if let Some(p) = self.pending.lock().unwrap().remove(&id) {
                        let _ = p.done.send((body, p.output));
                    }
                }
                AgentMsg::ExecOutput { id, stream, data } => {
                    let mut pending = self.pending.lock().unwrap();
                    match (pending.get_mut(&id).and_then(|p| p.output.as_mut()), stream) {
                        (Some(Output::Capture(c)), Stream::Stdout) => c.stdout.push(&data),
                        (Some(Output::Capture(c)), Stream::Stderr) => c.stderr.push(&data),
                        (Some(Output::Live(show)), Stream::Stdout) => show(&data),
                        (Some(Output::Live(_)), Stream::Stderr) | (None, _) => {}
                    }
                }
                AgentMsg::SessionOutput { session, .. } | AgentMsg::SessionExit { session, .. }
                    if self.ended.lock().unwrap().contains(&session) => {}
                AgentMsg::SessionOutput { session, data } => {
                    let mut sessions = self.sessions.lock().unwrap();
                    let s = sessions.entry(session).or_default();
                    if let Some(screen) = &mut s.screen {
                        screen.process(&data);
                    }
                    s.data.extend_from_slice(&data);
                    if s.data.len() > SESSION_BUFFER {
                        let excess = s.data.len() - SESSION_BUFFER;
                        s.data.drain(..excess);
                        s.dropped += excess;
                    }
                    s.last_output = Some(Instant::now());
                }
                AgentMsg::SessionExit { session, code } => {
                    self.sessions.lock().unwrap().entry(session).or_default().exited =
                        Some(code);
                }
                AgentMsg::Screen(update) => {
                    if let Some((number, events)) = &*self.view.lock().unwrap()
                        && *number == update.view
                    {
                        let _ = events.send(ViewEvent::Update(update));
                    }
                }
                AgentMsg::ScreenEnded { view, reason } => {
                    let ended = self.view.lock().unwrap().take_if(|(number, _)| *number == view);
                    if let Some((_, events)) = ended {
                        let _ = events.send(ViewEvent::Ended(reason));
                    }
                }
                AgentMsg::Hello(_) | AgentMsg::Pong(_) => {}
            }
        }
    }

    fn disconnected(&self) -> String {
        format!("client '{}' disconnected", self.info.hostname)
    }

    async fn send_request(
        &self,
        body: Request,
        output: Option<Output>,
    ) -> Result<(u64, oneshot::Receiver<Reply>), String> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let (done, rx) = oneshot::channel();
        self.pending.lock().unwrap().insert(id, Pending { done, output });
        if self.tx.send(HubMsg::Req { id, body }).await.is_err() {
            self.pending.lock().unwrap().remove(&id);
            return Err(self.disconnected());
        }
        Ok((id, rx))
    }

    pub async fn request(&self, body: Request) -> Result<Response, String> {
        let (id, rx) = self.send_request(body, None).await?;
        match tokio::time::timeout(Duration::from_secs(300), rx).await {
            Ok(Ok((result, _))) => result,
            Ok(Err(_)) => Err(self.disconnected()),
            Err(_) => {
                self.pending.lock().unwrap().remove(&id);
                Err(format!("client '{}' did not answer in time", self.info.hostname))
            }
        }
    }

    pub async fn exec(
        &self,
        shell: &str,
        command: &str,
        cwd: Option<&str>,
        timeout: Duration,
    ) -> Result<ExecResult, String> {
        let capture = Output::Capture(ExecCapture {
            stdout: Capture::new(OUTPUT_LIMIT),
            stderr: Capture::new(OUTPUT_LIMIT),
        });
        let (code, timed_out, output) =
            self.exec_into(shell, command, cwd, timeout, capture).await?;
        let Output::Capture(output) = output else { unreachable!("it was passed in") };
        Ok(ExecResult { code, timed_out, output })
    }

    pub async fn exec_live(
        &self,
        shell: &str,
        command: &str,
        show: impl FnMut(&[u8]) + Send + 'static,
    ) -> Result<Ended, String> {
        let output = Output::Live(Box::new(show));
        let (code, ..) = self.exec_into(shell, command, None, LIVE_LIMIT, output).await?;
        Ok(Ended(code))
    }

    async fn exec_into(
        &self,
        shell: &str,
        command: &str,
        cwd: Option<&str>,
        timeout: Duration,
        output: Output,
    ) -> Result<(Option<i32>, bool, Output), String> {
        let body = Request::Exec {
            shell: shell.to_string(),
            command: command.to_string(),
            cwd: cwd.map(str::to_string),
            timeout_ms: timeout.as_millis() as u64,
        };
        let (id, rx) = self.send_request(body, Some(output)).await?;
        let mut guard = KillOnDrop(self, Some(id));
        let reply = tokio::time::timeout(timeout + Duration::from_secs(60), rx).await;
        match reply {
            Ok(Ok((result, output))) => {
                guard.1 = None;
                match result? {
                    Response::ExecExit { code, timed_out } => {
                        Ok((code, timed_out, output.expect("where the output goes")))
                    }
                    other => Err(unexpected(other)),
                }
            }
            Ok(Err(_)) => {
                guard.1 = None;
                Err(self.disconnected())
            }
            Err(_) => Err(format!("client '{}' did not answer in time", self.info.hostname)),
        }
    }

    pub async fn watch(
        &self,
        screen: u32,
        area: Option<Area>,
        limit: Size,
        frames_per_second: u32,
    ) -> Result<View, String> {
        let number = self.next_view.fetch_add(1, Ordering::Relaxed);
        let (sender, events) = mpsc::unbounded_channel();
        *self.view.lock().unwrap() = Some((number, sender));
        let request = Request::ScreenStart { view: number, screen, area, limit, frames_per_second };
        match self.request(request).await {
            Ok(Response::ScreenStarted(picture)) => Ok(View { number, picture, events }),
            Ok(other) => Err(unexpected(other)),
            Err(problem) => {
                self.view.lock().unwrap().take_if(|(current, _)| *current == number);
                Err(problem)
            }
        }
    }

    pub async fn confirm(&self, view: u32, seq: u32) {
        let _ = self.tx.send(HubMsg::ScreenAck { view, seq }).await;
    }

    pub async fn stop_watching(&self) -> Result<(), String> {
        *self.view.lock().unwrap() = None;
        self.request(Request::ScreenStop).await.map(|_| ())
    }

    pub async fn screenshot(
        &self,
        screen: u32,
        area: Option<Area>,
        limit: Size,
    ) -> Result<(Picture, Vec<u8>), String> {
        let (picture, length) =
            match self.request(Request::Screenshot { screen, area, limit }).await? {
                Response::Screenshot { picture, length } => (picture, length as usize),
                other => return Err(unexpected(other)),
            };
        let mut jpeg = Vec::new();
        loop {
            let request = Request::ScreenshotRead {
                offset: jpeg.len() as u32,
                len: FILE_CHUNK as u32,
            };
            match self.request(request).await? {
                Response::Data { data, eof } => {
                    jpeg.extend_from_slice(&data);
                    if eof {
                        break;
                    }
                    if data.is_empty() || jpeg.len() > length {
                        return Err("the picture arrived damaged".to_string());
                    }
                }
                other => return Err(unexpected(other)),
            }
        }
        Ok((picture, jpeg))
    }

    pub async fn write_file(&self, path: &str, offset: Option<u64>, data: Vec<u8>) -> Result<(), String> {
        self.request(Request::FsWrite { path: path.to_string(), offset, data }).await.map(|_| ())
    }

    pub async fn list_directory(&self, path: &str) -> Result<Vec<DirEntry>, String> {
        match self.request(Request::FsList { path: path.to_string() }).await? {
            Response::List(entries) => Ok(entries),
            other => Err(unexpected(other)),
        }
    }

    pub async fn open_session(
        &self,
        shell: &str,
        cwd: Option<&str>,
        terminal: Option<(u16, u16)>,
    ) -> Result<u32, String> {
        let (shell, cwd) = (shell.to_string(), cwd.map(str::to_string));
        let (cols, rows) = terminal.unwrap_or((200, 50));
        let request = Request::SessionOpen { shell, cwd, cols, rows, is_terminal: terminal.is_some() };
        match self.request(request).await? {
            Response::SessionOpened { session } => {
                let mut sessions = self.sessions.lock().unwrap();
                sessions.entry(session).or_default().screen =
                    terminal.map(|(cols, rows)| vt100::Parser::new(at_least_one(rows), at_least_one(cols), 0));
                Ok(session)
            }
            other => Err(unexpected(other)),
        }
    }

    pub async fn resize_session(&self, session: u32, cols: u16, rows: u16) -> Result<(), String> {
        if let Some(buffer) = self.sessions.lock().unwrap().get_mut(&session)
            && let Some(screen) = &mut buffer.screen
        {
            screen.screen_mut().set_size(at_least_one(rows), at_least_one(cols));
        }
        self.request(Request::SessionResize { session, cols, rows }).await.map(|_| ())
    }

    pub fn typed_lines(&self, session: u32, data: &[u8]) -> Vec<String> {
        let mut sessions = self.sessions.lock().unwrap();
        let buffer = sessions.get_mut(&session);
        buffer.map_or_else(Vec::new, |buffer| rdbg_proto::typed::lines(&mut buffer.typed, data))
    }

    pub async fn close_session(&self, session: u32) -> Result<(), String> {
        let result = self.request(Request::SessionClose { session }).await;
        self.ended.lock().unwrap().insert(session);
        self.sessions.lock().unwrap().remove(&session);
        result.map(|_| ())
    }

    pub fn check_session(&self, session: u32) -> Result<(), String> {
        if self.sessions.lock().unwrap().contains_key(&session) { Ok(()) } else { Err(no_session(session)) }
    }

    pub fn session_ids(&self) -> Vec<u32> {
        let mut ids: Vec<u32> = self.sessions.lock().unwrap().keys().copied().collect();
        ids.sort();
        ids
    }

    pub async fn read_session(
        &self,
        session: u32,
        idle: Duration,
        timeout: Duration,
    ) -> Result<SessionOutput, String> {
        let deadline = Instant::now() + timeout;
        loop {
            {
                let mut sessions = self.sessions.lock().unwrap();
                let s = sessions
                    .get_mut(&session)
                    .ok_or_else(|| no_session(session))?;
                let quiet = s.last_output.is_some_and(|t| t.elapsed() >= idle);
                let ready = (!s.data.is_empty() && quiet) || s.exited.is_some();
                if ready || Instant::now() >= deadline {
                    let out = SessionOutput {
                        screen: s.screen.as_ref().map(|screen| screen.screen().contents()),
                        data: std::mem::take(&mut s.data),
                        dropped: std::mem::take(&mut s.dropped),
                        exited: s.exited,
                    };
                    if out.exited.is_some() {
                        self.ended.lock().unwrap().insert(session);
                        sessions.remove(&session);
                    }
                    return Ok(out);
                }
            }
            tokio::time::sleep(Duration::from_millis(40)).await;
        }
    }
}

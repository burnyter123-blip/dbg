//! One connected agent, seen from the hub.

use crate::text::Capture;
use anyhow::{Context, Result};
use rdbg_proto::secure::{FrameReader, FrameWriter};
use rdbg_proto::{
    AgentInfo, AgentMsg, Area, DirEntry, FILE_CHUNK, HubMsg, PING_INTERVAL_SECS, Picture, Request,
    Response, ScreenUpdate, Size, Stream,
};
use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::{mpsc, oneshot};

/// Session output kept on the hub until a tool call fetches it.
const SESSION_BUFFER: usize = 2 * 1024 * 1024;
/// Kept of each output stream of a command.
const OUTPUT_LIMIT: usize = 40_000;
/// A command that is only watched can run as long as the PC does.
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

type Show = Box<dyn FnMut(&[u8]) + Send>;

/// Where the output of a command goes.
enum Output {
    Capture(ExecCapture),
    /// Standard output as it arrives.
    Live(Show),
}

type Reply = (Result<Response, String>, Option<Output>);

struct Pending {
    done: oneshot::Sender<Reply>,
    output: Option<Output>,
}

/// Kills the command if its call is dropped (cancelled) before it ends.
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

#[derive(Default)]
struct SessionBuf {
    data: Vec<u8>,
    /// Bytes thrown away because nobody read the output in time.
    dropped: usize,
    last_output: Option<Instant>,
    exited: Option<Option<i32>>,
}

/// What happens in a live view of the screen.
pub enum ViewEvent {
    Update(ScreenUpdate),
    Ended(String),
}

/// Numbers and settings of a live view, see [`Client::watch`].
pub struct View {
    pub number: u32,
    pub picture: Picture,
    pub events: mpsc::UnboundedReceiver<ViewEvent>,
}

pub struct SessionOutput {
    pub data: Vec<u8>,
    pub dropped: usize,
    /// `Some(code)` once the shell has ended.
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
    /// Ended sessions; late messages for them are ignored.
    ended: Mutex<HashSet<u32>>,
    /// Live view: its number, and who gets the updates.
    view: Mutex<Option<(u32, mpsc::UnboundedSender<ViewEvent>)>>,
    next_view: AtomicU32,
}

pub fn unexpected(response: Response) -> String {
    format!("unexpected response from client: {response:?}")
}

impl Client {
    /// Also gives the messages that [`Self::run`] sends.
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

    /// Exchange messages with the agent until the link drops.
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
            // What the agent has sent before is still read.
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

    /// Nothing answers any more.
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

    /// Send a request and wait for its response.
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

    /// Run a command to completion. Dropping the returned future (tool call
    /// cancelled) kills the command on the client.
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

    /// Run a command and pass on its standard output while it runs. Gives its
    /// exit code. Dropping the returned future kills the command.
    pub async fn exec_live(
        &self,
        shell: &str,
        command: &str,
        show: impl FnMut(&[u8]) + Send + 'static,
    ) -> Result<Option<i32>, String> {
        let output = Output::Live(Box::new(show));
        let (code, ..) = self.exec_into(shell, command, None, LIVE_LIMIT, output).await?;
        Ok(code)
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
        // The agent enforces the timeout. The extra time covers output that is
        // still queued on a slow link.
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

    /// Watch a screen live. Replaces an earlier view. Every update must be
    /// confirmed with [`Self::confirm`], or the agent stops sending.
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

    /// Take a picture. Gives what it shows, and a JPEG file.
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

    pub async fn list_directory(&self, path: &str) -> Result<Vec<DirEntry>, String> {
        match self.request(Request::FsList { path: path.to_string() }).await? {
            Response::List(entries) => Ok(entries),
            other => Err(unexpected(other)),
        }
    }

    pub async fn open_session(&self, shell: &str, cwd: Option<&str>) -> Result<u32, String> {
        let request = Request::SessionOpen {
            shell: shell.to_string(),
            cwd: cwd.map(str::to_string),
            cols: 200,
            rows: 50,
        };
        match self.request(request).await? {
            Response::SessionOpened { session } => {
                self.sessions.lock().unwrap().entry(session).or_default();
                Ok(session)
            }
            other => Err(unexpected(other)),
        }
    }

    pub async fn close_session(&self, session: u32) -> Result<(), String> {
        let result = self.request(Request::SessionClose { session }).await;
        self.ended.lock().unwrap().insert(session);
        self.sessions.lock().unwrap().remove(&session);
        result.map(|_| ())
    }

    pub fn has_session(&self, session: u32) -> bool {
        self.sessions.lock().unwrap().contains_key(&session)
    }

    pub fn session_ids(&self) -> Vec<u32> {
        let mut ids: Vec<u32> = self.sessions.lock().unwrap().keys().copied().collect();
        ids.sort();
        ids
    }

    /// Collect session output. Returns once output has arrived and then
    /// paused for `idle`, when the shell ends, or after `timeout`.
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
                    .ok_or_else(|| format!("session {session} does not exist or has ended"))?;
                let quiet = s.last_output.is_some_and(|t| t.elapsed() >= idle);
                let ready = (!s.data.is_empty() && quiet) || s.exited.is_some();
                if ready || Instant::now() >= deadline {
                    let out = SessionOutput {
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

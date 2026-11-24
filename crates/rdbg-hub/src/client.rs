//! One connected agent, seen from the hub.

use crate::text::Capture;
use anyhow::{Context, Result};
use rdbg_proto::secure::{FrameReader, FrameWriter};
use rdbg_proto::{
    AgentInfo, AgentMsg, DEAD_AFTER_SECS, HubMsg, PING_INTERVAL_SECS, Request, Response, Stream,
};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::net::tcp::{OwnedReadHalf, OwnedWriteHalf};
use tokio::sync::{mpsc, oneshot};

/// Session output kept on the hub until a tool call fetches it.
const SESSION_BUFFER: usize = 2 * 1024 * 1024;

pub struct ExecCapture {
    pub stdout: Capture,
    pub stderr: Capture,
}

pub struct ExecResult {
    pub code: Option<i32>,
    pub timed_out: bool,
    pub output: ExecCapture,
}

type Reply = (Result<Response, String>, Option<ExecCapture>);

struct Pending {
    done: oneshot::Sender<Reply>,
    capture: Option<ExecCapture>,
}

#[derive(Default)]
struct SessionBuf {
    data: Vec<u8>,
    /// Bytes thrown away because nobody read the output in time.
    dropped: usize,
    last_output: Option<Instant>,
    exited: Option<Option<i32>>,
}

pub struct SessionOutput {
    pub data: Vec<u8>,
    pub dropped: usize,
    /// `Some(code)` once the shell has ended.
    pub exited: Option<Option<i32>>,
}

pub struct Client {
    pub name: String,
    pub info: AgentInfo,
    pub addr: SocketAddr,
    pub fingerprint: String,
    pub connected: Instant,
    tx: mpsc::Sender<HubMsg>,
    next_id: AtomicU64,
    pending: Mutex<HashMap<u64, Pending>>,
    sessions: Mutex<HashMap<u32, SessionBuf>>,
    /// Ended sessions; late messages for them are ignored.
    ended: Mutex<std::collections::HashSet<u32>>,
    tasks: Mutex<Vec<tokio::task::AbortHandle>>,
}

impl Client {
    pub fn new(
        name: String,
        info: AgentInfo,
        addr: SocketAddr,
        fingerprint: String,
        mut writer: FrameWriter<OwnedWriteHalf>,
    ) -> Arc<Client> {
        let (tx, mut rx) = mpsc::channel::<HubMsg>(64);
        let write_task = tokio::spawn(async move {
            while let Some(msg) = rx.recv().await {
                if writer.send(&msg).await.is_err() {
                    break;
                }
            }
        });
        let ping_tx = tx.clone();
        let ping_task = tokio::spawn(async move {
            let mut n = 0;
            loop {
                tokio::time::sleep(Duration::from_secs(PING_INTERVAL_SECS)).await;
                n += 1;
                if ping_tx.send(HubMsg::Ping(n)).await.is_err() {
                    break;
                }
            }
        });
        Arc::new(Client {
            name,
            info,
            addr,
            fingerprint,
            connected: Instant::now(),
            tx,
            next_id: AtomicU64::new(1),
            pending: Mutex::new(HashMap::new()),
            sessions: Mutex::new(HashMap::new()),
            ended: Mutex::default(),
            tasks: Mutex::new(vec![write_task.abort_handle(), ping_task.abort_handle()]),
        })
    }

    /// Stop talking to the agent; every waiting request fails.
    pub fn close(&self) {
        for task in self.tasks.lock().unwrap().drain(..) {
            task.abort();
        }
        self.pending.lock().unwrap().clear();
    }

    pub async fn read_loop(&self, reader: &mut FrameReader<OwnedReadHalf>) -> Result<()> {
        loop {
            let msg = tokio::time::timeout(
                Duration::from_secs(DEAD_AFTER_SECS),
                reader.recv::<AgentMsg>(),
            )
            .await
            .context("client stopped responding")??;
            match msg {
                AgentMsg::Resp { id, body } => {
                    if let Some(p) = self.pending.lock().unwrap().remove(&id) {
                        let _ = p.done.send((body, p.capture));
                    }
                }
                AgentMsg::ExecOutput { id, stream, data } => {
                    if let Some(p) = self.pending.lock().unwrap().get_mut(&id)
                        && let Some(c) = &mut p.capture {
                            match stream {
                                Stream::Stdout => c.stdout.push(&data),
                                Stream::Stderr => c.stderr.push(&data),
                            }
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
                AgentMsg::Hello(_) | AgentMsg::Pong(_) => {}
            }
        }
    }

    fn disconnected(&self) -> String {
        format!("client '{}' disconnected", self.name)
    }

    async fn send_request(
        &self,
        body: Request,
        capture: Option<ExecCapture>,
    ) -> Result<(u64, oneshot::Receiver<Reply>), String> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let (done, rx) = oneshot::channel();
        self.pending.lock().unwrap().insert(id, Pending { done, capture });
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
                Err(format!("client '{}' did not answer in time", self.name))
            }
        }
    }

    /// Run a command to completion. Dropping the returned future (tool call
    /// cancelled) kills the command on the client.
    pub async fn exec(
        self: &Arc<Self>,
        shell: &str,
        command: &str,
        cwd: Option<&str>,
        timeout: Duration,
        output_limit: usize,
    ) -> Result<ExecResult, String> {
        struct KillOnDrop<'a>(&'a Client, Option<u64>);
        impl Drop for KillOnDrop<'_> {
            fn drop(&mut self) {
                if let Some(target) = self.1 {
                    self.0.pending.lock().unwrap().remove(&target);
                    let id = self.0.next_id.fetch_add(1, Ordering::Relaxed);
                    let _ = self.0.tx.try_send(HubMsg::Req {
                        id,
                        body: Request::Kill { target },
                    });
                }
            }
        }
        let capture = ExecCapture {
            stdout: Capture::new(output_limit),
            stderr: Capture::new(output_limit),
        };
        let body = Request::Exec {
            shell: shell.to_string(),
            command: command.to_string(),
            cwd: cwd.map(str::to_string),
            timeout_ms: timeout.as_millis() as u64,
        };
        let (id, rx) = self.send_request(body, Some(capture)).await?;
        let mut guard = KillOnDrop(self, Some(id));
        // The agent enforces the timeout; the extra time only covers a lost reply.
        let reply = tokio::time::timeout(timeout + Duration::from_secs(20), rx).await;
        match reply {
            Ok(Ok((result, capture))) => {
                guard.1 = None;
                match result? {
                    Response::ExecExit { code, timed_out } => Ok(ExecResult {
                        code,
                        timed_out,
                        output: capture.expect("exec capture"),
                    }),
                    other => Err(format!("unexpected response {other:?}")),
                }
            }
            Ok(Err(_)) => {
                guard.1 = None;
                Err(self.disconnected())
            }
            Err(_) => Err(format!("client '{}' did not answer in time", self.name)),
        }
    }

    pub fn register_session(&self, session: u32) {
        self.sessions.lock().unwrap().entry(session).or_default();
    }

    pub fn forget_session(&self, session: u32) {
        self.ended.lock().unwrap().insert(session);
        self.sessions.lock().unwrap().remove(&session);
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

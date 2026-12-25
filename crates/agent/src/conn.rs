//! One connection to the hub: handshake, then serve requests until it drops.

use crate::screen::Screen;
use crate::session::Sessions;
use crate::{Kind, UiEvent, UiSink};
use anyhow::{Context, Result, bail};
use rdbg_proto::stall::StallReader;
use rdbg_proto::{AgentMsg, DEAD_AFTER_SECS, HubMsg, Request, Response, secure};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::{mpsc, oneshot};

/// Messages waiting for the link. Short, so that replies are not stuck behind
/// minutes of command output when the link is slow.
const SEND_QUEUE: usize = 16;

/// The other end did not answer, or not to the end.
#[derive(Debug)]
pub struct NoHandshake;

impl std::fmt::Display for NoHandshake {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("nobody answered")
    }
}

/// For the simulated device: another computer than this one.
#[derive(Debug, Clone)]
pub struct Pretend {
    pub name: String,
    /// Programs that are found before those of this computer.
    pub programs: PathBuf,
}

struct Conn {
    tx: mpsc::Sender<AgentMsg>,
    /// Running commands by request id; sending or dropping the sender kills.
    execs: Mutex<HashMap<u64, oneshot::Sender<()>>>,
    sessions: Sessions,
    screen: Screen,
    ui: UiSink,
    programs: Option<PathBuf>,
}

/// `port` names the other end for the user.
pub async fn serve<S>(stream: S, port: String, ui: &UiSink) -> Result<()>
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    serve_as(stream, port, ui, None).await
}

pub async fn serve_as<S>(
    mut stream: S,
    port: String,
    ui: &UiSink,
    pretend: Option<Pretend>,
) -> Result<()>
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    let hs = tokio::time::timeout(Duration::from_secs(10), secure::handshake(&mut stream, true))
        .await
        .context(NoHandshake)?
        .context(NoHandshake)?;
    let (r, w) = tokio::io::split(stream);
    let mut reader = hs.reader(StallReader::new(r, Duration::from_secs(DEAD_AFTER_SECS)));
    let mut writer = hs.writer(w);

    let (tx, mut rx) = mpsc::channel::<AgentMsg>(SEND_QUEUE);
    let write_task = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            if writer.send(&msg).await.is_err() {
                break;
            }
        }
    });
    let mut info = tokio::task::spawn_blocking(crate::sysinfo::collect).await?;
    let programs = pretend.map(|pretend| {
        info.hostname = pretend.name;
        pretend.programs
    });
    tx.send(AgentMsg::Hello(info)).await?;

    let conn = Arc::new(Conn {
        screen: Screen::new(tx.clone(), ui.clone()),
        tx,
        execs: Mutex::new(HashMap::new()),
        sessions: Sessions::default(),
        ui: ui.clone(),
        programs,
    });
    let result = async {
        loop {
            let msg = reader.recv::<HubMsg>().await.context("lost the connection")?;
            match msg {
                HubMsg::Hello { hostname, version } => {
                    if version != rdbg_proto::PROTOCOL_VERSION {
                        bail!("protocol version mismatch (hub {version}); use matching builds");
                    }
                    ui(UiEvent::Connected {
                        hub: hostname,
                        port: port.clone(),
                    });
                }
                HubMsg::Ping(n) => conn.tx.send(AgentMsg::Pong(n)).await?,
                HubMsg::ScreenAck { view, seq } => conn.screen.confirmed(view, seq),
                HubMsg::Req { id, body } => handle(&conn, id, body).await,
            }
        }
    }
    .await;
    // Dropping the kill senders stops running commands.
    conn.execs.lock().unwrap().clear();
    conn.sessions.close_all();
    write_task.abort();
    // The task owns half of the stream. A serial port can only be opened again
    // once both halves are gone.
    let _ = write_task.await;
    result
}

fn first_line(text: &str) -> String {
    let line = text.lines().next().unwrap_or("");
    let mut short: String = line.chars().take(160).collect();
    if short.len() < text.trim_end().len() {
        short.push_str(" …");
    }
    short
}

async fn reply(conn: &Conn, id: u64, body: Result<Response, String>) {
    let _ = conn.tx.send(AgentMsg::Resp { id, body }).await;
}

async fn handle(conn: &Arc<Conn>, id: u64, body: Request) {
    let log = |kind: Kind, line: String| (conn.ui)(UiEvent::Log(kind, line));
    match body {
        Request::Exec {
            shell,
            command,
            cwd,
            timeout_ms,
        } => {
            log(Kind::Command, format!("> {}", first_line(&command)));
            let (kill_tx, kill_rx) = oneshot::channel();
            conn.execs.lock().unwrap().insert(id, kill_tx);
            let conn = conn.clone();
            tokio::spawn(async move {
                let result = crate::exec::run(
                    id,
                    &shell,
                    &command,
                    cwd.as_deref(),
                    conn.programs.as_deref(),
                    timeout_ms,
                    conn.tx.clone(),
                    kill_rx,
                )
                .await;
                conn.execs.lock().unwrap().remove(&id);
                let (kind, line) = match &result {
                    Ok(Response::ExecExit { timed_out: true, .. }) => (Kind::Failed, "  timed out".to_string()),
                    Ok(Response::ExecExit { code: Some(0), .. }) => (Kind::Done, "  exit 0".to_string()),
                    Ok(Response::ExecExit { code: Some(c), .. }) => (Kind::Failed, format!("  exit {c}")),
                    Ok(_) => (Kind::Failed, "  killed".to_string()),
                    Err(e) => (Kind::Failed, format!("  failed: {e}")),
                };
                (conn.ui)(UiEvent::Log(kind, line));
                reply(&conn, id, result).await;
            });
        }
        Request::Kill { target } => {
            if let Some(kill) = conn.execs.lock().unwrap().remove(&target) {
                let _ = kill.send(());
            }
            reply(conn, id, Ok(Response::Ok)).await;
        }
        Request::SessionOpen {
            shell,
            cwd,
            cols,
            rows,
        } => {
            let result = conn
                .sessions
                .open(&shell, cwd.as_deref(), cols, rows, conn.tx.clone());
            if let Ok(session) = &result {
                log(Kind::Command, format!("shell session {session} opened"));
            }
            reply(conn, id, result.map(|session| Response::SessionOpened { session })).await;
        }
        Request::SessionWrite { session, data } => {
            let text = String::from_utf8_lossy(&data);
            if !text.trim().is_empty() {
                log(Kind::Command, format!("[{session}]> {}", first_line(text.trim())));
            }
            let result = conn.sessions.write(session, data);
            reply(conn, id, result.map(|_| Response::Ok)).await;
        }
        Request::SessionResize { session, cols, rows } => {
            let result = conn.sessions.resize(session, cols, rows);
            reply(conn, id, result.map(|_| Response::Ok)).await;
        }
        Request::SessionClose { session } => {
            log(Kind::Command, format!("shell session {session} closed"));
            let result = conn.sessions.close(session);
            reply(conn, id, result.map(|_| Response::Ok)).await;
        }
        request @ (Request::ScreenList
        | Request::Screenshot { .. }
        | Request::ScreenshotRead { .. }
        | Request::ScreenStart { .. }
        | Request::ScreenStop
        | Request::PointerMove { .. }) => conn.screen.request(id, request),
        fs_request => {
            match &fs_request {
                Request::FsRead { path, offset: 0, .. } => log(Kind::Read, format!("read {path}")),
                Request::FsWrite { path, append: true, .. } => log(Kind::Write, format!("append {path}")),
                Request::FsWrite { path, truncate: true, .. } => log(Kind::Write, format!("write {path}")),
                Request::FsRemove { path, .. } => log(Kind::Delete, format!("delete {path}")),
                Request::FsMkdir { path } => log(Kind::Write, format!("mkdir {path}")),
                Request::FsRename { from, to } => log(Kind::Write, format!("move {from} -> {to}")),
                _ => {}
            }
            let conn = conn.clone();
            tokio::spawn(async move {
                let result = tokio::task::spawn_blocking(move || crate::fs::handle(fs_request))
                    .await
                    .unwrap_or_else(|e| Err(format!("internal error: {e}")));
                reply(&conn, id, result).await;
            });
        }
    }
}

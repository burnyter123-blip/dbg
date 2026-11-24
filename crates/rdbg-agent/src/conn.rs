//! One connection to the hub: handshake, then serve requests until it drops.

use crate::session::Sessions;
use crate::{UiEvent, UiSink};
use anyhow::{Context, Result, bail};
use rdbg_proto::{AgentMsg, DEAD_AFTER_SECS, HubMsg, Request, Response, secure};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::net::TcpStream;
use tokio::sync::{mpsc, oneshot};

struct Conn {
    tx: mpsc::Sender<AgentMsg>,
    /// Running commands by request id; sending or dropping the sender kills.
    execs: Mutex<HashMap<u64, oneshot::Sender<()>>>,
    sessions: Sessions,
    ui: UiSink,
}

pub async fn serve(mut stream: TcpStream, ui: &UiSink) -> Result<()> {
    let _ = stream.set_nodelay(true);
    let addr = stream.peer_addr().map(|a| a.to_string()).unwrap_or_default();
    let hs = tokio::time::timeout(Duration::from_secs(10), secure::handshake(&mut stream, true))
        .await
        .context("handshake timed out")??;
    let (r, w) = stream.into_split();
    let mut reader = hs.reader(r);
    let mut writer = hs.writer(w);

    let (tx, mut rx) = mpsc::channel::<AgentMsg>(64);
    let write_task = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            if writer.send(&msg).await.is_err() {
                break;
            }
        }
    });
    let info = tokio::task::spawn_blocking(crate::sysinfo::collect).await?;
    tx.send(AgentMsg::Hello(info)).await?;

    let conn = Arc::new(Conn {
        tx,
        execs: Mutex::new(HashMap::new()),
        sessions: Sessions::default(),
        ui: ui.clone(),
    });
    let result = async {
        loop {
            let msg = tokio::time::timeout(
                Duration::from_secs(DEAD_AFTER_SECS),
                reader.recv::<HubMsg>(),
            )
            .await
            .context("laptop stopped responding")??;
            match msg {
                HubMsg::Hello { hostname, version } => {
                    if version != rdbg_proto::PROTOCOL_VERSION {
                        bail!("protocol version mismatch (hub {version}); use matching builds");
                    }
                    ui(UiEvent::Connected {
                        hub: hostname,
                        addr: addr.clone(),
                        fingerprint: hs.fingerprint.clone(),
                    });
                }
                HubMsg::Ping(n) => conn.tx.send(AgentMsg::Pong(n)).await?,
                HubMsg::Req { id, body } => handle(&conn, id, body).await,
            }
        }
    }
    .await;
    // Dropping the kill senders stops running commands.
    conn.execs.lock().unwrap().clear();
    conn.sessions.close_all();
    write_task.abort();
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
    let log = |line: String| (conn.ui)(UiEvent::Log(line));
    match body {
        Request::Exec {
            shell,
            command,
            cwd,
            timeout_ms,
        } => {
            log(format!("> {}", first_line(&command)));
            let (kill_tx, kill_rx) = oneshot::channel();
            conn.execs.lock().unwrap().insert(id, kill_tx);
            let conn = conn.clone();
            tokio::spawn(async move {
                let result = crate::exec::run(
                    id,
                    &shell,
                    &command,
                    cwd.as_deref(),
                    timeout_ms,
                    conn.tx.clone(),
                    kill_rx,
                )
                .await;
                conn.execs.lock().unwrap().remove(&id);
                (conn.ui)(UiEvent::Log(match &result {
                    Ok(Response::ExecExit { timed_out: true, .. }) => "  timed out".to_string(),
                    Ok(Response::ExecExit { code: Some(c), .. }) => format!("  exit {c}"),
                    Ok(_) => "  killed".to_string(),
                    Err(e) => format!("  failed: {e}"),
                }));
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
                log(format!("shell session {session} opened"));
            }
            reply(conn, id, result.map(|session| Response::SessionOpened { session })).await;
        }
        Request::SessionWrite { session, data } => {
            let text = String::from_utf8_lossy(&data);
            if !text.trim().is_empty() {
                log(format!("[{session}]> {}", first_line(text.trim())));
            }
            let result = conn.sessions.write(session, data);
            reply(conn, id, result.map(|_| Response::Ok)).await;
        }
        Request::SessionResize { session, cols, rows } => {
            let result = conn.sessions.resize(session, cols, rows);
            reply(conn, id, result.map(|_| Response::Ok)).await;
        }
        Request::SessionClose { session } => {
            log(format!("shell session {session} closed"));
            let result = conn.sessions.close(session);
            reply(conn, id, result.map(|_| Response::Ok)).await;
        }
        fs_request => {
            match &fs_request {
                Request::FsRead { path, offset: 0, .. } => log(format!("read {path}")),
                Request::FsWrite { path, append: true, .. } => log(format!("append {path}")),
                Request::FsWrite { path, truncate: true, .. } => log(format!("write {path}")),
                Request::FsRemove { path, .. } => log(format!("delete {path}")),
                Request::FsMkdir { path } => log(format!("mkdir {path}")),
                Request::FsRename { from, to } => log(format!("move {from} -> {to}")),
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

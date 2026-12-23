//! The data channel: runs the hub's side of the agent protocol over it.
//!
//! The byte pipe itself has no connections, so sessions are bounded by what
//! else is known. A session starts with the first byte from the agent, which
//! always speaks first. It ends when the device reports that the agent closed
//! the port, or when the protocol fails; in the second case the agent may not
//! know, and subscribing again makes the device tell it.

use crate::writer::Writer;
use crate::{Outgoing, Sink};
use rdbg_hub::Hub;
use rdbg_hub::client::{Client, Peer};
use serde_json::json;
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::mpsc;
use tokio::task::JoinHandle;
use tokio::time::Instant;

/// A waiting agent repeats its handshake every 11 s. Longer silence means it
/// still believes in an old session.
const SILENCE: Duration = Duration::from_secs(15);
const RESTART_PAUSE: Duration = Duration::from_secs(1);

pub enum PipeEvent {
    Up,
    Down,
    /// *data out* is subscribed (again).
    Started,
    Bytes(Vec<u8>),
    /// The agent has just opened the port, so what follows is a new session.
    Opened,
    /// Whether the agent has the serial port open.
    Agent(bool),
}

pub struct Pipe(mpsc::UnboundedSender<PipeEvent>);

impl Pipe {
    pub fn spawn(hub: Arc<Hub>, writer: Arc<Writer>, sink: Sink) -> Pipe {
        let (tx, rx) = mpsc::unbounded_channel();
        tokio::spawn(run(rx, hub, writer, sink));
        Pipe(tx)
    }

    pub fn send(&self, event: PipeEvent) {
        let _ = self.0.send(event);
    }
}

#[derive(PartialEq)]
enum State {
    Down,
    /// Waiting for the app to subscribe; what arrives now is left over.
    Starting,
    Started,
}

struct Session {
    from_agent: mpsc::UnboundedSender<Vec<u8>>,
    task: JoinHandle<()>,
}

impl Session {
    async fn end(self) {
        drop(self.from_agent);
        let _ = self.task.await;
    }
}

async fn run(
    mut events: mpsc::UnboundedReceiver<PipeEvent>,
    hub: Arc<Hub>,
    writer: Arc<Writer>,
    sink: Sink,
) {
    let mut state = State::Down;
    let mut agent = false;
    let mut session: Option<Session> = None;
    let mut quiet_since = Instant::now();
    let mut restart_at: Option<Instant> = None;
    loop {
        enum Next {
            Event(PipeEvent),
            SessionFailed,
            Restart,
        }
        let watching = state == State::Started && agent && session.is_none();
        let next = tokio::select! {
            biased;
            event = events.recv() => match event {
                Some(event) => Next::Event(event),
                None => return,
            },
            _ = async { (&mut session.as_mut().unwrap().task).await }, if session.is_some() => {
                Next::SessionFailed
            }
            _ = tokio::time::sleep_until(quiet_since + SILENCE), if watching => Next::Restart,
            _ = async { tokio::time::sleep_until(restart_at.unwrap()).await }, if restart_at.is_some() => {
                Next::Restart
            }
        };
        let restart = match next {
            Next::Event(PipeEvent::Up) => {
                state = State::Down;
                agent = false;
                true
            }
            Next::Event(PipeEvent::Down) => {
                state = State::Down;
                restart_at = None;
                if let Some(session) = session.take() {
                    session.end().await;
                }
                false
            }
            Next::Event(PipeEvent::Started) => {
                if state == State::Starting {
                    state = State::Started;
                    quiet_since = Instant::now();
                }
                false
            }
            Next::Event(PipeEvent::Opened) => {
                if let Some(session) = session.take() {
                    session.end().await;
                }
                false
            }
            Next::Event(PipeEvent::Agent(connected)) => {
                agent = connected;
                quiet_since = Instant::now();
                // An agent that opens the port starts over by itself.
                restart_at = None;
                if !connected && let Some(session) = session.take() {
                    session.end().await;
                }
                false
            }
            Next::Event(PipeEvent::Bytes(bytes)) => {
                if state == State::Started {
                    let session = session
                        .get_or_insert_with(|| start_session(&hub, &writer, &sink));
                    let _ = session.from_agent.send(bytes);
                }
                false
            }
            Next::SessionFailed => {
                session = None;
                if state == State::Started && agent {
                    restart_at = Some(Instant::now() + RESTART_PAUSE);
                }
                false
            }
            Next::Restart => true,
        };
        if restart {
            restart_at = None;
            state = State::Starting;
            sink(Outgoing::StartData);
        }
    }
}

fn start_session(hub: &Arc<Hub>, writer: &Arc<Writer>, sink: &Sink) -> Session {
    let (from_agent, received) = mpsc::unbounded_channel();
    let task = tokio::spawn(serve(hub.clone(), writer.clone(), sink.clone(), received));
    Session { from_agent, task }
}

async fn serve(
    hub: Arc<Hub>,
    writer: Arc<Writer>,
    sink: Sink,
    mut received: mpsc::UnboundedReceiver<Vec<u8>>,
) {
    let (hub_end, link_end) = tokio::io::duplex(16 * 1024);
    let (mut from_hub, mut to_hub) = tokio::io::split(link_end);
    let mut serving = tokio::spawn(hub.clone().serve(hub_end, Peer::Stream("USB device".into())));
    let inbound = async {
        while let Some(bytes) = received.recv().await {
            if to_hub.write_all(&bytes).await.is_err() {
                break;
            }
        }
    };
    let outbound = async {
        loop {
            let mut buffer = vec![0u8; writer.payload().max(1)];
            match from_hub.read(&mut buffer).await {
                Ok(count) if count > 0 => {
                    if writer.write(&buffer[..count]).await.is_err() {
                        break;
                    }
                }
                _ => break,
            }
        }
    };
    let mut announced = false;
    let announce = async {
        hub.wait_for_client(Duration::from_secs(60)).await;
        if let Some(client) = hub.clients().first() {
            announced = true;
            sink(Outgoing::Event(json!({"event": "agent", "agent": describe(client)})));
        }
        std::future::pending::<()>().await
    };
    let mut result = None;
    tokio::select! {
        ended = &mut serving => result = Some(ended),
        _ = inbound => {}
        _ = outbound => {}
        _ = announce => {}
    }
    // Without its other end the hub ends the session and forgets the client.
    drop((from_hub, to_hub));
    let result = match result {
        Some(result) => result,
        None => serving.await,
    };
    if announced {
        let reason = match result {
            Ok(Err(e)) => format!("{e:#}"),
            _ => "connection closed".to_string(),
        };
        sink(Outgoing::Event(json!({"event": "agent", "agent": null, "reason": reason})));
    }
}

fn describe(client: &Client) -> serde_json::Value {
    let info = &client.info;
    json!({
        "name": client.name,
        "os": info.os,
        "os_version": info.os_version,
        "arch": info.arch,
        "user": info.user,
        "elevated": info.elevated,
        "shells": info.shells,
        "agent_version": info.agent_version,
        "session_code": client.fingerprint,
    })
}

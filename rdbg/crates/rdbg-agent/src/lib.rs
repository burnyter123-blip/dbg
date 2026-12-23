//! rdbg agent: runs on the client machine, finds the hub on the laptop and
//! executes its requests.

pub mod conn;
pub mod discovery;
pub mod exec;
pub mod fs;
pub mod platform;
pub mod screen;
pub mod serial;
pub mod session;
pub mod sysinfo;

use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::watch;

/// What the agent reports to its window / console.
#[derive(Debug, Clone)]
pub enum UiEvent {
    Searching,
    Connecting(String),
    Connected {
        hub: String,
        addr: String,
        fingerprint: String,
    },
    Disconnected(String),
    /// Whether the screen is being watched live.
    Watched(bool),
    /// One line for the activity log.
    Log(String),
}

pub type UiSink = Arc<dyn Fn(UiEvent) + Send + Sync>;

/// Run the agent over TCP forever: find the hub, serve it, reconnect when the
/// link drops. [`serial::run`] is the counterpart for the USB device.
///
/// `manual` holds an optional address typed by the user ("host" or
/// "host:port"); it is tried before discovery.
pub async fn run(port: u16, mut manual: watch::Receiver<Option<String>>, ui: UiSink) {
    loop {
        ui(UiEvent::Searching);
        let manual_addr = manual.borrow_and_update().clone();
        let mut target: Option<(SocketAddr, String)> = None;
        if let Some(text) = manual_addr {
            match resolve(&text, port).await {
                Some(addr) => target = Some((addr, text)),
                None => ui(UiEvent::Log(format!("Cannot resolve address {text}"))),
            }
        }
        if target.is_none() {
            tokio::select! {
                found = discovery::discover(port) => target = Some(found),
                _ = manual.changed() => continue,
            }
        }
        let (addr, name) = target.unwrap();
        ui(UiEvent::Connecting(format!("{name} ({addr})")));
        let result = match tokio::time::timeout(
            Duration::from_secs(5),
            tokio::net::TcpStream::connect(addr),
        )
        .await
        {
            Ok(Ok(stream)) => {
                let _ = stream.set_nodelay(true);
                conn::serve(stream, addr.to_string(), &ui).await
            }
            Ok(Err(e)) => Err(anyhow::anyhow!("connect to {addr} failed: {e}")),
            Err(_) => Err(anyhow::anyhow!("connect to {addr} timed out")),
        };
        let reason = match result {
            Ok(()) => "connection closed".to_string(),
            Err(e) => e.to_string(),
        };
        ui(UiEvent::Disconnected(reason));
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

async fn resolve(text: &str, default_port: u16) -> Option<SocketAddr> {
    let text = text.trim();
    if let Ok(addr) = text.parse::<SocketAddr>() {
        return Some(addr);
    }
    if let Ok(ip) = text.parse::<std::net::IpAddr>() {
        return Some(SocketAddr::new(ip, default_port));
    }
    let with_port = if text.rsplit_once(':').is_some_and(|(_, p)| p.parse::<u16>().is_ok()) {
        text.to_string()
    } else {
        format!("{text}:{default_port}")
    };
    tokio::net::lookup_host(with_port).await.ok()?.next()
}

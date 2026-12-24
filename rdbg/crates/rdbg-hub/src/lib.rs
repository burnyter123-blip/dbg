//! rdbg hub: runs in the app, serves agents and offers them as tools.

pub mod client;
pub mod mcp;
pub mod text;
pub mod tools;

use anyhow::{Context, Result, bail};
use client::Client;
use rdbg_proto::stall::StallReader;
use rdbg_proto::{AgentMsg, DEAD_AFTER_SECS, HubMsg, PROTOCOL_VERSION, secure};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};

#[derive(Default)]
pub struct Hub {
    clients: Mutex<Vec<Arc<Client>>>,
}

/// Told to the caller of a tool when there is no client.
const NO_AGENT: &str = "The rdbg agent is not running on the client, or not connected through \
    the USB device yet. Fire the start payload for the client's OS (list_payloads, \
    fire_payload) or start rdbg from the device's drive by hand with `rdbg --serial`.";

impl Hub {
    /// Serve one agent over any byte stream until the link drops.
    pub async fn serve<S>(self: Arc<Self>, mut stream: S, peer: String) -> Result<()>
    where
        S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    {
        let hs =
            tokio::time::timeout(Duration::from_secs(10), secure::handshake(&mut stream, false))
                .await
                .context("handshake timed out")??;
        let (r, w) = tokio::io::split(stream);
        let mut reader = hs.reader(StallReader::new(r, Duration::from_secs(DEAD_AFTER_SECS)));
        let mut writer = hs.writer(w);
        writer
            .send(&HubMsg::Hello {
                hostname: rdbg_proto::hostname(),
                version: PROTOCOL_VERSION,
            })
            .await?;
        let info = match tokio::time::timeout(Duration::from_secs(10), reader.recv::<AgentMsg>())
            .await
            .context("no hello from agent")??
        {
            AgentMsg::Hello(info) => info,
            _ => bail!("agent did not introduce itself"),
        };
        let client = {
            let mut clients = self.clients.lock().unwrap();
            // The same machine connecting again (for example after restarting
            // as administrator) replaces its old entry.
            clients.retain(|c| {
                let same = c.info.hostname == info.hostname && c.peer == peer;
                if same {
                    c.close();
                }
                !same
            });
            let mut name = info.hostname.clone();
            let mut n = 2;
            while clients.iter().any(|c| c.name.eq_ignore_ascii_case(&name)) {
                name = format!("{}-{n}", info.hostname);
                n += 1;
            }
            let client = Client::new(name, info, peer, hs.fingerprint.clone(), writer);
            clients.push(client.clone());
            client
        };
        eprintln!(
            "rdbg-hub: {} connected from {}, session code {}",
            client.name, client.peer, client.fingerprint
        );
        let result = client.read_loop(&mut reader).await;
        client.close();
        self.clients.lock().unwrap().retain(|c| !Arc::ptr_eq(c, &client));
        eprintln!("rdbg-hub: {} disconnected", client.name);
        result
    }

    pub fn clients(&self) -> Vec<Arc<Client>> {
        self.clients.lock().unwrap().clone()
    }

    /// Wait until at least one client is connected or the time is up.
    pub async fn wait_for_client(&self, timeout: Duration) {
        let deadline = tokio::time::Instant::now() + timeout;
        while self.clients().is_empty() && tokio::time::Instant::now() < deadline {
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }

    /// Select a client by name, or the only connected one.
    pub fn pick(&self, name: Option<&str>) -> Result<Arc<Client>, String> {
        let clients = self.clients();
        let names = || {
            clients
                .iter()
                .map(|c| c.name.as_str())
                .collect::<Vec<_>>()
                .join(", ")
        };
        match name {
            Some(name) => clients
                .iter()
                .find(|c| c.name.eq_ignore_ascii_case(name))
                .cloned()
                .ok_or_else(|| {
                    if clients.is_empty() {
                        format!("client '{name}' is not connected (no clients connected)")
                    } else {
                        format!("client '{name}' is not connected (connected: {})", names())
                    }
                }),
            None => match clients.len() {
                0 => Err(NO_AGENT.to_string()),
                1 => Ok(clients[0].clone()),
                _ => Err(format!(
                    "Several clients are connected; pass `client` (one of: {})",
                    names()
                )),
            },
        }
    }
}

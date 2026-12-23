//! rdbg hub: runs on the laptop, accepts agents and exposes them as MCP tools.

#[cfg(target_os = "linux")]
pub mod autonet;
pub mod client;
pub mod mcp;
pub mod text;
pub mod tools;
pub mod web;

use anyhow::{Context, Result, bail};
use client::{Client, Peer};
use rdbg_proto::stall::StallReader;
use rdbg_proto::{
    AgentMsg, DEAD_AFTER_SECS, DISCOVER_MAGIC, HubMsg, PROTOCOL_VERSION, encode_announce, secure,
};
use socket2::{Domain, Protocol, Socket, Type};
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::net::{TcpListener, TcpStream, UdpSocket};

pub struct Hub {
    pub port: u16,
    clients: Mutex<Vec<Arc<Client>>>,
    /// Set when the hub could not open its port.
    pub listen_error: Option<String>,
    /// State of the direct-cable mode, shown by list_clients when not empty.
    pub net_status: Mutex<String>,
}

/// Told to the caller of a tool when an offline hub has no client.
const NO_AGENT: &str = "The rdbg agent is not running on the client, or not connected through \
    the USB device yet. Fire the start payload for the client's OS (list_payloads, \
    fire_payload) or start rdbg from the device's drive by hand with `rdbg --serial`.";

fn socket(addr: SocketAddr, ty: Type, proto: Protocol) -> std::io::Result<Socket> {
    let s = Socket::new(Domain::for_address(addr), ty, Some(proto))?;
    if addr.is_ipv6() {
        s.set_only_v6(true)?;
    }
    if ty == Type::STREAM {
        s.set_reuse_address(true)?;
    }
    s.set_nonblocking(true)?;
    s.bind(&addr.into())?;
    Ok(s)
}

fn tcp_listener(addr: SocketAddr) -> std::io::Result<TcpListener> {
    let s = socket(addr, Type::STREAM, Protocol::TCP)?;
    s.listen(16)?;
    TcpListener::from_std(s.into())
}

fn udp_socket(addr: SocketAddr) -> std::io::Result<UdpSocket> {
    UdpSocket::from_std(socket(addr, Type::DGRAM, Protocol::UDP)?.into())
}

impl Hub {
    /// A hub without network ports. Agents reach it through [`Hub::serve`].
    pub fn offline() -> Arc<Hub> {
        Arc::new(Hub {
            port: 0,
            clients: Mutex::default(),
            listen_error: None,
            net_status: Mutex::default(),
        })
    }

    pub fn is_offline(&self) -> bool {
        self.port == 0
    }

    /// Open the TCP and UDP ports and start serving. Never fails: a port
    /// problem is stored in `listen_error` so the MCP tools can report it.
    pub fn start(port: u16) -> Arc<Hub> {
        let v4 = SocketAddr::from((Ipv4Addr::UNSPECIFIED, port));
        let v6 = SocketAddr::from((Ipv6Addr::UNSPECIFIED, port));
        let listeners = [tcp_listener(v4), tcp_listener(v6)];
        let udp = [udp_socket(v4), udp_socket(v6)];
        // IPv6 may be disabled on the laptop; IPv4 is the one that must work.
        let listen_error = match (&listeners[0], &udp[0]) {
            (Err(e), _) => Some(format!("cannot listen on TCP port {port}: {e}")),
            (_, Err(e)) => Some(format!("cannot listen on UDP port {port}: {e}")),
            _ => None,
        };
        let hub = Arc::new(Hub {
            port,
            clients: Mutex::new(Vec::new()),
            listen_error,
            net_status: Mutex::default(),
        });
        if let Some(e) = &hub.listen_error {
            eprintln!("rdbg-hub: {e}");
            return hub;
        }
        for listener in listeners.into_iter().flatten() {
            let hub = hub.clone();
            tokio::spawn(async move {
                loop {
                    match listener.accept().await {
                        Ok((stream, addr)) => {
                            let hub = hub.clone();
                            tokio::spawn(async move {
                                // Errors here are ordinary disconnects or port
                                // scanners; one line in the log is enough.
                                if let Err(e) = hub.serve_tcp(stream, addr).await {
                                    eprintln!("rdbg-hub: {addr}: connection ended ({e:#})");
                                }
                            });
                        }
                        Err(_) => tokio::time::sleep(Duration::from_millis(200)).await,
                    }
                }
            });
        }
        for sock in udp.into_iter().flatten() {
            tokio::spawn(async move {
                let announce = encode_announce(port, &rdbg_proto::hostname());
                let mut buf = [0u8; 64];
                loop {
                    match sock.recv_from(&mut buf).await {
                        Ok((n, from)) if &buf[..n] == DISCOVER_MAGIC => {
                            let _ = sock.send_to(&announce, from).await;
                        }
                        Ok(_) => {}
                        Err(_) => tokio::time::sleep(Duration::from_millis(200)).await,
                    }
                }
            });
        }
        eprintln!("rdbg-hub: listening on port {port} (TCP and UDP)");
        hub
    }

    async fn serve_tcp(self: Arc<Self>, stream: TcpStream, addr: SocketAddr) -> Result<()> {
        let _ = stream.set_nodelay(true);
        // A browser asking for the agent download page, not an agent.
        if web::is_http(&stream).await {
            return web::serve(stream, addr).await;
        }
        self.serve(stream, Peer::Network(addr)).await
    }

    /// Serve one agent over any byte stream until the link drops.
    pub async fn serve<S>(self: Arc<Self>, mut stream: S, peer: Peer) -> Result<()>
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
                let same = c.info.hostname == info.hostname && c.peer.same_place(&peer);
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
        if let Some(e) = &self.listen_error {
            return Err(format!(
                "{e}. Another rdbg-hub is probably running (a second Claude Code session?); \
                 close it and reconnect this MCP server."
            ));
        }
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
                0 if self.is_offline() => Err(NO_AGENT.to_string()),
                0 => Err(format!(
                    "No client connected. Start rdbg on the client machine; it finds this \
                     laptop automatically when both are on the same network (hub port {}). \
                     Use list_clients with wait_s to wait for it.",
                    self.port
                )),
                1 => Ok(clients[0].clone()),
                _ => Err(format!(
                    "Several clients are connected; pass `client` (one of: {})",
                    names()
                )),
            },
        }
    }
}

//! Find the hub by probing every network interface.

use rdbg_proto::{DISCOVER_MAGIC, decode_announce};
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr, SocketAddrV4, SocketAddrV6};
use std::time::Duration;
use tokio::net::UdpSocket;
use tokio::sync::mpsc;

/// Probe until a hub answers. Returns its TCP address and hostname.
pub async fn discover(port: u16) -> (SocketAddr, String) {
    loop {
        if let Some(found) = round(port).await {
            return found;
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
}

/// (local bind address, probe destination) for every usable interface.
fn probe_targets(port: u16) -> Vec<(SocketAddr, SocketAddr)> {
    let any4 = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 0));
    // Loopback first, for a hub running on the same machine.
    let mut targets = vec![(any4, SocketAddr::from((Ipv4Addr::LOCALHOST, port)))];
    for iface in if_addrs::get_if_addrs().unwrap_or_default() {
        if iface.is_loopback() {
            continue;
        }
        match &iface.addr {
            if_addrs::IfAddr::V4(a) => {
                let bind = SocketAddr::from((a.ip, 0));
                let mask = u32::from(a.netmask);
                let directed = Ipv4Addr::from(u32::from(a.ip) | !mask);
                let bcast = a.broadcast.unwrap_or(directed);
                targets.push((bind, SocketAddr::from((bcast, port))));
                targets.push((bind, SocketAddr::from((Ipv4Addr::BROADCAST, port))));
            }
            if_addrs::IfAddr::V6(a) => {
                // Link-local addresses exist without DHCP or any setup, which
                // is what makes a bare LAN cable between two machines work.
                let link_local = a.ip.segments()[0] & 0xffc0 == 0xfe80;
                if let (true, Some(index)) = (link_local, iface.index) {
                    let all_nodes = Ipv6Addr::new(0xff02, 0, 0, 0, 0, 0, 0, 1);
                    targets.push((
                        SocketAddr::V6(SocketAddrV6::new(a.ip, 0, 0, index)),
                        SocketAddr::V6(SocketAddrV6::new(all_nodes, port, 0, index)),
                    ));
                }
            }
        }
    }
    targets
}

async fn round(port: u16) -> Option<(SocketAddr, String)> {
    let (tx, mut rx) = mpsc::channel(4);
    let mut tasks = Vec::new();
    for (bind, dest) in probe_targets(port) {
        let tx = tx.clone();
        tasks.push(tokio::spawn(async move {
            let Ok(sock) = UdpSocket::bind(bind).await else {
                return;
            };
            let _ = sock.set_broadcast(true);
            if sock.send_to(DISCOVER_MAGIC, dest).await.is_err() {
                return;
            }
            let mut buf = [0u8; 512];
            while let Ok((n, mut from)) = sock.recv_from(&mut buf).await {
                if let Some((tcp_port, name)) = decode_announce(&buf[..n]) {
                    from.set_port(tcp_port);
                    let _ = tx.send((from, name)).await;
                    return;
                }
            }
        }));
    }
    drop(tx);
    let found = tokio::time::timeout(Duration::from_millis(1500), rx.recv())
        .await
        .ok()
        .flatten();
    for t in tasks {
        t.abort();
    }
    found
}

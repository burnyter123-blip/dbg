//! Direct-cable mode for the laptop's LAN port (Linux with NetworkManager).
//!
//! A cable plugged straight into a client has no DHCP server on it, so
//! NetworkManager's normal wired profile never finishes connecting and the
//! port ends up down. While the hub runs, this module watches the wired
//! ports; when one has a cable but gets no address for a while, it activates
//! a profile with a fixed address in the self-assigned (link-local) range,
//! which a client without DHCP also ends up in. Unplugging
//! the cable ends that profile, and the next cable gets the normal one again.

use crate::Hub;
use std::collections::HashMap;
use std::process::Command;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

pub const PROFILE: &str = "rdbg-direct";
/// The laptop's address in direct-cable mode. It lies in the range machines
/// assign themselves without DHCP, so the client reaches it unconfigured, and
/// it is fixed so the download page always has the same address.
pub const ADDRESS: &str = "169.254.47.1";
/// How long a port may wait for DHCP before it is switched. DHCP on a normal
/// network answers within a few seconds.
const WAIT: Duration = Duration::from_secs(12);
const POLL: Duration = Duration::from_secs(3);

static ACTIVATED: AtomicBool = AtomicBool::new(false);

#[derive(Debug, PartialEq)]
pub struct Device {
    pub name: String,
    pub state: String,
    pub connection: String,
}

/// Parse `nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status`, keeping
/// Ethernet devices.
pub fn parse_devices(output: &str) -> Vec<Device> {
    output
        .lines()
        .filter_map(|line| {
            let mut parts = line.splitn(4, ':');
            let (name, ty, state, connection) =
                (parts.next()?, parts.next()?, parts.next()?, parts.next()?);
            (ty == "ethernet").then(|| Device {
                name: name.to_string(),
                state: state.to_string(),
                connection: connection.to_string(),
            })
        })
        .collect()
}

/// A port with a cable in it that has no working connection.
pub fn needs_direct_mode(device: &Device) -> bool {
    device.connection != PROFILE
        && (device.state.starts_with("connecting") || device.state == "disconnected")
}

fn nmcli(args: &[&str]) -> Result<String, String> {
    // LC_ALL=C: the state names are translated otherwise.
    let out = Command::new("nmcli")
        .args(args)
        .env("LC_ALL", "C")
        .output()
        .map_err(|e| e.to_string())?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

/// Real hardware (not docker/veth devices) with a cable plugged in.
fn has_cable(name: &str) -> bool {
    let dir = format!("/sys/class/net/{name}");
    std::path::Path::new(&format!("{dir}/device")).exists()
        && std::fs::read_to_string(format!("{dir}/carrier")).is_ok_and(|c| c.trim() == "1")
}

fn activate(device: &str) -> Result<(), String> {
    let existing = nmcli(&["-t", "-f", "NAME", "connection", "show"])?;
    if !existing.lines().any(|name| name == PROFILE) {
        // Owned by the user, so no administrator password is needed.
        let user = std::env::var("USER").unwrap_or_default();
        nmcli(&[
            "connection", "add", "type", "ethernet", "con-name", PROFILE,
            "connection.autoconnect", "no",
            "connection.permissions", &format!("user:{user}"),
        ])?;
    }
    // Also brings a profile made by an older hub up to date.
    nmcli(&[
        "connection", "modify", PROFILE,
        "ipv4.method", "manual", "ipv4.addresses", &format!("{ADDRESS}/16"),
        "ipv4.never-default", "yes", "ipv6.method", "link-local",
    ])?;
    nmcli(&["--wait", "20", "connection", "up", PROFILE, "ifname", device])?;
    ACTIVATED.store(true, Ordering::Relaxed);
    Ok(())
}

/// Parse `ip -4 neigh show dev <port>`: addresses of machines on the cable
/// that are outside the self-assigned range, i.e. clients with a fixed address.
pub fn parse_fixed_neighbors(output: &str) -> Vec<String> {
    output
        .lines()
        .filter(|line| line.contains(" lladdr "))
        .filter_map(|line| line.split(' ').next())
        .filter(|ip| ip.parse::<std::net::Ipv4Addr>().is_ok_and(|ip| !ip.is_link_local()))
        .map(str::to_string)
        .collect()
}

/// A client with a fixed address reaches the laptop, but the answers would
/// leave through the laptop's default route (Wi-Fi). Send them down the cable.
fn route_fixed_clients(device: &str, routed: &mut Vec<String>) {
    let Ok(out) = Command::new("ip").args(["-4", "neigh", "show", "dev", device]).output() else {
        return;
    };
    for ip in parse_fixed_neighbors(&String::from_utf8_lossy(&out.stdout)) {
        if routed.contains(&ip) {
            continue;
        }
        match nmcli(&["device", "modify", device, "+ipv4.routes", &format!("{ip}/32")]) {
            Ok(_) => eprintln!("rdbg-hub: client {ip} on {device} has a fixed address; routing it over the cable"),
            Err(e) => eprintln!("rdbg-hub: could not add a route to {ip} on {device}: {e}"),
        }
        // Remembered on failure too, so the error is not repeated every poll.
        routed.push(ip);
    }
}

/// Start watching the wired ports. Does nothing without NetworkManager.
pub fn spawn(hub: Arc<Hub>) {
    if nmcli(&["--version"]).is_err() {
        return;
    }
    std::thread::spawn(move || {
        let mut waiting: HashMap<String, Instant> = HashMap::new();
        let mut retry_after: HashMap<String, Instant> = HashMap::new();
        // Fixed-address clients that got a route, per port in direct mode.
        let mut routed: HashMap<String, Vec<String>> = HashMap::new();
        loop {
            let mut status = String::new();
            let devices = nmcli(&["-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device", "status"])
                .map(|out| parse_devices(&out))
                .unwrap_or_default();
            for device in devices {
                let name = &device.name;
                if device.connection != PROFILE {
                    routed.remove(name);
                } else if device.state == "connected" {
                    route_fixed_clients(name, routed.entry(name.clone()).or_default());
                    status = format!(
                        "Direct-cable mode is active on LAN port {name} (no DHCP; this \
                         laptop is {ADDRESS})."
                    );
                }
                let blocked = retry_after.get(name).is_some_and(|t| Instant::now() < *t);
                if !needs_direct_mode(&device) || !has_cable(name) || blocked {
                    waiting.remove(name);
                    continue;
                }
                let since = *waiting.entry(name.clone()).or_insert_with(Instant::now);
                if since.elapsed() < WAIT {
                    continue;
                }
                waiting.remove(name);
                eprintln!("rdbg-hub: {name} has a cable but no network; switching it to direct-cable mode");
                if let Err(e) = activate(name) {
                    eprintln!("rdbg-hub: could not switch {name}: {e}");
                    status = format!("Could not switch LAN port {name} to direct-cable mode: {e}");
                    retry_after.insert(name.clone(), Instant::now() + Duration::from_secs(60));
                }
            }
            *hub.net_status.lock().unwrap() = status;
            std::thread::sleep(POLL);
        }
    });
}

/// Give the port back to its normal profile when the hub exits.
pub fn shutdown() {
    if ACTIVATED.load(Ordering::Relaxed) {
        let _ = nmcli(&["connection", "down", PROFILE]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_and_decides() {
        let out = "enp0s31f6:ethernet:connecting (getting IP configuration):Wired connection 1\n\
                   veth1:ethernet:connected (externally):veth1\n\
                   eth1:ethernet:disconnected:\n\
                   eth2:ethernet:unavailable:\n\
                   eth3:ethernet:connected:rdbg-direct\n\
                   eth4:ethernet:connecting (getting IP configuration):rdbg-direct\n\
                   eth5:ethernet:connected:Office: LAN\n\
                   wlp0s20f3:wifi:disconnected:\n";
        let devices = parse_devices(out);
        assert_eq!(devices.len(), 7);
        assert_eq!(devices[6].connection, "Office: LAN");
        let needing: Vec<&str> = devices
            .iter()
            .filter(|d| needs_direct_mode(d))
            .map(|d| d.name.as_str())
            .collect();
        assert_eq!(needing, ["enp0s31f6", "eth1"]);

        let neighbors = "192.168.100.35 lladdr d8:5e:d3:09:b0:b6 STALE \n\
                         169.254.12.7 lladdr d8:5e:d3:09:b0:b7 REACHABLE \n\
                         192.168.100.1 FAILED \n";
        assert_eq!(parse_fixed_neighbors(neighbors), ["192.168.100.35"]);
    }
}

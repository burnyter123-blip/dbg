//! Direct-cable mode for the laptop's LAN port (Linux with NetworkManager).
//!
//! A cable plugged straight into a client has no DHCP server on it, so
//! NetworkManager's normal wired profile never finishes connecting and the
//! port ends up down. While the hub runs, this module watches the wired
//! ports; when one has a cable but gets no address for a while, it activates
//! a profile that only uses self-assigned (link-local) addresses. Unplugging
//! the cable ends that profile, and the next cable gets the normal one again.

use crate::Hub;
use std::collections::HashMap;
use std::process::Command;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

pub const PROFILE: &str = "rdbg-direct";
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
            "ipv4.method", "link-local", "ipv6.method", "link-local",
            "connection.autoconnect", "no",
            "connection.permissions", &format!("user:{user}"),
        ])?;
    }
    nmcli(&["--wait", "20", "connection", "up", PROFILE, "ifname", device])?;
    ACTIVATED.store(true, Ordering::Relaxed);
    Ok(())
}

/// Start watching the wired ports. Does nothing without NetworkManager.
pub fn spawn(hub: Arc<Hub>) {
    if nmcli(&["--version"]).is_err() {
        return;
    }
    std::thread::spawn(move || {
        let mut waiting: HashMap<String, Instant> = HashMap::new();
        let mut retry_after: HashMap<String, Instant> = HashMap::new();
        loop {
            let mut status = String::new();
            let devices = nmcli(&["-t", "-f", "DEVICE,TYPE,STATE,CONNECTION", "device", "status"])
                .map(|out| parse_devices(&out))
                .unwrap_or_default();
            for device in devices {
                let name = &device.name;
                if device.connection == PROFILE {
                    status = format!(
                        "Direct-cable mode is active on LAN port {name} (no DHCP, \
                         self-assigned addresses)."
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
    }
}

use serde_json::{Value, json};
use std::net::Ipv4Addr;

const AIR: [(&str, i64, Option<&str>); 6] = [
    ("Workshop", -47, Some("workshop-2026")),
    ("Front Desk", -58, Some("frontdesk")),
    ("Guests", -64, None),
    ("PVE Lab", -69, Some("proxmox-lab")),
    ("Printer Setup 4F2A", -76, None),
    ("Neighbour 5", -84, Some("not-for-you")),
];
const MOST_SAVED: usize = 4;
pub const NEEDS_ON: &str = "turn the network on first";

pub struct Network {
    enabled: bool,
    state: &'static str,
    ssid: Option<String>,
    problem: Option<String>,
    address: Ipv4Addr,
    prefix: u8,
    dhcp: bool,
    dns: String,
    saved: Vec<(String, String)>,
    pub attempt: u64,
}

impl Default for Network {
    fn default() -> Network {
        Network {
            enabled: false,
            state: "off",
            ssid: None,
            problem: None,
            address: Ipv4Addr::new(10, 87, 162, 1),
            prefix: 24,
            dhcp: true,
            dns: String::new(),
            saved: Vec::new(),
            attempt: 0,
        }
    }
}

fn in_air(ssid: &str) -> Option<(i64, Option<&'static str>)> {
    AIR.iter().find(|(name, ..)| *name == ssid).map(|(_, signal, password)| (*signal, *password))
}

fn address(text: &str, what: &str) -> Result<Ipv4Addr, String> {
    text.parse().map_err(|_| format!("{what} must be an address like 10.87.162.1"))
}

impl Network {
    pub fn is_enabled(&self) -> bool {
        self.enabled
    }

    pub fn status(&self) -> Value {
        let online = self.state == "online";
        let signal = self.ssid.as_deref().filter(|_| online).and_then(in_air).map(|(signal, _)| signal);
        json!({
            "enabled": self.enabled,
            "state": self.state,
            "ssid": self.ssid,
            "signal": signal,
            "problem": self.problem,
            "uplink": online.then_some("192.168.1.57"),
            "address": self.address.to_string(),
            "prefix": self.prefix,
            "dhcp": self.dhcp,
            "dns": self.dns,
            "saved": self.saved.iter().map(|(ssid, _)| ssid).collect::<Vec<_>>(),
        })
    }

    pub fn set(&mut self, params: &Value) -> Result<(), String> {
        let (mut address_now, mut prefix, mut dns) = (self.address, self.prefix, self.dns.clone());
        if let Some(text) = params.get("address") {
            address_now = address(text.as_str().unwrap_or(""), "address")?;
        }
        if let Some(number) = params.get("prefix") {
            prefix = number
                .as_u64()
                .filter(|prefix| (8..=30).contains(prefix))
                .ok_or("prefix must be between 8 and 30")? as u8;
        }
        if let Some(text) = params.get("dns") {
            dns = text.as_str().ok_or("dns must be a string")?.to_string();
            if !dns.is_empty() {
                address(&dns, "dns")?;
            }
        }
        let host = u32::from(address_now) & (u32::MAX >> prefix);
        if host == 0 || host == u32::MAX >> prefix {
            return Err("address must be one that a device can have in this network".to_string());
        }
        let dhcp = match params.get("dhcp") {
            Some(on) => on.as_bool().ok_or("dhcp must be true or false")?,
            None => self.dhcp,
        };
        let enabled = match params.get("enabled") {
            Some(on) => on.as_bool().ok_or("enabled must be true or false")?,
            None => self.enabled,
        };
        (self.address, self.prefix, self.dns, self.dhcp) = (address_now, prefix, dns, dhcp);
        if enabled != self.enabled {
            self.enabled = enabled;
            self.attempt += 1;
            self.problem = None;
            self.ssid = None;
            self.state = if enabled { "idle" } else { "off" };
            let known = self.saved.iter().filter_map(|(ssid, _)| Some((in_air(ssid)?.0, ssid)));
            if let (true, Some((_, ssid))) = (enabled, known.max()) {
                self.ssid = Some(ssid.clone());
                self.state = "joining";
            }
        }
        Ok(())
    }

    pub fn scan(&self) -> Result<Value, String> {
        if !self.enabled {
            return Err(NEEDS_ON.to_string());
        }
        let networks: Vec<Value> = AIR
            .iter()
            .map(|(ssid, signal, password)| {
                json!({
                    "ssid": ssid,
                    "signal": signal,
                    "secured": password.is_some(),
                    "saved": self.saved.iter().any(|(saved, _)| saved == ssid),
                })
            })
            .collect();
        Ok(json!({"networks": networks}))
    }

    pub fn join(&mut self, params: &Value) -> Result<(), String> {
        if !self.enabled {
            return Err(NEEDS_ON.to_string());
        }
        let ssid = params["ssid"].as_str().filter(|ssid| (1..=32).contains(&ssid.len()));
        let ssid = ssid.ok_or("ssid must be a name of 1 to 32 bytes")?.to_string();
        if let Some(password) = params.get("password") {
            let password = password.as_str().ok_or("password must be a string")?.to_string();
            self.saved.retain(|(saved, _)| *saved != ssid);
            self.saved.push((ssid.clone(), password));
        }
        self.attempt += 1;
        self.ssid = Some(ssid);
        self.problem = None;
        self.state = "joining";
        Ok(())
    }

    pub fn finish_joining(&mut self) {
        let Some(ssid) = self.ssid.clone() else { return };
        let given = self.saved.iter().find(|(saved, _)| *saved == ssid).map(|(_, password)| password.clone());
        let problem = match (in_air(&ssid), given.as_deref()) {
            (None, _) => Some("This Wi-Fi was not found."),
            (Some((_, Some(_))), None | Some("")) => Some("This Wi-Fi needs a password."),
            (Some((_, Some(right))), Some(given)) if right != given => Some("The password is wrong."),
            _ => None,
        };
        match problem {
            Some(problem) => {
                self.saved.retain(|(saved, _)| *saved != ssid);
                self.problem = Some(problem.to_string());
                self.state = "failed";
            }
            None => {
                if given.is_none() {
                    self.saved.push((ssid, String::new()));
                }
                if self.saved.len() > MOST_SAVED {
                    self.saved.remove(0);
                }
                self.state = "online";
            }
        }
    }

    pub fn forget(&mut self, params: &Value) -> Result<(), String> {
        let ssid = params["ssid"].as_str().ok_or("ssid must be a string")?;
        let before = self.saved.len();
        self.saved.retain(|(saved, _)| saved != ssid);
        if self.saved.len() == before {
            return Err("this Wi-Fi is not saved".to_string());
        }
        if self.ssid.as_deref() == Some(ssid) && self.enabled {
            self.attempt += 1;
            self.ssid = None;
            self.problem = None;
            self.state = "idle";
        }
        Ok(())
    }
}

//! Facts about the machine, sent to the hub when connecting.

use rdbg_proto::AgentInfo;

pub fn collect() -> AgentInfo {
    AgentInfo {
        hostname: rdbg_proto::hostname(),
        os: std::env::consts::OS.to_string(),
        os_version: os_version(),
        arch: std::env::consts::ARCH.to_string(),
        user: user(),
        elevated: crate::platform::is_elevated(),
        shells: crate::exec::available_shells(),
        agent_version: env!("CARGO_PKG_VERSION").to_string(),
    }
}

fn user() -> String {
    let name = std::env::var("USERNAME")
        .or_else(|_| std::env::var("USER"))
        .unwrap_or_else(|_| "unknown".into());
    match std::env::var("USERDOMAIN") {
        Ok(domain) if cfg!(windows) && !domain.is_empty() => format!("{domain}\\{name}"),
        _ => name,
    }
}

#[cfg(windows)]
fn os_version() -> String {
    use std::os::windows::process::CommandExt;
    // "Microsoft Windows [Version 10.0.19045.3803]"
    std::process::Command::new("cmd")
        .args(["/d", "/c", "ver"])
        .creation_flags(crate::platform::CREATE_NO_WINDOW)
        .output()
        .ok()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Windows".into())
}

#[cfg(not(windows))]
fn os_version() -> String {
    let pretty = std::fs::read_to_string("/etc/os-release")
        .ok()
        .and_then(|s| {
            s.lines()
                .find_map(|l| l.strip_prefix("PRETTY_NAME="))
                .map(|v| v.trim_matches('"').to_string())
        })
        .unwrap_or_else(|| std::env::consts::OS.to_string());
    match std::fs::read_to_string("/proc/sys/kernel/osrelease") {
        Ok(k) => format!("{pretty}, kernel {}", k.trim()),
        Err(_) => pretty,
    }
}

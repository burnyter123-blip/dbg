#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
mod gui;

use rdbg_agent::{UiEvent, UiSink};
use std::sync::Arc;
use tokio::sync::watch;

pub struct Args {
    pub address: Option<String>,
    pub port: u16,
    pub headless: bool,
}

fn parse_args() -> Args {
    let mut args = Args {
        address: None,
        port: rdbg_proto::PORT,
        headless: !cfg!(windows),
    };
    let mut it = std::env::args().skip(1);
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--headless" => args.headless = true,
            "--port" => {
                if let Some(p) = it.next().and_then(|p| p.parse().ok()) {
                    args.port = p;
                }
            }
            "-h" | "--help" => {
                println!(
                    "rdbg {} - remote debug agent\n\n\
                     Usage: rdbg [ADDRESS[:PORT]] [--port N] [--headless]\n\n\
                     Without ADDRESS the laptop is found automatically on every network\n\
                     this machine is connected to.",
                    env!("CARGO_PKG_VERSION")
                );
                std::process::exit(0);
            }
            other if !other.starts_with('-') => args.address = Some(other.to_string()),
            other => eprintln!("ignoring unknown option {other}"),
        }
    }
    args
}

fn console_sink() -> UiSink {
    Arc::new(|event| match event {
        UiEvent::Searching => eprintln!("Searching for the laptop (rdbg-hub) ..."),
        UiEvent::Connecting(to) => eprintln!("Connecting to {to} ..."),
        UiEvent::Connected {
            hub,
            addr,
            fingerprint,
        } => eprintln!("Connected to {hub} ({addr}). Session code: {fingerprint}"),
        UiEvent::Disconnected(why) => eprintln!("Disconnected: {why}"),
        UiEvent::Log(line) => eprintln!("{line}"),
    })
}

pub fn run_console(args: Args) {
    eprintln!(
        "rdbg {} on {} - administrator: {}. Press Ctrl+C to quit.",
        env!("CARGO_PKG_VERSION"),
        rdbg_proto::hostname(),
        if rdbg_agent::platform::is_elevated() { "yes" } else { "no" }
    );
    let runtime = tokio::runtime::Runtime::new().expect("tokio runtime");
    runtime.block_on(async {
        // The sender must stay alive: a closed channel would end discovery.
        let (_manual_tx, manual_rx) = watch::channel(args.address.clone());
        tokio::select! {
            _ = rdbg_agent::run(args.port, manual_rx, console_sink()) => {}
            _ = tokio::signal::ctrl_c() => eprintln!("Quit."),
        }
    });
    // Dropping the runtime drops every running command, which kills it.
    drop(runtime);
}

fn main() {
    let args = parse_args();
    rdbg_agent::platform::kill_children_on_exit();
    #[cfg(windows)]
    if !args.headless {
        gui::run(args);
        return;
    }
    run_console(args);
}

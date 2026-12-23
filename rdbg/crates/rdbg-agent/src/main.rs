#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
mod gui;

use rdbg_agent::serial::SerialTarget;
use rdbg_agent::{UiEvent, UiSink};
use std::sync::Arc;
use tokio::sync::watch;

pub struct Args {
    pub address: Option<String>,
    pub port: u16,
    /// Use the USB device's serial port instead of the network.
    pub serial: Option<SerialTarget>,
    pub headless: bool,
    /// Ask for administrator rights first (Windows).
    pub admin: bool,
}

fn parse_args() -> Args {
    let mut args = Args {
        address: None,
        port: rdbg_proto::PORT,
        serial: None,
        headless: !cfg!(windows),
        admin: false,
    };
    let mut it = std::env::args().skip(1).peekable();
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--headless" => args.headless = true,
            #[cfg(windows)]
            "--admin" => args.admin = true,
            "--port" => {
                if let Some(p) = it.next().and_then(|p| p.parse().ok()) {
                    args.port = p;
                }
            }
            "--serial" => {
                args.serial = Some(match it.next_if(|next| !next.starts_with('-')) {
                    Some(path) => SerialTarget::Path(path),
                    None => SerialTarget::Detect,
                });
            }
            // Administrator rights are requested through programs that do not
            // pass these variables on.
            #[cfg(unix)]
            "--display" | "--xauthority" => {
                let name = if arg == "--display" { "DISPLAY" } else { "XAUTHORITY" };
                if let Some(value) = it.next() {
                    // Safe: there is only one thread yet.
                    unsafe { std::env::set_var(name, value) };
                }
            }
            "-h" | "--help" => {
                println!(
                    "rdbg {} - remote debug agent\n\n\
                     Usage: rdbg [ADDRESS[:PORT]] [--port N] [--headless]\n       \
                     rdbg --serial [PATH] [--headless]\n\n\
                     Without ADDRESS the laptop is found automatically on every network\n\
                     this machine is connected to.\n\n\
                     --serial connects through the plugged-in USB device instead of the\n\
                     network. Without PATH (such as /dev/ttyACM0 or COM3) the device is\n\
                     found by its USB id. rdbg quits when the device is unplugged.\n\n\
                     --admin (Windows) asks for administrator rights first.",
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

fn console_sink(searching: &'static str) -> UiSink {
    Arc::new(move |event| match event {
        UiEvent::Searching => eprintln!("{searching}"),
        UiEvent::Connecting(to) => eprintln!("Connecting to {to} ..."),
        UiEvent::Connected {
            hub,
            addr,
            fingerprint,
        } => eprintln!("Connected to {hub} ({addr}). Session code: {fingerprint}"),
        UiEvent::Disconnected(why) => eprintln!("Disconnected: {why}"),
        UiEvent::Watched(true) => eprintln!("The screen is being watched."),
        UiEvent::Watched(false) => eprintln!("The screen is no longer watched."),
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
        let agent = async {
            match args.serial {
                Some(target) => {
                    let sink = console_sink("Waiting for the USB device ...");
                    rdbg_agent::serial::run(target, sink).await;
                }
                None => {
                    // The sender must stay alive: a closed channel would end discovery.
                    let (_manual_tx, manual_rx) = watch::channel(args.address);
                    let sink = console_sink("Searching for the laptop (rdbg-hub) ...");
                    rdbg_agent::run(args.port, manual_rx, sink).await;
                }
            }
        };
        tokio::select! {
            _ = agent => {}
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

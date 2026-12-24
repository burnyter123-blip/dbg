#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
mod gui;

use rdbg_agent::serial::SerialTarget;
use rdbg_agent::{UiEvent, UiSink};
use std::sync::Arc;

pub struct Args {
    pub serial: SerialTarget,
    pub headless: bool,
    /// Ask for administrator rights first (Windows).
    pub admin: bool,
}

fn parse_args() -> Args {
    let mut args = Args {
        serial: SerialTarget::Detect,
        headless: !cfg!(windows),
        admin: false,
    };
    let mut it = std::env::args().skip(1).peekable();
    while let Some(arg) = it.next() {
        match arg.as_str() {
            "--headless" => args.headless = true,
            #[cfg(windows)]
            "--admin" => args.admin = true,
            "--serial" => {
                args.serial = match it.next_if(|next| !next.starts_with('-')) {
                    Some(path) => SerialTarget::Path(path),
                    None => SerialTarget::Detect,
                };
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
                     Usage: rdbg [--serial [PATH]] [--headless]\n\n\
                     Connects through the plugged-in USB device, which is found by its USB\n\
                     id. --serial PATH (such as /dev/ttyACM0 or COM3) names its port.\n\
                     rdbg quits when the device is unplugged.\n\n\
                     --admin (Windows) asks for administrator rights first.",
                    env!("CARGO_PKG_VERSION")
                );
                std::process::exit(0);
            }
            other => eprintln!("ignoring unknown option {other}"),
        }
    }
    args
}

fn console_sink() -> UiSink {
    Arc::new(|event| match event {
        UiEvent::Searching => eprintln!("Waiting for the USB device ..."),
        UiEvent::Connecting(to) => eprintln!("Found the device on {to}. Waiting for the app ..."),
        UiEvent::Connected {
            hub,
            addr,
            fingerprint,
        } => eprintln!("Connected to {hub} ({addr}). Session code: {fingerprint}"),
        UiEvent::Disconnected(why) => eprintln!("Disconnected: {why}"),
        UiEvent::Watched(true) => eprintln!("The screen is being watched."),
        UiEvent::Watched(false) => eprintln!("The screen is no longer watched."),
        UiEvent::Log(_, line) => eprintln!("{line}"),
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
        tokio::select! {
            _ = rdbg_agent::serial::run(args.serial, console_sink()) => {}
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

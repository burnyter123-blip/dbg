//! The status window shown on Windows.

use crate::Args;
use native_windows_gui as nwg;
use rdbg_agent::serial::SerialTarget;
use rdbg_agent::{UiEvent, UiSink, platform};
use std::cell::RefCell;
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};
use tokio::sync::watch;

#[derive(Default)]
struct Ui {
    window: nwg::Window,
    icon: nwg::Icon,
    bold: nwg::Font,
    mono: nwg::Font,
    status: nwg::Label,
    detail: nwg::Label,
    addr_label: nwg::Label,
    addr: nwg::TextInput,
    connect: nwg::Button,
    log: nwg::TextBox,
    admin: nwg::Button,
    quit: nwg::Button,
    notice: nwg::Notice,
}

fn build(args: &Args, elevated: bool) -> Result<Ui, nwg::NwgError> {
    let mut ui = Ui::default();
    nwg::Font::builder()
        .family("Segoe UI")
        .size(19)
        .weight(700)
        .build(&mut ui.bold)?;
    nwg::Font::builder().family("Consolas").size(15).build(&mut ui.mono)?;
    let resources = nwg::EmbedResource::load(None)?;
    nwg::Icon::builder()
        .source_embed(Some(&resources))
        .source_embed_id(1)
        .build(&mut ui.icon)?;
    nwg::Window::builder()
        .title("rdbg - Remote Debug")
        .icon(Some(&ui.icon))
        .size((520, 440))
        .center(true)
        .flags(nwg::WindowFlags::WINDOW | nwg::WindowFlags::MINIMIZE_BOX | nwg::WindowFlags::VISIBLE)
        .build(&mut ui.window)?;
    nwg::Label::builder()
        .text("Starting ...")
        .font(Some(&ui.bold))
        .position((12, 10))
        .size((496, 24))
        .parent(&ui.window)
        .build(&mut ui.status)?;
    nwg::Label::builder()
        .text(&detail_text(elevated, None))
        .position((12, 36))
        .size((496, 20))
        .parent(&ui.window)
        .build(&mut ui.detail)?;
    nwg::Label::builder()
        .text("Laptop address (only needed if it is not found automatically):")
        .position((12, 64))
        .size((496, 20))
        .parent(&ui.window)
        .build(&mut ui.addr_label)?;
    nwg::TextInput::builder()
        .text(args.address.as_deref().unwrap_or(""))
        .position((12, 86))
        .size((384, 24))
        .parent(&ui.window)
        .build(&mut ui.addr)?;
    ui.addr.set_enabled(args.serial.is_none());
    nwg::Button::builder()
        .text("Connect")
        .enabled(args.serial.is_none())
        .position((404, 85))
        .size((104, 26))
        .parent(&ui.window)
        .build(&mut ui.connect)?;
    nwg::TextBox::builder()
        .font(Some(&ui.mono))
        .readonly(true)
        .flags(
            nwg::TextBoxFlags::VISIBLE | nwg::TextBoxFlags::VSCROLL | nwg::TextBoxFlags::AUTOVSCROLL,
        )
        .position((12, 122))
        .size((496, 266))
        .parent(&ui.window)
        .build(&mut ui.log)?;
    nwg::Button::builder()
        .text(if elevated { "Running as administrator" } else { "Restart as administrator" })
        .enabled(!elevated)
        .position((12, 398))
        .size((210, 30))
        .parent(&ui.window)
        .build(&mut ui.admin)?;
    nwg::Button::builder()
        .text("Quit")
        .position((404, 398))
        .size((104, 30))
        .parent(&ui.window)
        .build(&mut ui.quit)?;
    nwg::Notice::builder().parent(&ui.window).build(&mut ui.notice)?;
    Ok(ui)
}

fn detail_text(elevated: bool, fingerprint: Option<&str>) -> String {
    // The PC's name can be too long for the line, so it comes last.
    format!(
        "Session code: {}    Administrator: {}    This PC: {}",
        fingerprint.unwrap_or("-"),
        if elevated { "yes" } else { "no" },
        rdbg_proto::hostname()
    )
}

fn relaunch_args(args: &Args, address: &str) -> String {
    let mut text = format!("--port {}", args.port);
    match &args.serial {
        Some(SerialTarget::Path(path)) => text.push_str(&format!(" --serial \"{path}\"")),
        Some(SerialTarget::Detect) => text.push_str(" --serial"),
        None => {}
    }
    match address.trim() {
        "" => text,
        address => format!("\"{address}\" {text}"),
    }
}

pub fn run(args: Args) {
    let elevated = platform::is_elevated();
    // The person at the PC answers the prompt. Without the rights the agent
    // still starts, and its window says so.
    let refused = args.admin && !elevated;
    if refused {
        let address = args.address.as_deref().unwrap_or_default();
        if platform::relaunch_elevated(&relaunch_args(&args, address)) {
            return;
        }
    }
    if nwg::init().is_err() {
        return crate::run_console(args);
    }
    let _ = nwg::Font::set_global_family("Segoe UI");
    let ui = match build(&args, elevated) {
        Ok(ui) => ui,
        Err(_) => return crate::run_console(args),
    };

    if refused {
        ui.log.append("Administrator rights were not given; continuing without them\r\n");
    }

    // Events travel from the network thread to the window through a queue;
    // the notice wakes the window's message loop.
    let queue: Arc<Mutex<VecDeque<UiEvent>>> = Arc::default();
    let sink: UiSink = {
        let queue = queue.clone();
        let sender = ui.notice.sender();
        Arc::new(move |event| {
            queue.lock().unwrap().push_back(event);
            sender.notice();
        })
    };
    let (manual_tx, manual_rx) = watch::channel(args.address.clone());
    let port = args.port;
    let serial = args.serial.clone();
    std::thread::spawn(move || {
        let runtime = tokio::runtime::Runtime::new().expect("tokio runtime");
        match serial {
            Some(target) => {
                runtime.block_on(rdbg_agent::serial::run(target, sink));
                // The device was unplugged; the job object ends everything
                // the agent started.
                std::process::exit(0);
            }
            None => runtime.block_on(rdbg_agent::run(port, manual_rx, sink)),
        }
    });

    let hub_name = RefCell::new(String::new());
    let window = ui.window.handle;
    let handler = nwg::full_bind_event_handler(&window, move |event, _data, handle| {
        use nwg::Event;
        let connect = || {
            let text = ui.addr.text().trim().to_string();
            let _ = manual_tx.send(if text.is_empty() { None } else { Some(text) });
        };
        match event {
            Event::OnWindowClose if handle == ui.window => nwg::stop_thread_dispatch(),
            Event::OnButtonClick if handle == ui.quit => nwg::stop_thread_dispatch(),
            Event::OnButtonClick if handle == ui.connect => connect(),
            Event::OnKeyEnter if handle == ui.addr => connect(),
            Event::OnButtonClick if handle == ui.admin => {
                if platform::relaunch_elevated(&relaunch_args(&args, &ui.addr.text())) {
                    nwg::stop_thread_dispatch();
                }
            }
            Event::OnNotice if handle == ui.notice => {
                let events: Vec<UiEvent> = queue.lock().unwrap().drain(..).collect();
                for event in events {
                    let line = match event {
                        UiEvent::Searching => {
                            ui.status.set_text(if args.serial.is_some() {
                                "Waiting for the USB device ..."
                            } else {
                                "Searching for the laptop ..."
                            });
                            ui.detail.set_text(&detail_text(elevated, None));
                            continue;
                        }
                        UiEvent::Connecting(to) => format!("Connecting to {to}"),
                        UiEvent::Connected {
                            hub,
                            addr,
                            fingerprint,
                        } => {
                            ui.status.set_text(&format!("Connected to {hub}"));
                            hub_name.replace(hub.clone());
                            ui.detail.set_text(&detail_text(elevated, Some(&fingerprint)));
                            format!("Connected to {hub} ({addr})")
                        }
                        UiEvent::Watched(watched) => {
                            let hub = hub_name.borrow();
                            if watched {
                                ui.status.set_text(&format!("{hub} is watching this screen"));
                                "the screen is being watched".to_string()
                            } else {
                                // Also comes after the end of the connection.
                                if !hub.is_empty() {
                                    ui.status.set_text(&format!("Connected to {hub}"));
                                }
                                "the screen is no longer watched".to_string()
                            }
                        }
                        UiEvent::Disconnected(why) => {
                            hub_name.borrow_mut().clear();
                            ui.status.set_text("Not connected");
                            format!("Disconnected: {why}")
                        }
                        UiEvent::Log(line) => line,
                    };
                    // Keep the log from growing without bound.
                    if ui.log.len() > 200_000 {
                        ui.log.clear();
                    }
                    ui.log.append(&format!("{line}\r\n"));
                    ui.log.scroll_lastline();
                }
            }
            _ => {}
        }
    });
    nwg::dispatch_thread_events();
    nwg::unbind_event_handler(&handler);
    // Ends the network thread; the job object ends everything it started.
    std::process::exit(0);
}

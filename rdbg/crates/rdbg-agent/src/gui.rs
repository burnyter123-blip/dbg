//! The status window shown on Windows.

use crate::Args;
use native_windows_gui as nwg;
use rdbg_agent::{UiEvent, UiSink, platform};
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};
use tokio::sync::watch;

#[derive(Default)]
struct Ui {
    window: nwg::Window,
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
    nwg::Window::builder()
        .title("rdbg - Remote Debug")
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
    nwg::Button::builder()
        .text("Connect")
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
    format!(
        "This PC: {}    Administrator: {}    Session code: {}",
        rdbg_proto::hostname(),
        if elevated { "yes" } else { "no" },
        fingerprint.unwrap_or("-")
    )
}

pub fn run(args: Args) {
    if nwg::init().is_err() {
        return crate::run_console(args);
    }
    let _ = nwg::Font::set_global_family("Segoe UI");
    let elevated = platform::is_elevated();
    let ui = match build(&args, elevated) {
        Ok(ui) => ui,
        Err(_) => return crate::run_console(args),
    };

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
    std::thread::spawn(move || {
        let runtime = tokio::runtime::Runtime::new().expect("tokio runtime");
        runtime.block_on(rdbg_agent::run(port, manual_rx, sink));
    });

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
                let mut relaunch_args = format!("--port {port}");
                let addr = ui.addr.text();
                if !addr.trim().is_empty() {
                    relaunch_args = format!("\"{}\" {relaunch_args}", addr.trim());
                }
                if platform::relaunch_elevated(&relaunch_args) {
                    nwg::stop_thread_dispatch();
                }
            }
            Event::OnNotice if handle == ui.notice => {
                let events: Vec<UiEvent> = queue.lock().unwrap().drain(..).collect();
                for event in events {
                    let line = match event {
                        UiEvent::Searching => {
                            ui.status.set_text("Searching for the laptop ...");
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
                            ui.detail.set_text(&detail_text(elevated, Some(&fingerprint)));
                            format!("Connected to {hub} ({addr})")
                        }
                        UiEvent::Disconnected(why) => format!("Disconnected: {why}"),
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

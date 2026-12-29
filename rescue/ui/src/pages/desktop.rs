use super::Action as AnyAction;
use super::sheet::Sheet;
use crate::jobs::Job;
use crate::platform::console::Console;
use std::path::Path;

const SCREEN: i32 = 7;
const INTERFACE_SCREEN: i32 = 1;

#[derive(Clone, Copy)]
pub enum Action {
    Show,
    AskToClose,
    Close,
}

#[derive(Default)]
pub struct Desktop {
    pub starting: Job,
    pub closing: Job,
}

fn is_open() -> bool {
    Path::new("/run/desktop").exists()
}

impl Desktop {
    pub fn show(&mut self, console: &Console) {
        if self.starting.running {
            return;
        }
        if is_open() {
            console.activate(SCREEN);
        } else {
            self.starting = Job::start(&["rescue-desktop", "start"]);
        }
    }

    pub fn close(&mut self) {
        self.closing = Job::start(&["systemctl", "stop", "desktop"]);
    }

    pub fn job_ended(&mut self, is_here: bool, console: &Console) {
        if !self.starting.running && self.starting.output.has("ready") {
            self.starting = Job::default();
            console.activate(if is_here { SCREEN } else { INTERFACE_SCREEN });
        }
    }

    pub fn progress(&self) -> &'static str {
        match (self.starting.running, is_open()) {
            (true, _) => "Loads",
            (_, true) => "Open",
            _ => "",
        }
    }

    pub fn describe(&self, sheet: &mut Sheet) {
        sheet.back = true;
        sheet.title = "Desktop".to_string();
        if self.starting.running {
            let loading = sheet.modules.loading.as_ref();
            let below = match loading {
                Some(tools) if tools.is_waiting => format!("Keep the dongle plugged in. Next: {}.", tools.words),
                Some(tools) if tools.seconds <= 1 => format!("Loading {}, almost done", tools.words),
                Some(tools) => format!("Loading {}, about {} seconds left", tools.words, tools.seconds),
                None => "Starting".to_string(),
            };
            sheet.heading("The desktop opens", below);
            if let Some(tools) = loading {
                sheet.bar(f64::from(tools.percent) / 100.0);
                sheet.space(16.0);
            }
            sheet.small("It comes from the SD card of the dongle, and only the first time takes this long.");
        } else if is_open() {
            sheet.heading("The desktop is open", "Its programs go on while you are here.");
            sheet.buttons(true, ("Show the desktop", Action::Show), ("Close it", Action::AskToClose));
            sheet.space(6.0);
        } else {
            let error = self.starting.output.text("error");
            let below = error.unwrap_or("With KDE Partition Manager, a file manager, a terminal and Firefox.");
            sheet.heading(if error.is_some() { "The desktop did not open" } else { "Desktop" }, below);
            sheet.button(if error.is_some() { "Try again" } else { "Open" }, true, Action::Show);
            sheet.space(6.0);
        }
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Desktop(action)
    }
}

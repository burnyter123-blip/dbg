mod activity;
mod check;
mod clone;
mod desktop;
mod displays;
mod erase;
mod files;
mod password;
mod places;
mod recover;
mod repair;
mod score;
pub mod shared;
mod sheet;
mod start;
mod stress;

pub use displays::stripes;
pub use score::arc;

use crate::agent_log::AgentLog;
use crate::jobs::Job;
use crate::modules::{Module, Tools};
use crate::platform::console::Console;
use crate::{InterfaceWindow, Shell, SideEntry, Zone};
use shared::{ModulePage, Shared, update};
use sheet::Sheet;
use slint::ComponentHandle;
use std::os::fd::RawFd;
use std::rc::Rc;

#[derive(Clone, Copy, PartialEq)]
pub enum Page {
    Start,
    Desktop,
    Activity,
    Module(usize),
}

#[derive(Clone, Copy)]
pub enum Action {
    Open(Page),
    GoBack,
    RunCheck,
    Stop,
    ToggleMore(u32),
    ShowCommandLine,
    AskToLeave { restart: bool },
    Leave { restart: bool },
    CloseDialog,
    OpenShare,
    LookAtLostFiles,
    Files(files::Action),
    Clone(clone::Action),
    Recover(recover::Action),
    Repair(repair::Action),
    Password(password::Action),
    Stress(stress::Action),
    Erase(erase::Action),
    Desktop(desktop::Action),
}

struct ModulePages {
    files: files::Files,
    clone: clone::Clone,
    recover: recover::Recover,
    repair: repair::Repair,
    password: password::Password,
    stress: stress::Stress,
    erase: erase::Erase,
}

impl ModulePages {
    fn all(&mut self) -> [(&'static str, &mut dyn ModulePage); 7] {
        [
            ("files", &mut self.files),
            ("clone", &mut self.clone),
            ("recover", &mut self.recover),
            ("repair", &mut self.repair),
            ("password", &mut self.password),
            ("stress", &mut self.stress),
            ("erase", &mut self.erase),
        ]
    }

    fn of(&mut self, module: &Module) -> Option<&mut dyn ModulePage> {
        let mut pages = self.all().into_iter();
        pages.find(|(kind, _)| *kind == module.kind).map(|(_, page)| page)
    }
}

const STOPPABLE: &str = "Wait for its end, or stop it there.";
const NOT_STOPPABLE: &str = "Wait for its end.";
const BUSY_WITH: [(&str, &str, &str); 7] = [
    ("password", "A password is being reset", STOPPABLE),
    ("repair", "Linux is being repaired", NOT_STOPPABLE),
    ("files", "Files are being copied", STOPPABLE),
    ("clone", "A disk is being cloned", STOPPABLE),
    ("recover", "Lost files are being recovered", STOPPABLE),
    ("erase", "A disk is being erased", NOT_STOPPABLE),
    ("stress", "The stress test is running", STOPPABLE),
];

pub struct Pages {
    pub shared: Shared,
    pub log: AgentLog,
    console: Rc<Console>,
    leaving: Option<Job>,
    before_checks: usize,
    log_end: f32,
    arrival: score::Arrival,
    opened: u32,
    pages: ModulePages,
    desktop: desktop::Desktop,
}

fn left_to_load(tools: &Tools) -> String {
    if tools.is_waiting {
        return "Keep the dongle plugged in".to_string();
    }
    match tools.seconds {
        0..=1 => format!("{:.0}%, almost done", tools.percent),
        seconds => format!("{:.0}%, about {seconds} seconds left", tools.percent),
    }
}

impl Pages {
    pub fn new(shared: Shared, log: AgentLog, console: Rc<Console>) -> Pages {
        Pages {
            shared,
            log,
            console,
            leaving: None,
            before_checks: 0,
            log_end: 0.0,
            arrival: score::Arrival::default(),
            opened: 0,
            pages: ModulePages {
                files: files::Files::default(),
                clone: clone::Clone::new(),
                recover: recover::Recover::new(),
                repair: repair::Repair::default(),
                password: password::Password::new(),
                stress: stress::Stress::default(),
                erase: erase::Erase::new(),
            },
            desktop: desktop::Desktop::default(),
        }
    }

    pub fn describe(&mut self, window: &InterfaceWindow) {
        let shell = window.global::<Shell>();
        self.shared.choices.begin();
        shell.set_leaving(self.leaving.is_some());
        if self.leaving.is_some() {
            return;
        }
        self.describe_side(&shell);
        self.describe_page(window);
        shell.set_action(self.log.last_action().unwrap_or("").into());
        shell.set_link(self.log.link);
        let tools = self.shared.modules.loading.as_ref();
        shell.set_loading(tools.map_or("", |tools| &tools.words).into());
        shell.set_loaded(tools.map_or(0.0, |tools| tools.percent / 100.0));
        shell.set_loading_left(tools.map_or(String::new(), left_to_load).into());
        self.shared.describe_dialog(&shell);
        let choices = &self.shared.choices;
        shell.set_scroll(choices.view.scroll);
        choices.places.borrow_mut().scroll_shown = choices.view.scroll;
        window.global::<crate::Choices>().set_zone(choices.zone);
        window.global::<crate::Choices>().set_chosen(choices.chosen() as i32);
    }

    fn describe_page(&mut self, window: &InterfaceWindow) {
        let now = self.shared.now;
        window.set_shows_activity(now == Page::Activity);
        if now == Page::Activity {
            activity::describe(self, window);
        }
        self.arrival.moving = false;
        let Shared {
            modules,
            shares,
            choices,
            ..
        } = &mut self.shared;
        let mut sheet = Sheet::new(window, modules, shares, choices);
        match now {
            Page::Start => start::describe(&mut sheet, &mut self.arrival, &mut self.before_checks),
            Page::Desktop => self.desktop.describe(&mut sheet),
            Page::Activity => sheet.title = "Activity".to_string(),
            Page::Module(number) => {
                let module = &modules.list[number];
                let mut others = modules.list.iter().filter(|other| !std::ptr::eq(*other, module));
                let running = others.find(|other| !other.is_check() && other.now.running);
                match (self.pages.of(module), running) {
                    (None, _) => check::describe(&mut sheet, module, self.opened, &mut self.arrival),
                    (Some(_), Some(other)) => {
                        sheet.heading("Not now", format!("{} is running. Wait for its end.", other.words));
                    }
                    (Some(page), None) => {
                        sheet.title = module.words.clone();
                        if let Some(run) = page.shown_run(module) {
                            page.describe_run(&mut sheet, run);
                        } else {
                            sheet.back = true;
                            page.describe(&mut sheet, module);
                        }
                    }
                }
            }
        }
        sheet.show();
    }

    fn describe_side(&mut self, shell: &Shell) {
        let Shared {
            modules, choices, now, ..
        } = &mut self.shared;
        let is_listed = |module: &Module| module.kind != "check" && module.kind != "score";
        let here_is_start = match *now {
            Page::Start => true,
            Page::Desktop | Page::Activity => false,
            Page::Module(number) => !is_listed(&modules.list[number]),
        };
        let mut places = vec![place("house", "Start", "", here_is_start)];
        choices.add(Zone::Side, Action::Open(Page::Start));
        for (number, module) in modules.list.iter().enumerate().filter(|(_, module)| is_listed(module)) {
            let page = Page::Module(number);
            places.push(place(&module.icon, &module.words, &progress_of(module), *now == page));
            choices.add(Zone::Side, Action::Open(page));
        }
        places.push(place("app-window", "Desktop", self.desktop.progress(), *now == Page::Desktop));
        choices.add(Zone::Side, Action::Open(Page::Desktop));
        places.push(place("history", "Activity", "", *now == Page::Activity));
        update(shell.get_places(), places, |places| shell.set_places(places));
        choices.add(Zone::Side, Action::Open(Page::Activity));
        choices.add(Zone::Side, Action::ShowCommandLine);
        choices.add(Zone::Side, Action::AskToLeave { restart: true });
        choices.add(Zone::Side, Action::AskToLeave { restart: false });
    }

    pub fn act(&mut self, action: Action) {
        let shared = &mut self.shared;
        match action {
            Action::Open(page) => self.open(page),
            Action::GoBack => self.go_back(),
            Action::RunCheck => shared.start(&[]),
            Action::Stop => shared.stop(),
            Action::ToggleMore(number) => self.opened ^= 1 << number,
            Action::ShowCommandLine => self.console.activate(3),
            Action::AskToLeave { restart } => self.ask_to_leave(restart),
            Action::Leave { restart } => self.leave(restart),
            Action::CloseDialog => shared.close_dialog(),
            Action::OpenShare => shared.shares.open(),
            Action::LookAtLostFiles => {
                if let (Some(volume), Some(files)) = (self.pages.recover.lost_volume(), shared.modules.of_kind("files")) {
                    self.open(Page::Module(files));
                    self.pages.files.show_volume(&mut self.shared, volume);
                }
            }
            Action::Files(action) => self.pages.files.act(shared, action),
            Action::Clone(action) => self.pages.clone.act(shared, action),
            Action::Recover(action) => self.pages.recover.act(shared, action),
            Action::Repair(action) => self.pages.repair.act(shared, action),
            Action::Password(action) => self.pages.password.act(shared, action),
            Action::Stress(action) => self.pages.stress.act(shared, action),
            Action::Erase(action) => self.pages.erase.act(shared, action),
            Action::Desktop(desktop::Action::Show) => self.desktop.show(&self.console),
            Action::Desktop(desktop::Action::AskToClose) => {
                let details = "This ends all its programs. What is not saved is lost.";
                shared.ask("Close the desktop?", details, Some(("Close", desktop::Action::Close.into())));
            }
            Action::Desktop(desktop::Action::Close) => {
                shared.close_dialog();
                self.desktop.close();
            }
        }
    }

    pub fn open(&mut self, next: Page) {
        let shared = &mut self.shared;
        let list = &shared.modules.list;
        let line = match (next, shared.now) {
            (Page::Start, Page::Module(number)) if list[number].kind == "check" => {
                let lines_before = list[..number].iter().filter(|module| module.kind == "check").count();
                self.before_checks + lines_before
            }
            (Page::Start, _) => self.before_checks,
            _ => 0,
        };
        shared.now = next;
        self.opened = 0;
        self.arrival.moving = false;
        self.log_end = 0.0;
        shared.choices.to_top();
        shared.choices.focus[Zone::Page as usize] = line;
        shared.choices.focus[Zone::Header as usize] = 0;
        if next == Page::Desktop {
            self.desktop.show(&self.console);
        }
        if let Page::Module(number) = next {
            let module = &shared.modules.list[number];
            match self.pages.of(module) {
                Some(page) => {
                    let shows_run = module.unseen_run().is_some();
                    page.open(shared, shows_run);
                }
                None => self.open_check(number),
            }
        }
    }

    fn open_check(&mut self, number: usize) {
        let Shared { modules, choices, .. } = &mut self.shared;
        let module = &modules.list[number];
        if module.starts_by("open") && module.run == 0 {
            modules.start(number, &[]);
        } else if module.starts_by("ask") && module.last.output.is_empty() && !module.now.running {
            choices.zone = Zone::Header;
            choices.focus[Zone::Header as usize] = 1;
        }
    }

    pub fn go_back(&mut self) {
        let shared = &mut self.shared;
        if shared.asks() {
            shared.close_dialog();
            return;
        }
        if let Page::Module(number) = shared.now {
            let module = &shared.modules.list[number];
            if let Some(page) = self.pages.of(module)
                && page.shown_run(module).is_none()
                && page.go_back(shared)
            {
                return;
            }
        }
        if shared.now != Page::Start {
            self.open(Page::Start);
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        let mut jobs = self.shared.shares.jobs();
        jobs.extend([&mut self.desktop.starting, &mut self.desktop.closing]);
        jobs.extend(self.pages.all().into_iter().flat_map(|(_, page)| page.jobs()));
        jobs
    }

    pub fn descriptors(&mut self) -> Vec<RawFd> {
        let mut descriptors: Vec<RawFd> = self.shared.modules.descriptors().collect();
        descriptors.extend(self.jobs().into_iter().filter_map(|job| job.descriptor()));
        descriptors
    }

    pub fn read_jobs(&mut self) -> bool {
        let mut changed = self.shared.modules.read();
        for job in self.jobs() {
            changed |= job.read();
        }
        if changed {
            self.tell_start_error();
            self.shared.close_late_stop_question();
            self.desktop.job_ended(self.shared.now == Page::Desktop, &self.console);
            for (kind, page) in self.pages.all() {
                let appears = self.shared.run_appears(kind);
                page.jobs_ended(&mut self.shared, appears);
            }
        }
        changed
    }

    fn tell_start_error(&mut self) {
        if let Some(error) = self.shared.modules.start_error() {
            self.shared.close_dialog();
            self.shared.ask("It was not started", &error, None);
        }
    }

    fn tell_busy(&mut self) -> bool {
        let list = &self.shared.modules.list;
        let runs = |kind| list.iter().any(|module| module.kind == kind && module.now.running);
        let busy = BUSY_WITH.into_iter().find(|(kind, ..)| runs(*kind));
        if let Some((_, question, details)) = busy {
            self.shared.ask(question, details, None);
        }
        busy.is_some()
    }

    fn ask_to_leave(&mut self, restart: bool) {
        if self.tell_busy() {
            return;
        }
        let question = if restart {
            "Restart this PC?"
        } else {
            "Switch off this PC?"
        };
        let details = "This ends the rescue system.";
        let yes = if restart { "Restart" } else { "Switch off" };
        self.shared
            .ask(question, details, Some((yes, Action::Leave { restart })));
    }

    fn leave(&mut self, restart: bool) {
        self.shared.close_dialog();
        if !self.tell_busy() {
            self.leaving = Some(Job::start(&[if restart { "reboot" } else { "poweroff" }]));
        }
    }

    fn restart_check(&mut self, name: &str) {
        if let Some(number) = self.shared.modules.named(name) {
            self.shared.modules.restart(number);
        }
    }

    pub fn disks_changed(&mut self) {
        self.restart_check("health");
        self.restart_check("disks");
        for (kind, page) in self.pages.all() {
            let module = self.shared.modules.of_kind(kind).map(|number| &self.shared.modules.list[number]);
            if module.is_some_and(|module| module.unseen_run().is_none()) {
                page.disks_changed(&mut self.shared);
            }
        }
    }

    pub fn network_changed(&mut self) {
        self.restart_check("network");
    }

    pub fn shows_time(&self) -> bool {
        matches!(self.shared.now, Page::Module(number)
            if self.shared.modules.list[number].is_check() && self.shared.modules.list[number].now.running)
    }

    pub fn moves(&self) -> bool {
        self.arrival.moving
    }
}

fn place(icon: &str, words: &str, more: &str, here: bool) -> SideEntry {
    SideEntry {
        icon: icon.into(),
        words: words.into(),
        more: more.into(),
        here,
    }
}

fn progress_of(module: &Module) -> String {
    if !module.now.running {
        return String::new();
    }
    let (output, kind) = (&module.now.output, module.kind.as_str());
    let number = |kind| output.text(kind).and_then(|text| text.parse::<f64>().ok());
    let all = number("total");
    let told = number("progress").filter(|_| kind == "recover" || (kind == "erase" && all.is_none()));
    let tested = number("now").zip(number("mode")).map(|(now, length)| (100.0 * now / length.max(1.0)).min(100.0));
    let copied = match (all, number("done")) {
        (Some(all), Some(done)) if all > 0.0 => Some(100.0 * done / all),
        (None, _) if kind != "files" && kind != "clone" => None,
        _ => Some(0.0),
    };
    match told.or(tested).or(copied) {
        Some(percent) if kind == "clone" => format!("{:.0}%", percent.min(100.0)),
        Some(percent) => format!("{percent:.0}%"),
        None => "Runs".to_string(),
    }
}

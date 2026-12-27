mod activity;
mod check;
mod clone;
mod displays;
mod files;
mod password;
mod stress;
mod erase;
pub mod places;
mod recover;
mod repair;
mod score;
pub mod shared;
mod start;

pub use displays::stripes;
pub use score::arc;

use crate::agent_log::AgentLog;
use crate::jobs::Job;
use crate::modules::{Module, Tools};
use crate::platform::console::Console;
use crate::platform::keys::Key;
use crate::{InterfaceWindow, PageKind, Shell, SideEntry, Zone};
use shared::{ModulePage, Shared, update};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::os::fd::RawFd;
use std::rc::Rc;

#[derive(Clone, Copy, PartialEq)]
pub enum Page {
    Start,
    Check(usize),
    Activity,
    Files,
    Clone,
    Recover,
    Repair,
    Password,
    Stress,
    Erase,
}

#[derive(Clone, Copy)]
pub enum Action {
    Open(Page),
    OpenCheck(usize),
    RunCheck(usize),
    StopCheck(usize),
    ToggleMore(u32),
    ShowCommandLine,
    AskToLeave { restart: bool },
    Leave { restart: bool },
    CloseDialog,
    OpenShare,
    Files(files::Action),
    Clone(clone::Action),
    Recover(recover::Action),
    Repair(repair::Action),
    Password(password::Action),
    Stress(stress::Action),
    Erase(erase::Action),
}

struct Lists {
    places: Rc<VecModel<SideEntry>>,
    start: start::Lists,
    check: check::Lists,
    score: score::Lists,
    activity: Rc<VecModel<SharedString>>,
}

pub struct Pages {
    pub shared: Shared,
    pub log: AgentLog,
    console: Rc<Console>,
    leaving: Option<Job>,
    before_checks: usize,
    log_end: f32,
    arrival: score::Arrival,
    opened: u32,
    lists: Lists,
    files: files::Files,
    clone: clone::Clone,
    recover: recover::Recover,
    repair: repair::Repair,
    password: password::Password,
    stress: stress::Stress,
    erase: erase::Erase,
}

fn page_of(module: &Module) -> Option<Page> {
    match module.kind.as_str() {
        "files" => Some(Page::Files),
        "clone" => Some(Page::Clone),
        "recover" => Some(Page::Recover),
        "repair" => Some(Page::Repair),
        "password" => Some(Page::Password),
        "stress" => Some(Page::Stress),
        "erase" => Some(Page::Erase),
        _ => None,
    }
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
    pub fn new(shared: Shared, log: AgentLog, console: Rc<Console>, window: &InterfaceWindow) -> Pages {
        let lists = Lists {
            places: Rc::default(),
            start: start::Lists::new(window),
            check: check::Lists::new(window),
            score: score::Lists::new(window),
            activity: activity::list(window),
        };
        window.global::<Shell>().set_places(ModelRc::from(lists.places.clone()));
        Pages {
            shared,
            log,
            console,
            leaving: None,
            before_checks: 0,
            log_end: 0.0,
            arrival: score::Arrival::default(),
            opened: 0,
            lists,
            files: ModulePage::new(window),
            clone: ModulePage::new(window),
            recover: ModulePage::new(window),
            repair: ModulePage::new(window),
            password: ModulePage::new(window),
            stress: ModulePage::new(window),
            erase: ModulePage::new(window),
        }
    }

    pub fn describe(&mut self, window: &InterfaceWindow) {
        let shell = window.global::<Shell>();
        self.shared.choices.begin();
        shell.set_leaving(self.leaving.is_some());
        if self.leaving.is_some() {
            return;
        }
        self.describe_side();
        match (self.shared.now, self.running_instead()) {
            (Page::Start, _) => {
                self.shared.describe_header(window, "", None, None);
                start::describe(self, window);
                window.set_page(PageKind::Start);
            }
            (Page::Check(number), _) => {
                check::describe(self, window, number);
                window.set_page(PageKind::Check);
            }
            (Page::Activity, _) => {
                self.shared.describe_header(window, "Activity", None, None);
                activity::describe(self);
                window.set_page(PageKind::Activity);
            }
            (_, Some(other)) => {
                shell.set_running_instead(other.into());
                self.shared.describe_header(window, "", None, None);
                window.set_page(PageKind::NotNow);
            }
            (Page::Files, None) => {
                self.files.describe(&mut self.shared, window);
                window.set_page(PageKind::Files);
            }
            (Page::Clone, None) => {
                self.clone.describe(&mut self.shared, window);
                window.set_page(PageKind::Clone);
            }
            (Page::Recover, None) => {
                self.recover.describe(&mut self.shared, window);
                window.set_page(PageKind::Recover);
            }
            (Page::Repair, None) => {
                self.repair.describe(&mut self.shared, window);
                window.set_page(PageKind::Repair);
            }
            (Page::Password, None) => {
                self.password.describe(&mut self.shared, window);
                window.set_page(PageKind::Password);
            }
            (Page::Stress, None) => {
                self.stress.describe(&mut self.shared, window);
                window.set_page(PageKind::Stress);
            }
            (Page::Erase, None) => {
                self.erase.describe(&mut self.shared, window);
                window.set_page(PageKind::Erase);
            }
        }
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

    fn running_instead(&self) -> Option<String> {
        let writes_too = |module: &&Module| page_of(module).is_some_and(|page| page != self.shared.now);
        let other = self
            .shared
            .modules
            .list
            .iter()
            .filter(writes_too)
            .find(|module| module.now.running)?;
        Some(other.words.clone())
    }

    fn describe_side(&mut self) {
        let Shared {
            modules, choices, now, ..
        } = &mut self.shared;
        let here_is_start = match *now {
            Page::Start => true,
            Page::Check(number) => modules.list[number].kind != "page",
            _ => false,
        };
        let mut places = vec![place("house", "Start", "", here_is_start)];
        choices.add(Zone::Side, Some(Action::Open(Page::Start)));
        for (number, module) in modules.list.iter().enumerate() {
            if module.kind == "check" || module.kind == "score" {
                continue;
            }
            let (here, action) = match page_of(module) {
                Some(page) => (*now == page, Action::Open(page)),
                None => (*now == Page::Check(number), Action::OpenCheck(number)),
            };
            places.push(place(&module.icon, &module.words, &progress_of(module), here));
            choices.add(Zone::Side, Some(action));
        }
        places.push(place("history", "Activity", "", *now == Page::Activity));
        choices.add(Zone::Side, Some(Action::Open(Page::Activity)));
        update(&self.lists.places, places);
        choices.add(Zone::Side, Some(Action::ShowCommandLine));
        choices.add(Zone::Side, Some(Action::AskToLeave { restart: true }));
        choices.add(Zone::Side, Some(Action::AskToLeave { restart: false }));
    }

    pub fn act(&mut self, action: Action) {
        let shared = &mut self.shared;
        match action {
            Action::Open(page) => self.open(page),
            Action::OpenCheck(number) => self.open_check(number),
            Action::RunCheck(number) => shared.modules.start(number, &[]),
            Action::StopCheck(number) => shared.modules.stop(number),
            Action::ToggleMore(number) => self.opened ^= 1 << number,
            Action::ShowCommandLine => self.console.activate(3),
            Action::AskToLeave { restart } => self.ask_to_leave(restart),
            Action::Leave { restart } => self.leave(restart),
            Action::CloseDialog => shared.close_dialog(),
            Action::OpenShare => shared.shares.open(),
            Action::Files(action) => self.files.act(shared, action),
            Action::Clone(action) => self.clone.act(shared, action),
            Action::Recover(action) => {
                self.recover.act(shared, action);
                if let Some(volume) = self.recover.wanted_volume.take() {
                    self.open(Page::Files);
                    self.files.show_volume(&mut self.shared, volume);
                }
            }
            Action::Repair(action) => self.repair.act(shared, action),
            Action::Password(action) => self.password.act(shared, action),
            Action::Stress(action) => self.stress.act(shared, action),
            Action::Erase(action) => self.erase.act(shared, action),
        }
    }

    pub fn open(&mut self, next: Page) {
        let shared = &mut self.shared;
        let line = match (next, shared.now) {
            (Page::Start, Page::Check(number)) if shared.modules.list[number].kind == "check" => {
                let lines_before = shared.modules.list[..number]
                    .iter()
                    .filter(|module| module.kind == "check")
                    .count();
                self.before_checks + lines_before
            }
            (Page::Start, _) => self.before_checks,
            _ => 0,
        };
        shared.now = next;
        self.opened = 0;
        self.arrival.moving = false;
        self.log_end = 0.0;
        shared.choices.view.scroll = 0.0;
        shared.choices.zone = Zone::Page;
        shared.choices.focus[Zone::Page as usize] = line;
        shared.choices.focus[Zone::Header as usize] = 0;
        match next {
            Page::Files => self.files.open(shared),
            Page::Clone => self.clone.open(shared),
            Page::Recover => self.recover.open(shared),
            Page::Repair => self.repair.open(shared),
            Page::Password => self.password.open(shared),
            Page::Stress => self.stress.open(shared),
            Page::Erase => self.erase.open(shared),
            Page::Start | Page::Check(_) | Page::Activity => {}
        }
    }

    fn open_check(&mut self, number: usize) {
        self.open(Page::Check(number));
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
        let went_back_on_the_page = match shared.now {
            Page::Files => self.files.go_back(shared),
            Page::Clone => self.clone.go_back(shared),
            Page::Recover => self.recover.go_back(shared),
            Page::Repair => self.repair.go_back(shared),
            Page::Password => self.password.go_back(shared),
            Page::Stress => self.stress.go_back(shared),
            Page::Erase => self.erase.go_back(shared),
            Page::Start | Page::Check(_) | Page::Activity => false,
        };
        if !went_back_on_the_page && self.shared.now != Page::Start {
            self.open(Page::Start);
        }
    }

    pub fn take_key(&mut self, key: Key) -> bool {
        let shared = &mut self.shared;
        if shared.asks() {
            return false;
        }
        match shared.now {
            Page::Files => self.files.take_key(shared, key),
            Page::Clone => self.clone.take_key(shared, key),
            Page::Recover => self.recover.take_key(shared, key),
            Page::Repair => self.repair.take_key(shared, key),
            Page::Password => self.password.take_key(shared, key),
            Page::Stress => self.stress.take_key(shared, key),
            Page::Erase => self.erase.take_key(shared, key),
            Page::Start | Page::Check(_) | Page::Activity => false,
        }
    }

    pub fn jobs(&mut self) -> Vec<&mut Job> {
        let mut jobs = self.shared.shares.jobs();
        jobs.extend(self.files.jobs());
        jobs.extend(self.clone.jobs());
        jobs.extend(self.recover.jobs());
        jobs.extend(self.repair.jobs());
        jobs.extend(self.password.jobs());
        jobs.extend(self.stress.jobs());
        jobs.extend(self.erase.jobs());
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
            self.files.jobs_ended(&mut self.shared);
            self.clone.jobs_ended(&mut self.shared);
            self.recover.jobs_ended(&mut self.shared);
            self.repair.jobs_ended(&mut self.shared);
            self.password.jobs_ended(&mut self.shared);
            self.stress.jobs_ended(&mut self.shared);
            self.erase.jobs_ended(&mut self.shared);
        }
        changed
    }

    fn tell_start_error(&mut self) {
        if let Some(error) = self.shared.modules.start_error() {
            self.shared.close_dialog();
            self.shared.ask("It was not started", &error, None);
        }
    }

    fn busy_with(&self) -> Option<(&'static str, &'static str)> {
        let runs = |kind: &str| {
            self.shared
                .modules
                .list
                .iter()
                .any(|module| module.kind == kind && module.now.running)
        };
        let stoppable = "Wait for its end, or stop it there.";
        if runs("password") {
            Some(("A password is being reset", stoppable))
        } else if runs("repair") {
            Some(("Linux is being repaired", "Wait for its end."))
        } else if runs("files") {
            Some(("Files are being copied", stoppable))
        } else if runs("clone") {
            Some(("A disk is being cloned", stoppable))
        } else if runs("recover") {
            Some(("Lost files are being recovered", stoppable))
        } else if runs("erase") {
            Some(("A disk is being erased", "Wait for its end."))
        } else if runs("stress") {
            Some(("The stress test is running", stoppable))
        } else {
            None
        }
    }

    fn tell_busy(&mut self) -> bool {
        let busy = self.busy_with();
        if let Some((question, details)) = busy {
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
        let details = "The rescue system ends. The PC then starts from its own disk again.";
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

    pub fn disks_changed(&mut self) {
        for name in ["health", "disks"] {
            if let Some(number) = self.shared.modules.named(name) {
                self.shared.modules.restart(number);
            }
        }
        self.files.disks_changed(&mut self.shared);
        self.clone.disks_changed(&mut self.shared);
        self.recover.disks_changed(&mut self.shared);
        self.erase.disks_changed(&mut self.shared);
    }

    pub fn network_changed(&mut self) {
        if let Some(number) = self.shared.modules.named("network") {
            self.shared.modules.restart(number);
        }
    }

    pub fn shows_time(&self) -> bool {
        matches!(self.shared.now, Page::Check(number) if self.shared.modules.list[number].now.running)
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
    if let Some(progress) = module.now.output.find("progress").filter(|_| match module.kind.as_str() {
        "recover" => true,
        "erase" => module.now.output.find("total").is_none(),
        _ => false,
    }) {
        let percent = progress.field(1).parse::<f64>();
        return percent.map_or("Runs".to_string(), |percent| format!("{percent:.0}%"));
    }
    if let Some((now, mode)) = module.now.output.find("now").zip(module.now.output.find("mode")) {
        let seconds = |record: &crate::jobs::Record| record.field(1).parse::<f64>().unwrap_or(0.0);
        return format!("{:.0}%", (100.0 * seconds(now) / seconds(mode).max(1.0)).min(100.0));
    }
    if module.kind != "files" && module.kind != "clone" && module.now.output.find("total").is_none() {
        return "Runs".to_string();
    }
    let bytes = |kind| {
        module
            .now
            .output
            .find(kind)
            .and_then(|record| record.field(1).parse::<f64>().ok())
    };
    match (bytes("total"), bytes("done")) {
        (Some(total), Some(done)) if total > 0.0 => {
            let percent = 100.0 * done / total;
            format!(
                "{:.0}%",
                if module.kind == "clone" {
                    percent.min(100.0)
                } else {
                    percent
                }
            )
        }
        _ => "0%".to_string(),
    }
}

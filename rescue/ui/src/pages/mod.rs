mod activity;
mod check;
mod displays;
mod score;

pub use displays::stripes;
pub use score::arc;
mod start;

use crate::agent_log::AgentLog;
use crate::choices::Choices;
use crate::jobs::Job;
use crate::modules::{Module, Modules};
use crate::platform::console::Console;
use crate::{InterfaceWindow, PageKind, Shell, SideEntry, State, Zone};
use slint::{ComponentHandle, Model, ModelRc, SharedString, VecModel};
use std::rc::Rc;

#[derive(Clone, Copy, PartialEq)]
pub enum Page {
    Start,
    Check(usize),
    Activity,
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
}

struct Dialog {
    question: String,
    details: String,
    yes: Option<(&'static str, Action)>,
    zone_before: Zone,
}

struct Lists {
    places: Rc<VecModel<SideEntry>>,
    start: start::Lists,
    check: check::Lists,
    score: score::Lists,
    activity: Rc<VecModel<SharedString>>,
}

pub struct Pages {
    pub modules: Modules,
    pub log: AgentLog,
    pub choices: Choices,
    console: Rc<Console>,
    now: Page,
    dialog: Option<Dialog>,
    leaving: Option<Job>,
    before_checks: usize,
    log_end: f32,
    arrival: score::Arrival,
    opened: u32,
    lists: Lists,
}

impl Pages {
    pub fn new(modules: Modules, log: AgentLog, console: Rc<Console>, window: &InterfaceWindow) -> Pages {
        let lists = Lists {
            places: Rc::default(),
            start: start::Lists::new(window),
            check: check::Lists::new(window),
            score: score::Lists::new(window),
            activity: activity::list(window),
        };
        window.global::<Shell>().set_places(ModelRc::from(lists.places.clone()));
        Pages {
            modules,
            log,
            choices: Choices::new(),
            console,
            now: Page::Start,
            dialog: None,
            leaving: None,
            before_checks: 0,
            log_end: 0.0,
            arrival: score::Arrival::default(),
            opened: 0,
            lists,
        }
    }

    pub fn describe(&mut self, window: &InterfaceWindow) {
        let shell = window.global::<Shell>();
        self.choices.begin();
        shell.set_leaving(self.leaving.is_some());
        if self.leaving.is_some() {
            return;
        }
        self.describe_side();
        match self.now {
            Page::Start => {
                describe_header(&mut self.choices, &shell, "", None, None);
                start::describe(self, window);
                window.set_page(PageKind::Start);
            }
            Page::Check(number) => {
                check::describe(self, window, number);
                window.set_page(PageKind::Check);
            }
            Page::Activity => {
                describe_header(&mut self.choices, &shell, "Activity", None, None);
                activity::describe(self);
                window.set_page(PageKind::Activity);
            }
        }
        shell.set_action(self.log.last_action().unwrap_or("").into());
        shell.set_link(self.log.link);
        self.describe_dialog(&shell);
        shell.set_scroll(self.choices.view.scroll);
        window.global::<crate::Choices>().set_zone(self.choices.zone);
        window
            .global::<crate::Choices>()
            .set_chosen(self.choices.chosen() as i32);
    }

    fn describe_side(&mut self) {
        let here_is_start = match self.now {
            Page::Start => true,
            Page::Check(number) => self.modules.list[number].kind != "page",
            Page::Activity => false,
        };
        let mut places = vec![place("house", "Start", "", here_is_start)];
        self.choices.add(Zone::Side, Some(Action::Open(Page::Start)));
        for (number, module) in self.modules.list.iter().enumerate() {
            if module.kind == "check" || module.kind == "score" {
                continue;
            }
            let here = self.now == Page::Check(number);
            places.push(place(&module.icon, &module.words, &progress_of(module), here));
            self.choices
                .add(Zone::Side, module.is_check().then_some(Action::OpenCheck(number)));
        }
        places.push(place("history", "Activity", "", self.now == Page::Activity));
        self.choices.add(Zone::Side, Some(Action::Open(Page::Activity)));
        update(&self.lists.places, places);
        self.choices.add(Zone::Side, Some(Action::ShowCommandLine));
        self.choices.add(Zone::Side, Some(Action::AskToLeave { restart: true }));
        self.choices
            .add(Zone::Side, Some(Action::AskToLeave { restart: false }));
    }

    fn describe_dialog(&mut self, shell: &Shell) {
        shell.set_asks(self.dialog.is_some());
        let Some(dialog) = &self.dialog else {
            return;
        };
        shell.set_question(dialog.question.as_str().into());
        shell.set_details(dialog.details.as_str().into());
        shell.set_yes(dialog.yes.map_or("", |(words, _)| words).into());
        self.choices.add(Zone::Dialog, Some(Action::CloseDialog));
        if let Some((_, action)) = dialog.yes {
            self.choices.add(Zone::Dialog, Some(action));
        }
    }

    pub fn act(&mut self, action: Action) {
        match action {
            Action::Open(page) => self.open(page),
            Action::OpenCheck(number) => self.open_check(number),
            Action::RunCheck(number) => self.modules.start(number, &[]),
            Action::StopCheck(number) => self.modules.stop(number),
            Action::ToggleMore(number) => self.opened ^= 1 << number,
            Action::ShowCommandLine => self.console.activate(3),
            Action::AskToLeave { restart } => self.ask_to_leave(restart),
            Action::Leave { restart } => self.leave(restart),
            Action::CloseDialog => self.close_dialog(),
        }
    }

    pub fn open(&mut self, next: Page) {
        let line = match (next, self.now) {
            (Page::Start, Page::Check(number)) if self.modules.list[number].kind == "check" => {
                let lines_before = self.modules.list[..number]
                    .iter()
                    .filter(|module| module.kind == "check")
                    .count();
                self.before_checks + lines_before
            }
            (Page::Start, _) => self.before_checks,
            _ => 0,
        };
        self.now = next;
        self.opened = 0;
        self.arrival.moving = false;
        self.log_end = 0.0;
        self.choices.view.scroll = 0.0;
        self.choices.zone = Zone::Page;
        self.choices.focus[Zone::Page as usize] = line;
        self.choices.focus[Zone::Header as usize] = 0;
    }

    fn open_check(&mut self, number: usize) {
        self.open(Page::Check(number));
        let module = &self.modules.list[number];
        if module.starts_by("open") && module.run == 0 {
            self.modules.start(number, &[]);
        } else if module.starts_by("ask") && module.last.output.is_empty() && !module.now.running {
            self.choices.zone = Zone::Header;
            self.choices.focus[Zone::Header as usize] = 1;
        }
    }

    pub fn go_back(&mut self) {
        if self.dialog.is_some() {
            self.close_dialog();
        } else if self.now != Page::Start {
            self.open(Page::Start);
        }
    }

    fn ask(&mut self, question: &str, details: &str, yes: Option<(&'static str, Action)>) {
        let zone_before = self.choices.zone;
        self.dialog = Some(Dialog {
            question: question.to_string(),
            details: details.to_string(),
            yes,
            zone_before,
        });
        self.choices.zone = Zone::Dialog;
        self.choices.focus[Zone::Dialog as usize] = 0;
    }

    fn close_dialog(&mut self) {
        if let Some(dialog) = self.dialog.take() {
            self.choices.zone = dialog.zone_before;
        }
    }

    pub fn tell_start_error(&mut self) {
        if let Some(error) = self.modules.start_error() {
            self.close_dialog();
            self.ask("It was not started", &error, None);
        }
    }

    fn busy_with(&self) -> Option<(&'static str, &'static str)> {
        let runs = |kind: &str| {
            self.modules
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
        } else {
            None
        }
    }

    fn tell_busy(&mut self) -> bool {
        let busy = self.busy_with();
        if let Some((question, details)) = busy {
            self.ask(question, details, None);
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
        self.ask(question, details, Some((yes, Action::Leave { restart })));
    }

    fn leave(&mut self, restart: bool) {
        self.close_dialog();
        if !self.tell_busy() {
            self.leaving = Some(Job::start(&[if restart { "reboot" } else { "poweroff" }]));
        }
    }

    pub fn disks_changed(&mut self) {
        for name in ["health", "disks"] {
            if let Some(number) = self.modules.named(name) {
                self.modules.restart(number);
            }
        }
    }

    pub fn network_changed(&mut self) {
        if let Some(number) = self.modules.named("network") {
            self.modules.restart(number);
        }
    }

    pub fn shows_time(&self) -> bool {
        matches!(self.now, Page::Check(number) if self.modules.list[number].now.running)
    }

    pub fn moves(&self) -> bool {
        self.arrival.moving
    }
}

fn describe_header(
    choices: &mut Choices,
    shell: &Shell,
    title: &str,
    back: Option<Action>,
    button: Option<(&str, bool, Action)>,
) {
    shell.set_title(title.into());
    shell.set_back(back.is_some());
    if back.is_some() {
        choices.add(Zone::Header, back);
    }
    shell.set_button(button.map_or("", |(words, _, _)| words).into());
    if let Some((_, main, action)) = button {
        shell.set_button_main(main);
        choices.add(Zone::Header, Some(action));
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
    if module.kind != "files" && module.kind != "clone" {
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
        (Some(total), Some(done)) if total > 0.0 => format!("{:.0}%", (100.0 * done / total).min(100.0)),
        _ => "0%".to_string(),
    }
}

fn state_of(word: &str) -> State {
    match word {
        "good" => State::Good,
        "care" => State::Care,
        "fail" => State::Fail,
        "unknown" => State::Unknown,
        _ => State::None,
    }
}

fn update<Row: Clone + PartialEq + 'static>(list: &VecModel<Row>, rows: Vec<Row>) {
    while list.row_count() > rows.len() {
        list.remove(list.row_count() - 1);
    }
    for (number, row) in rows.into_iter().enumerate() {
        if number == list.row_count() {
            list.push(row);
        } else if list.row_data(number).as_ref() != Some(&row) {
            list.set_row_data(number, row);
        }
    }
}

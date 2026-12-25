use super::places::{line, steps};
use super::shared::{ModulePage, Shared, update};
use super::{Action as AnyAction, Page};
use crate::choices::{Choices, Text};
use crate::jobs::Job;
use crate::modules::Module;
use crate::platform::keys::Key;
use crate::{FoundLine, InterfaceWindow, Line, PasswordStep, Tone, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::rc::Rc;

const SECRET_ROOM: usize = 128;
const SEND_PASSWORD: &str = "pipe=$(rescue-share key | cut -f2); [ -n \"$pipe\" ] || exit 1; \
    rescue-job start password \"$1\" \"$2\" \"$pipe\" >/dev/null 2>&1; cat > \"$pipe\"";

#[derive(Clone, Copy)]
pub enum Action {
    ShowPlan(usize),
    ShowUnlock(usize),
    Unlock,
    AskToRun,
    Run,
    LookAgain,
    StartAgain,
    GoBack,
}

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Find,
    Unlock,
    Plan,
}

pub struct Password {
    step: Step,
    finding: Job,
    planning: Job,
    unlocking: Job,
    starting: Job,
    seen_run: u32,
    run_was_shown: bool,
    device: String,
    account: String,
    is_linux: bool,
    locked: String,
    password: Text,
    again: Text,
    key: Text,
    found: Rc<VecModel<FoundLine>>,
    locked_lines: Rc<VecModel<Line>>,
    steps: Rc<VecModel<crate::Step>>,
    notes: Rc<VecModel<SharedString>>,
    warnings: Rc<VecModel<SharedString>>,
}

fn wipe(secret: String) {
    let mut bytes = secret.into_bytes();
    unsafe { libc::explicit_bzero(bytes.as_mut_ptr().cast(), bytes.capacity()) };
}

fn line_of(secret: &Text) -> String {
    let letters = secret.get();
    let mut line = String::with_capacity(letters.len() + 1);
    line.push_str(&letters);
    line.push('\n');
    wipe(letters);
    line
}

fn module_of(shared: &Shared) -> Option<&Module> {
    shared
        .module_of(Password::KIND)
        .map(|number| &shared.modules.list[number])
}

impl Password {
    fn shows_run(&self, shared: &Shared) -> bool {
        module_of(shared).is_some_and(|module| {
            let has_ended = !module.last.output.is_empty() || module.last.failed;
            module.now.running || (module.run != self.seen_run && has_ended)
        })
    }

    fn find_accounts(&mut self) {
        self.step = Step::Find;
        self.finding = Job::start(&["rescue-passwd", "find"]);
    }

    fn wipe_secrets(&self) {
        self.password.wipe();
        self.again.wipe();
        self.key.wipe();
    }

    fn look_again(&mut self, shared: &mut Shared) {
        self.wipe_secrets();
        shared.choices.to_top();
        self.find_accounts();
    }

    fn show_plan(&mut self, shared: &mut Shared, number: usize) {
        let record = &self.finding.output.records[number];
        self.device = record.field(1).to_string();
        self.account = record.field(2).to_string();
        self.is_linux = record.field(4) == "linux";
        self.password.wipe();
        self.again.wipe();
        self.step = Step::Plan;
        shared.choices.to_top();
        self.planning = Job::start(&["rescue-passwd", "plan", &self.device, &self.account]);
    }

    fn show_unlock(&mut self, shared: &mut Shared, number: usize) {
        self.locked = self.finding.output.records[number].field(1).to_string();
        self.key.wipe();
        self.unlocking = Job::default();
        self.step = Step::Unlock;
        shared.choices.to_top();
    }

    fn unlock(&mut self) {
        if self.unlocking.running {
            return;
        }
        let line = line_of(&self.key);
        self.unlocking = Job::start_with(&["rescue-unlock", "open", &self.locked], Some(&line));
        wipe(line);
        self.key.wipe();
    }

    fn run(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        let line = line_of(&self.password);
        let command = ["sh", "-c", SEND_PASSWORD, "sh", &self.device, &self.account];
        self.starting = Job::start_with(&command, Some(&line));
        wipe(line);
        self.password.wipe();
        self.again.wipe();
    }

    fn has_a_repeated_password(&self) -> bool {
        let (password, again) = (self.password.get(), self.again.get());
        let repeated = !password.is_empty() && password == again;
        wipe(password);
        wipe(again);
        repeated
    }

    fn ask_to_run(&mut self, shared: &mut Shared) {
        if self.is_linux && !self.has_a_repeated_password() {
            return;
        }
        let confirm = self.planning.output.find("confirm");
        let question = confirm.map_or("Reset the password?", |confirm| confirm.field(1));
        let (details, yes) = if self.is_linux {
            (
                "Claude does not see the new password. It writes to the disk of the PC.",
                "Reset",
            )
        } else {
            ("Claude does not do this. It writes to the disk of the PC.", "Clear")
        };
        shared.ask(question, details, Some((yes, AnyAction::Password(Action::Run))));
    }

    fn start_again(&mut self, shared: &mut Shared) {
        if let Some(module) = module_of(shared) {
            self.seen_run = module.run;
        }
        self.look_again(shared);
    }

    fn describe_button(choices: &mut Choices, layout: &crate::Password, words: &str, action: Action) {
        layout.set_button(words.into());
        layout.set_button_index(choices.add(Zone::Page, Some(AnyAction::Password(action))));
    }

    fn describe_find(&self, choices: &mut Choices, layout: &crate::Password, module: &Module) {
        let records = || self.finding.output.records.iter().enumerate();
        let mut found = Vec::new();
        let mut accounts = 0;
        layout.set_heading(module.title.as_str().into());
        layout.set_below(module.about.as_str().into());
        for (number, record) in records() {
            if record.is("system") {
                found.push(FoundLine {
                    is_system: true,
                    name: record.field(1).into(),
                    more: record.field(3).into(),
                    index: -1,
                });
            } else if record.is("account") {
                let show = AnyAction::Password(Action::ShowPlan(number));
                found.push(FoundLine {
                    is_system: false,
                    name: record.field(2).into(),
                    more: record.field(3).into(),
                    index: choices.add(Zone::Page, Some(show)),
                });
                accounts += 1;
            }
        }
        update(&self.found, found);
        let note = match (self.finding.running, accounts) {
            (true, _) => "Looking for accounts",
            (false, 0) => "No Windows or Linux was found on a readable disk.",
            (false, _) => "",
        };
        layout.set_note(note.into());
        let unlock = |(number, note): (usize, &crate::jobs::Record)| {
            let show = AnyAction::Password(Action::ShowUnlock(number));
            line(choices, "Unlock an encrypted disk", note.field(2), Tone::Mute, show)
        };
        let locked = records().filter(|(_, record)| record.is("note")).map(unlock).collect();
        update(&self.locked_lines, locked);
        layout.set_button("".into());
        if !self.finding.running {
            Self::describe_button(choices, layout, "Look again", Action::LookAgain);
        }
    }

    fn describe_unlock(&self, choices: &mut Choices, layout: &crate::Password) {
        let error = self.unlocking.output.find("error");
        layout.set_field_index(choices.add_field(Zone::Page, &self.key));
        layout.set_key(self.key.hidden().into());
        let status = match error {
            Some(error) => error.field(1),
            None if self.unlocking.running => "Opening the disk",
            None => "",
        };
        layout.set_status(status.into());
        layout.set_failed(error.is_some());
        Self::describe_button(choices, layout, "Unlock", Action::Unlock);
    }

    fn describe_plan(&self, choices: &mut Choices, layout: &crate::Password) {
        let output = &self.planning.output;
        let refused = output.find("error");
        let texts_of = |kind: &str| -> Vec<SharedString> {
            let of_kind = output.records.iter().filter(|record| record.is(kind));
            of_kind.map(|record| record.field(1).into()).collect()
        };
        layout.set_planned(false);
        if self.planning.running {
            layout.set_heading(self.account.as_str().into());
            layout.set_below("Looking at the account".into());
            return;
        }
        if refused.is_some() || output.is_empty() {
            let reason = "It could not be looked at. Nothing was changed.";
            layout.set_heading("This account cannot be reset here".into());
            layout.set_below(refused.map_or(reason, |refused| refused.field(1)).into());
            return;
        }
        layout.set_planned(true);
        layout.set_heading(self.account.as_str().into());
        layout.set_below("This is what will be done:".into());
        update(&self.steps, steps(output, "step", true));
        update(&self.notes, texts_of("note"));
        update(&self.warnings, texts_of("warning"));
        layout.set_wants_password(self.is_linux);
        if self.is_linux {
            layout.set_field_index(choices.add_field(Zone::Page, &self.password));
            choices.add_field(Zone::Page, &self.again);
            layout.set_password(self.password.hidden().into());
            layout.set_again(self.again.hidden().into());
        }
        let words = if self.is_linux {
            "Reset password"
        } else {
            "Clear password"
        };
        Self::describe_button(choices, layout, words, Action::AskToRun);
    }

    fn describe_run(&self, choices: &mut Choices, layout: &crate::Password, module: &Module) {
        let run = if module.now.running { &module.now } else { &module.last };
        let failed = run.output.find("failed").or_else(|| run.output.find("error"));
        let (heading, below) = match (run.running, run.output.find("ready")) {
            (true, _) => ("Resetting", "Do not switch off the PC now."),
            (false, Some(ready)) => ("Done", ready.field(1)),
            (false, None) => (
                "The reset did not work",
                failed.map_or("It ended without a reason.", |failed| failed.field(1)),
            ),
        };
        layout.set_heading(heading.into());
        layout.set_below(below.into());
        update(&self.steps, steps(&run.output, "step", false));
        layout.set_button("".into());
        if !run.running {
            Self::describe_button(choices, layout, "Done", Action::StartAgain);
        }
    }
}

impl ModulePage for Password {
    type Action = Action;
    const KIND: &'static str = "password";

    fn new(window: &InterfaceWindow) -> Password {
        let password = Password {
            step: Step::Find,
            finding: Job::default(),
            planning: Job::default(),
            unlocking: Job::default(),
            starting: Job::default(),
            seen_run: 0,
            run_was_shown: false,
            device: String::new(),
            account: String::new(),
            is_linux: false,
            locked: String::new(),
            password: Text::for_secret(SECRET_ROOM),
            again: Text::for_secret(SECRET_ROOM),
            key: Text::for_secret(SECRET_ROOM),
            found: Rc::default(),
            locked_lines: Rc::default(),
            steps: Rc::default(),
            notes: Rc::default(),
            warnings: Rc::default(),
        };
        let layout = window.global::<crate::Password>();
        layout.set_found(ModelRc::from(password.found.clone()));
        layout.set_locked(ModelRc::from(password.locked_lines.clone()));
        layout.set_steps(ModelRc::from(password.steps.clone()));
        layout.set_notes(ModelRc::from(password.notes.clone()));
        layout.set_warnings(ModelRc::from(password.warnings.clone()));
        password
    }

    fn open(&mut self, shared: &mut Shared) {
        if !self.shows_run(shared) && self.step == Step::Find && !self.finding.running {
            self.find_accounts();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Password>();
        let shows_run = self.shows_run(shared);
        let Shared { modules, choices, .. } = shared;
        let Some(module) = modules.list.iter().find(|module| module.kind == Self::KIND) else {
            return;
        };
        let go_back = AnyAction::Password(Action::GoBack);
        let (step, title, back) = match (shows_run, self.step) {
            (true, _) => (PasswordStep::Run, module.words.as_str(), None),
            (false, Step::Find) => (PasswordStep::Find, "", None),
            (false, Step::Unlock) => (PasswordStep::Unlock, module.words.as_str(), Some(go_back)),
            (false, Step::Plan) => (PasswordStep::Plan, module.words.as_str(), Some(go_back)),
        };
        layout.set_step(step);
        match step {
            PasswordStep::Run => self.describe_run(choices, &layout, module),
            PasswordStep::Find => self.describe_find(choices, &layout, module),
            PasswordStep::Unlock => self.describe_unlock(choices, &layout),
            PasswordStep::Plan => self.describe_plan(choices, &layout),
        }
        super::shared::describe_header(choices, window, title, back, None);
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ShowPlan(number) => self.show_plan(shared, number),
            Action::ShowUnlock(number) => self.show_unlock(shared, number),
            Action::Unlock => self.unlock(),
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::LookAgain => self.look_again(shared),
            Action::StartAgain => self.start_again(shared),
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.step == Step::Find || self.shows_run(shared) {
            return false;
        }
        self.look_again(shared);
        true
    }

    fn take_key(&mut self, _shared: &mut Shared, _key: Key) -> bool {
        false
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
        let has_opened = !self.unlocking.running && self.unlocking.output.find("open").is_some();
        if self.step == Step::Unlock && has_opened {
            self.unlocking = Job::default();
            self.look_again(shared);
        }
        let shows_run = self.shows_run(shared);
        if shows_run && !self.run_was_shown {
            self.step = Step::Find;
            self.wipe_secrets();
            if shared.is_on(Page::Password) {
                shared.choices.to_top();
            }
        }
        self.run_was_shown = shows_run;
    }

    fn disks_changed(&mut self, _shared: &mut Shared) {}

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![
            &mut self.finding,
            &mut self.planning,
            &mut self.unlocking,
            &mut self.starting,
        ]
    }
}

use super::Action as AnyAction;
use super::shared::{ModulePage, Shared};
use super::sheet::Sheet;
use crate::Tone;
use crate::choices::{Text, wipe};
use crate::jobs::Job;
use crate::modules::{Module, Run};

const SECRET_ROOM: usize = 128;
const SEND_PASSWORD: &str = "pipe=$(rescue-share key | cut -f2); [ -n \"$pipe\" ] || exit 1; \
    rescue-job start password \"$1\" \"$2\" \"$pipe\" >/dev/null 2>&1; cat > \"$pipe\"";

const SEND_KEY: &str = "pipe=$(rescue-share key | cut -f2); \
    [ -n \"$pipe\" ] || { printf 'error\\tThe key could not be passed on. Try it again.\\n'; exit 1; }; \
    exec 3<&0; cat <&3 >\"$pipe\" & rescue-unlock open \"$1\" \"$pipe\"; kill $! 2>/dev/null";

#[derive(Clone, Copy)]
pub enum Action {
    ShowPlan(usize),
    ShowUnlock(usize),
    Unlock,
    AskToRun,
    Run,
    LookAgain,
    StartAgain,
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
    device: String,
    account: String,
    is_linux: bool,
    locked: String,
    password: Text,
    again: Text,
    key: Text,
}

fn describe_button(sheet: &mut Sheet, words: &str, main: bool, action: Action) {
    sheet.space(20.0);
    sheet.button(words, main, action);
    sheet.space(6.0);
}

impl Password {
    pub fn new() -> Password {
        Password {
            step: Step::Find,
            finding: Job::default(),
            planning: Job::default(),
            unlocking: Job::default(),
            starting: Job::default(),
            device: String::new(),
            account: String::new(),
            is_linux: false,
            locked: String::new(),
            password: Text::for_secret(SECRET_ROOM),
            again: Text::for_secret(SECRET_ROOM),
            key: Text::for_secret(SECRET_ROOM),
        }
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
        self.wipe_secrets();
        self.step = Step::Plan;
        shared.choices.to_top();
        self.planning = Job::start(&["rescue-passwd", "plan", &self.device, &self.account]);
    }

    fn show_unlock(&mut self, shared: &mut Shared, number: usize) {
        self.locked = self.finding.output.records[number].field(1).to_string();
        self.wipe_secrets();
        self.unlocking = Job::default();
        self.step = Step::Unlock;
        shared.choices.to_top();
    }

    fn unlock(&mut self) {
        if self.unlocking.running {
            return;
        }
        let line = self.key.line();
        self.unlocking = Job::start_with(&["sh", "-c", SEND_KEY, "sh", &self.locked], Some(&line));
        wipe(line);
        self.wipe_secrets();
    }

    fn run(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        let line = self.password.line();
        let command = ["sh", "-c", SEND_PASSWORD, "sh", &self.device, &self.account];
        self.starting = Job::start_with(&command, Some(&line));
        wipe(line);
        self.wipe_secrets();
    }

    fn has_a_repeated_password(&self) -> bool {
        let (password, again) = (self.password.get(), self.again.get());
        let repeated = !password.is_empty() && password == again;
        wipe(password);
        wipe(again);
        repeated
    }

    fn ask_to_run(&self, shared: &mut Shared) {
        if self.is_linux && !self.has_a_repeated_password() {
            return;
        }
        let question = self.planning.output.text("confirm").unwrap_or("Reset the password?");
        let (details, yes) = if self.is_linux {
            (
                "This writes to the disk of the PC. Claude does not see the password.",
                "Reset",
            )
        } else {
            ("This writes to the disk of the PC.", "Clear")
        };
        shared.ask(question, details, Some((yes, Action::Run.into())));
    }

    fn describe_find(&self, sheet: &mut Sheet, module: &Module) {
        let output = &self.finding.output;
        sheet.first_step(&module.title, &module.about);
        for (number, record) in output.records.iter().enumerate() {
            if record.is("system") {
                sheet.space(16.0);
                sheet.text(record.field(2), Tone::Ink);
                if !record.field(4).is_empty() {
                    sheet.space(1.0);
                    sheet.small(record.field(4));
                }
            } else if record.is("account") {
                sheet.line(record.field(2), record.field(3), Tone::Mute, Action::ShowPlan(number));
            }
        }
        if self.finding.running || !output.has("account") {
            sheet.space(12.0);
            let nothing = "No Windows or Linux was found.";
            sheet.text(if self.finding.running { "Looking for accounts" } else { nothing }, Tone::Faint);
        }
        for (number, note) in output.numbered("note") {
            sheet.space(6.0);
            sheet.line("Unlock an encrypted disk", note.field(2), Tone::Mute, Action::ShowUnlock(number));
        }
        if !self.finding.running {
            describe_button(sheet, "Look again", false, Action::LookAgain);
        }
    }

    fn describe_unlock(&self, sheet: &mut Sheet) {
        let below = "Type its BitLocker recovery key or password, LUKS passphrase or FileVault password. \
            Claude does not see it.";
        sheet.heading("Unlock the disk", below);
        sheet.field("Key", &self.key);
        sheet.space(10.0);
        let waiting = if self.unlocking.running { "Opening the disk" } else { "" };
        sheet.status_beside_the_names(self.unlocking.output.text("error"), waiting);
        sheet.space(8.0);
        sheet.button("Unlock", true, Action::Unlock);
        sheet.move_beside_the_names();
    }

    fn describe_plan(&self, sheet: &mut Sheet) {
        let output = &self.planning.output;
        if self.planning.running {
            sheet.heading(&self.account, "Looking at the account");
            return;
        }
        if output.has("error") || output.is_empty() {
            let reason = output.text("error").unwrap_or("It could not be read.");
            sheet.heading("This account cannot be reset here", reason);
            return;
        }
        sheet.heading(&self.account, "");
        sheet.plan_steps(output, "step");
        sheet.small_notes(output, 10.0);
        for warning in output.all("warning") {
            sheet.space(10.0);
            sheet.text(warning.field(1), Tone::Warn);
        }
        if self.is_linux {
            sheet.space(14.0);
            sheet.field("New password", &self.password);
            sheet.field("Repeat", &self.again);
            sheet.space(10.0);
        }
        let words = if self.is_linux { "Reset password" } else { "Clear password" };
        describe_button(sheet, words, true, Action::AskToRun);
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ShowPlan(number) => self.show_plan(shared, number),
            Action::ShowUnlock(number) => self.show_unlock(shared, number),
            Action::Unlock => self.unlock(),
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::LookAgain => self.look_again(shared),
            Action::StartAgain => {
                shared.see_the_end();
                self.look_again(shared);
            }
        }
    }
}

impl ModulePage for Password {
    fn open(&mut self, _shared: &mut Shared, shows_run: bool) {
        if self.step == Step::Find && !self.finding.running && !shows_run {
            self.find_accounts();
        }
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        match self.step {
            Step::Find => self.describe_find(sheet, module),
            Step::Unlock => self.describe_unlock(sheet),
            Step::Plan => self.describe_plan(sheet),
        }
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        let reason = output.text("failed").or(output.text("error"));
        let (heading, below) = match (run.running, output.text("ready")) {
            (true, _) => ("Resetting", "Do not switch off the PC now."),
            (false, Some(ready)) => ("Done", ready),
            (false, None) => ("The reset did not work", reason.unwrap_or("It ended without a reason.")),
        };
        sheet.heading(heading, below);
        sheet.run_steps(output);
        if !run.running {
            describe_button(sheet, "Done", true, Action::StartAgain);
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.step == Step::Find {
            return false;
        }
        self.look_again(shared);
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared, appears: bool) {
        if self.step == Step::Unlock && !self.unlocking.running && self.unlocking.output.has("open") {
            self.unlocking = Job::default();
            self.look_again(shared);
        }
        if appears {
            self.step = Step::Find;
            self.wipe_secrets();
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![
            &mut self.finding,
            &mut self.planning,
            &mut self.unlocking,
            &mut self.starting,
        ]
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Password(action)
    }
}

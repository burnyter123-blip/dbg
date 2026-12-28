use super::Action as AnyAction;
use super::clone::{describe_amounts, describe_unreadable};
use super::displays;
use super::shared::{ModulePage, Shared};
use super::sheet::Sheet;
use crate::Tone;
use crate::choices::Text;
use crate::jobs::Job;
use crate::modules::{Module, Run};

const TYPED_ROOM: usize = 16;
const ERASES_ITSELF: &str = "The SSD";

#[derive(Clone, Copy)]
pub enum Action {
    Choose(usize),
    AskToRun,
    Run,
    AskToStop,
    StartAgain,
}

pub struct Erase {
    disks: Job,
    planning: Job,
    disk: Option<String>,
    typed: Text,
}

impl Erase {
    pub fn new() -> Erase {
        Erase {
            disks: Job::default(),
            planning: Job::default(),
            disk: None,
            typed: Text::with_room(TYPED_ROOM),
        }
    }

    fn show_disks(&mut self) {
        self.disk = None;
        self.typed.wipe();
        self.disks = Job::start(&["rescue-erase", "disks"]);
    }

    fn show_plan(&mut self, shared: &mut Shared, disk: String) {
        shared.choices.to_top();
        self.typed.wipe();
        self.planning = Job::start(&["rescue-erase", "plan", &disk]);
        self.disk = Some(disk);
    }

    fn is_confirmed(&self) -> bool {
        let asked = self.planning.output.text("type");
        asked.is_some_and(|asked| asked.eq_ignore_ascii_case(self.typed.get().trim()))
    }

    fn ask_to_run(&self, shared: &mut Shared) {
        let Some(lost) = self.planning.output.find("lost") else {
            return;
        };
        if self.is_confirmed() {
            let details = format!("{} There is no way back.", lost.field(1));
            shared.ask(lost.field(2), &details, Some(("Erase", Action::Run.into())));
        }
    }

    fn run(&self, shared: &mut Shared) {
        shared.close_dialog();
        if let (Some(disk), Some(agreed)) = (&self.disk, self.planning.output.text("agree")) {
            shared.start(&[disk, agreed, self.typed.get().trim()]);
        }
    }

    fn describe_disks(&self, sheet: &mut Sheet, module: &Module) {
        let output = &self.disks.output;
        sheet.first_step(&module.title, format!("{} Which disk?", module.about));
        sheet.lines(output.numbered("disk"), Action::Choose);
        sheet.space(12.0);
        if !output.has("disk") {
            let nothing = "There is no disk that can be erased.";
            sheet.text(if self.disks.running { "Looking for disks" } else { nothing }, Tone::Faint);
            sheet.space(6.0);
        }
        sheet.notes(output, "note", Tone::Faint);
    }

    fn describe_plan(&self, sheet: &mut Sheet) {
        let output = &self.planning.output;
        if self.planning.running {
            sheet.heading("Plan", "Looking at the disk");
            return;
        }
        let (Some(asked), None) = (output.find("type"), output.find("error")) else {
            let reason = output.text("error").unwrap_or("The disk could not be read.");
            sheet.heading("This disk cannot be erased", reason);
            return;
        };
        sheet.heading("Plan", "");
        sheet.notes(output, "lost", Tone::Bad);
        sheet.space(14.0);
        displays::describe(sheet, output, false, 0);
        sheet.space(18.0);
        sheet.plan_steps(output, "do");
        sheet.space(12.0);
        sheet.notes(output, "warning", Tone::Warn);
        sheet.notes(output, "note", Tone::Faint);
        sheet.space(18.0);
        sheet.text(asked.field(2), Tone::Ink);
        sheet.space(2.0);
        sheet.small(asked.field(3));
        sheet.space(12.0);
        sheet.field("Confirm", &self.typed);
        sheet.space(18.0);
        if self.is_confirmed() {
            sheet.button("Erase for good", true, Action::AskToRun);
        } else {
            sheet.button_that_waits("Erase for good");
        }
        sheet.move_beside_the_names();
        sheet.space(12.0);
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::Choose(number) => {
                let disk = self.disks.output.records[number].field(1).to_string();
                self.show_plan(shared, disk);
            }
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::AskToStop => {
                shared.ask_to_stop("Stop erasing?", "Some files on the disk can still be read then.");
            }
            Action::StartAgain => {
                shared.see_the_end();
                shared.choices.to_top();
                self.show_disks();
            }
        }
    }
}

impl ModulePage for Erase {
    fn open(&mut self, _shared: &mut Shared, shows_run: bool) {
        if self.disk.is_none() && !shows_run {
            self.show_disks();
        }
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        if self.disk.is_some() {
            self.describe_plan(sheet);
        } else {
            self.describe_disks(sheet, module);
        }
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        if run.running {
            let step = output.text("step").unwrap_or("Starting");
            if let (Some(all), Some(done), true) = (output.find("total"), output.find("done"), run.can_stop()) {
                describe_amounts(sheet, step, all, done);
            } else {
                sheet.heading(step, "Do not switch off the PC now.");
                if let (Some(progress), true) = (output.find("progress"), step.starts_with(ERASES_ITSELF)) {
                    sheet.bar(progress.number(1) / 100.0);
                    sheet.space(18.0);
                }
            }
        } else if let Some(ready) = output.find("ready") {
            sheet.heading(ready.field(1), ready.field(2));
        } else {
            let is_partial = output.has("incomplete");
            let heading = if is_partial { "The disk is not empty" } else { "Nothing was erased" };
            sheet.heading(heading, output.text("error").unwrap_or("It ended early. Start it again."));
        }
        sheet.run_steps(output);
        sheet.space(12.0);
        sheet.notes(output, "incomplete", Tone::Bad);
        if run.running {
            describe_unreadable(sheet, output, "written");
        }
        sheet.notes(output, "warning", Tone::Warn);
        sheet.space(8.0);
        if !run.running {
            sheet.button("Done", true, Action::StartAgain);
        } else if run.can_stop() {
            sheet.button("Stop", false, Action::AskToStop);
        }
        sheet.space(12.0);
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.disk.is_none() {
            return false;
        }
        shared.choices.to_top();
        self.show_disks();
        true
    }

    fn disks_changed(&mut self, _shared: &mut Shared) {
        if self.disk.is_none() && !self.disks.output.is_empty() {
            self.disks.repeat(&["rescue-erase", "disks"]);
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.disks, &mut self.planning]
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Erase(action)
    }
}

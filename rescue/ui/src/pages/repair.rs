use super::Action as AnyAction;
use super::shared::{ModulePage, Shared};
use super::sheet::Sheet;
use crate::Tone;
use crate::jobs::Job;
use crate::modules::{Module, Run};

#[derive(Clone, Copy)]
pub enum Action {
    ShowPlan(usize),
    AskToRun,
    Run,
    StartAgain,
}

#[derive(Default)]
pub struct Repair {
    plans: bool,
    finding: Job,
    planning: Job,
    device: String,
    name: String,
}

impl Repair {
    fn find_linux(&mut self) {
        self.plans = false;
        self.finding = Job::start(&["rescue-repair", "find"]);
    }

    fn show_plan(&mut self, shared: &mut Shared, number: usize) {
        let system = &self.finding.output.records[number];
        self.device = system.field(1).to_string();
        self.name = system.field(2).to_string();
        self.plans = true;
        shared.choices.to_top();
        self.planning = Job::start(&["rescue-repair", "plan", &self.device]);
    }

    fn describe_plan(&self, sheet: &mut Sheet) {
        let plan = &self.planning.output;
        if self.planning.running {
            sheet.heading(&self.name, "Looking at how it starts");
            return;
        }
        if plan.has("refused") || plan.is_empty() {
            let reason = plan.text("refused").unwrap_or("It could not be read.");
            sheet.heading("This Linux cannot be repaired here", reason);
            return;
        }
        sheet.heading(&self.name, "This is what will be done:");
        sheet.plan_steps(plan, "step");
        if let Some(warning) = plan.text("warning") {
            sheet.space(8.0);
            sheet.text(warning, Tone::Warn);
        }
        sheet.space(20.0);
        sheet.button("Repair", true, Action::AskToRun);
        sheet.space(6.0);
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ShowPlan(number) => self.show_plan(shared, number),
            Action::AskToRun => {
                let details = "This writes to the disk of this PC. If the disk is failing, copy its files first.";
                shared.ask(&format!("Repair {}?", self.name), details, Some(("Repair", Action::Run.into())));
            }
            Action::Run => shared.start(&[&self.device]),
            Action::StartAgain => {
                shared.see_the_end();
                shared.choices.to_top();
                self.find_linux();
            }
        }
    }
}

impl ModulePage for Repair {
    fn open(&mut self, _shared: &mut Shared, shows_run: bool) {
        if !self.plans && !self.finding.running && !shows_run {
            self.find_linux();
        }
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        if self.plans {
            self.describe_plan(sheet);
            return;
        }
        let output = &self.finding.output;
        sheet.first_step(&module.title, &module.about);
        sheet.lines(output.numbered("system"), Action::ShowPlan);
        if self.finding.running {
            sheet.text("Looking for Linux systems", Tone::Faint);
        } else if !output.has("system") {
            sheet.text("No Linux was found on this PC.", Tone::Faint);
        }
        sheet.small_notes(output, 8.0);
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        if run.running {
            sheet.heading("Repairing", "Do not switch off the PC now.");
        } else if output.has("ready") {
            sheet.heading("Repaired", "Restart the PC to check.");
        } else {
            let reason = output.text("failed").or(output.text("refused"));
            sheet.heading("The repair did not work", reason.unwrap_or("It ended without a reason."));
        }
        sheet.run_steps(output);
        for line in output.all("line") {
            sheet.space(3.0);
            sheet.mono(line.field(1));
        }
        if !run.running {
            sheet.space(20.0);
            sheet.button("Done", true, Action::StartAgain);
            sheet.space(6.0);
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        shared.choices.to_top();
        std::mem::take(&mut self.plans)
    }

    fn jobs_ended(&mut self, _shared: &mut Shared, appears: bool) {
        if appears {
            self.plans = false;
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.finding, &mut self.planning]
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Repair(action)
    }
}

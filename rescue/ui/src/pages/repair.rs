use super::places::{line, steps};
use super::shared::{ModulePage, Shared, update};
use super::{Action as AnyAction, Page};
use crate::jobs::Job;
use crate::modules::Module;
use crate::platform::keys::Key;
use crate::{InterfaceWindow, Line, Tone, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::rc::Rc;

#[derive(Clone, Copy)]
pub enum Action {
    ShowPlan(usize),
    AskToRun,
    Run,
    StartAgain,
    GoBack,
}

#[derive(PartialEq)]
enum Stage {
    Find,
    Plan,
}

#[derive(Default)]
struct Sheet {
    heading: String,
    below: String,
    lines: Vec<Line>,
    note: &'static str,
    notes: Vec<SharedString>,
    steps: Vec<crate::Step>,
    warning: String,
    output: Vec<SharedString>,
    button: Option<(&'static str, Action)>,
}

impl Sheet {
    fn headed(heading: &str, below: &str) -> Sheet {
        Sheet {
            heading: heading.to_string(),
            below: below.to_string(),
            ..Sheet::default()
        }
    }
}

pub struct Repair {
    stage: Stage,
    finding: Job,
    planning: Job,
    seen_run: u32,
    showed_run: bool,
    device: String,
    name: String,
    lines: Rc<VecModel<Line>>,
    notes: Rc<VecModel<SharedString>>,
    steps: Rc<VecModel<crate::Step>>,
    output: Rc<VecModel<SharedString>>,
}

fn module_of(shared: &Shared) -> Option<&Module> {
    shared
        .module_of(Repair::KIND)
        .map(|number| &shared.modules.list[number])
}

fn run_sheet(module: &Module) -> Sheet {
    let run = if module.now.running { &module.now } else { &module.last };
    let reason = run.output.find("failed").or_else(|| run.output.find("refused"));
    let mut sheet = if run.running {
        Sheet::headed("Repairing", "Do not switch off the PC now.")
    } else if run.output.find("ready").is_some() {
        Sheet::headed("Repaired", "Restart the PC and see whether it starts.")
    } else {
        let reason = reason.map_or("It ended without a reason.", |reason| reason.field(1));
        Sheet::headed("The repair did not work", reason)
    };
    sheet.steps = steps(&run.output, "step", false);
    let lines = run.output.records.iter().filter(|record| record.is("line"));
    sheet.output = lines.map(|record| record.field(1).into()).collect();
    sheet.button = (!run.running).then_some(("Done", Action::StartAgain));
    sheet
}

impl Repair {
    fn find_linux(&mut self) {
        self.stage = Stage::Find;
        self.finding = Job::start(&["rescue-repair", "find"]);
    }

    fn shows_run(&self, shared: &Shared) -> bool {
        module_of(shared)
            .is_some_and(|module| module.now.running || (module.run != self.seen_run && !module.last.output.is_empty()))
    }

    fn show_plan(&mut self, shared: &mut Shared, number: usize) {
        let system = &self.finding.output.records[number];
        self.device = system.field(1).to_string();
        self.name = system.field(2).to_string();
        self.stage = Stage::Plan;
        shared.choices.to_top();
        self.planning = Job::start(&["rescue-repair", "plan", &self.device]);
    }

    fn ask_to_run(&self, shared: &mut Shared) {
        let details = "This writes to the disk of this PC. If the disk is failing, copy its files first.";
        let run = AnyAction::Repair(Action::Run);
        shared.ask(&format!("Repair {}?", self.name), details, Some(("Repair", run)));
    }

    fn run(&self, shared: &mut Shared) {
        shared.close_dialog();
        if let Some(module) = shared.module_of(Self::KIND) {
            shared.modules.start(module, &[&self.device]);
        }
    }

    fn start_again(&mut self, shared: &mut Shared) {
        self.seen_run = module_of(shared).map_or(0, |module| module.run);
        shared.choices.to_top();
        self.find_linux();
    }

    fn find_sheet(&self, shared: &mut Shared, module: usize) -> Sheet {
        let module = &shared.modules.list[module];
        let mut sheet = Sheet::headed(&module.title, &module.about);
        let records = &self.finding.output.records;
        for (number, system) in records.iter().enumerate().filter(|(_, record)| record.is("system")) {
            let show = AnyAction::Repair(Action::ShowPlan(number));
            let choices = &mut shared.choices;
            sheet
                .lines
                .push(line(choices, system.field(2), system.field(3), Tone::Mute, show));
        }
        sheet.note = match (self.finding.running, sheet.lines.is_empty()) {
            (true, _) => "Looking for Linux systems",
            (false, true) => "No Linux was found on this PC.",
            (false, false) => "",
        };
        let notes = records.iter().filter(|record| record.is("note"));
        sheet.notes = notes.map(|record| record.field(1).into()).collect();
        sheet
    }

    fn plan_sheet(&self) -> Sheet {
        let plan = &self.planning.output;
        let refused = plan.find("refused");
        if self.planning.running {
            return Sheet::headed(&self.name, "Looking at how it starts");
        }
        if refused.is_some() || plan.is_empty() {
            let reason = refused.map_or("It could not be looked at. Nothing was changed.", |refused| {
                refused.field(1)
            });
            return Sheet::headed("This Linux cannot be repaired here", reason);
        }
        Sheet {
            steps: steps(plan, "step", true),
            warning: plan.find("warning").map_or("", |warning| warning.field(1)).to_string(),
            button: Some(("Repair", Action::AskToRun)),
            ..Sheet::headed(&self.name, "This is what will be done:")
        }
    }

    fn show(&self, shared: &mut Shared, layout: &crate::Repair, sheet: Sheet) {
        layout.set_heading(sheet.heading.into());
        layout.set_below(sheet.below.into());
        layout.set_note(sheet.note.into());
        layout.set_warning(sheet.warning.into());
        layout.set_button(sheet.button.map_or("", |(words, _)| words).into());
        if let Some((_, action)) = sheet.button {
            layout.set_button_index(shared.choices.add(Zone::Page, Some(AnyAction::Repair(action))));
        }
        update(&self.lines, sheet.lines);
        update(&self.notes, sheet.notes);
        update(&self.steps, sheet.steps);
        update(&self.output, sheet.output);
    }
}

impl ModulePage for Repair {
    type Action = Action;
    const KIND: &'static str = "repair";

    fn new(window: &InterfaceWindow) -> Repair {
        let repair = Repair {
            stage: Stage::Find,
            finding: Job::default(),
            planning: Job::default(),
            seen_run: 0,
            showed_run: false,
            device: String::new(),
            name: String::new(),
            lines: Rc::default(),
            notes: Rc::default(),
            steps: Rc::default(),
            output: Rc::default(),
        };
        let layout = window.global::<crate::Repair>();
        layout.set_lines(ModelRc::from(repair.lines.clone()));
        layout.set_notes(ModelRc::from(repair.notes.clone()));
        layout.set_steps(ModelRc::from(repair.steps.clone()));
        layout.set_output(ModelRc::from(repair.output.clone()));
        repair
    }

    fn open(&mut self, shared: &mut Shared) {
        if !self.shows_run(shared) && self.stage == Stage::Find && !self.finding.running {
            self.find_linux();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Repair>();
        let Some(module) = shared.module_of(Self::KIND) else {
            return;
        };
        let words = shared.modules.list[module].words.clone();
        if self.shows_run(shared) {
            let sheet = run_sheet(&shared.modules.list[module]);
            self.show(shared, &layout, sheet);
            shared.describe_header(window, &words, None, None);
        } else if self.stage == Stage::Find {
            let sheet = self.find_sheet(shared, module);
            self.show(shared, &layout, sheet);
            shared.describe_header(window, "", None, None);
        } else {
            self.show(shared, &layout, self.plan_sheet());
            shared.describe_header(window, &words, Some(AnyAction::Repair(Action::GoBack)), None);
        }
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ShowPlan(number) => self.show_plan(shared, number),
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::StartAgain => self.start_again(shared),
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.stage != Stage::Plan || self.shows_run(shared) {
            return false;
        }
        self.stage = Stage::Find;
        shared.choices.to_top();
        true
    }

    fn take_key(&mut self, _shared: &mut Shared, _key: Key) -> bool {
        false
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
        let shows_run = self.shows_run(shared);
        if shows_run && !self.showed_run {
            self.stage = Stage::Find;
            if shared.is_on(Page::Repair) {
                shared.choices.to_top();
            }
        }
        self.showed_run = shows_run;
    }

    fn disks_changed(&mut self, _shared: &mut Shared) {}

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.finding, &mut self.planning]
    }
}

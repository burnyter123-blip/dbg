use super::clone::{amounts, disks, notes, number};
use super::places::{size_words, steps};
use super::shared::{ModulePage, Shared, update};
use super::{Action as AnyAction, Page, displays};
use crate::choices::{Choices, Text};
use crate::jobs::{Job, Output};
use crate::modules::{Module, Run};
use crate::platform::keys::Key;
use crate::{CloneNote, Display, InterfaceWindow, Line, Step, Tone, Zone};
use slint::{ComponentHandle, ModelRc, VecModel};
use std::rc::Rc;

const TYPED_ROOM: usize = 16;

#[derive(Clone, Copy)]
pub enum Action {
    Choose(usize),
    AskToRun,
    Run,
    AskToStop,
    Stop,
    StartAgain,
    GoBack,
}

struct Lists {
    lines: Rc<VecModel<Line>>,
    lost: Rc<VecModel<CloneNote>>,
    displays: Rc<VecModel<Display>>,
    steps: Rc<VecModel<Step>>,
    notes: Rc<VecModel<CloneNote>>,
}

pub struct Erase {
    disks: Job,
    planning: Job,
    disk: Option<String>,
    typed: Text,
    seen_run: u32,
    asks_to_stop: bool,
    shown: bool,
    lists: Lists,
}

fn act(action: Action) -> AnyAction {
    AnyAction::Erase(action)
}

fn module_of(shared: &Shared) -> Option<&Module> {
    shared.module_of(Erase::KIND).map(|number| &shared.modules.list[number])
}

fn may_stop(output: &Output) -> bool {
    let told = |record: &&crate::jobs::Record| record.is("final") || record.is("unfinal");
    output.records.iter().rfind(told).is_none_or(|record| record.is("unfinal"))
}

impl Erase {
    fn shows_run(&self, shared: &Shared) -> bool {
        module_of(shared).is_some_and(|module| {
            let has_ended = !module.last.output.is_empty() || module.last.failed;
            module.now.running || (module.run != self.seen_run && has_ended)
        })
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
        let asked = self.planning.output.find("type");
        asked.is_some_and(|asked| asked.field(1).eq_ignore_ascii_case(self.typed.get().trim()))
    }

    fn ask_to_run(&self, shared: &mut Shared) {
        let Some(lost) = self.planning.output.find("lost") else {
            return;
        };
        if self.is_confirmed() {
            let details = format!("{} There is no way back.", lost.field(1));
            shared.ask(lost.field(2), &details, Some(("Erase", act(Action::Run))));
        }
    }

    fn run(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        let agreed = self.planning.output.find("agree");
        let (Some(module), Some(disk), Some(agreed)) = (shared.module_of(Self::KIND), &self.disk, agreed) else {
            return;
        };
        let typed = self.typed.get();
        shared.modules.start(module, &[disk, agreed.field(1), typed.trim()]);
    }

    fn describe_disks(&self, choices: &mut Choices, layout: &crate::Erase, module: &Module) {
        layout.set_heading(module.title.as_str().into());
        layout.set_below(slint::format!("{} Which disk?", module.about));
        update(&self.lists.lines, disks(&self.disks, choices, |disk| act(Action::Choose(disk))));
        let mut told = notes(&self.disks.output, "note", Tone::Faint);
        let waits = match (self.disks.running, self.disks.output.find("disk").is_some()) {
            (true, false) => "Looking for disks",
            (false, false) => "There is no disk that can be erased.",
            _ => "",
        };
        if !waits.is_empty() {
            told.insert(0, CloneNote { text: waits.into(), tone: Tone::Faint });
        }
        update(&self.lists.notes, told);
    }

    fn describe_plan(&self, choices: &mut Choices, layout: &crate::Erase) {
        let output = &self.planning.output;
        if self.planning.running {
            layout.set_heading("Plan".into());
            layout.set_below("Looking at the disk".into());
            return;
        }
        let (Some(asked), None) = (output.find("type"), output.find("error")) else {
            let reason = "The disk could not be looked at. Nothing was changed.";
            layout.set_heading("This disk cannot be erased".into());
            layout.set_below(output.find("error").map_or(reason, |error| error.field(1)).into());
            return;
        };
        layout.set_heading("Plan".into());
        layout.set_below("".into());
        update(&self.lists.lost, notes(output, "lost", Tone::Bad));
        update(&self.lists.displays, displays::of(output, false, 0, choices));
        update(&self.lists.steps, steps(output, "do", true));
        let mut told = notes(output, "warning", Tone::Warn);
        told.extend(notes(output, "note", Tone::Faint));
        update(&self.lists.notes, told);
        layout.set_asked(asked.field(2).into());
        layout.set_hint(asked.field(3).into());
        layout.set_typed(self.typed.get().into());
        layout.set_field_index(choices.add_field(Zone::Page, &self.typed));
        layout.set_button("Erase for good".into());
        layout.set_main(true);
        let index = if self.is_confirmed() {
            choices.add(Zone::Page, Some(act(Action::AskToRun)))
        } else {
            -1
        };
        layout.set_button_index(index);
    }

    fn describe_run(&self, run: &Run, choices: &mut Choices, layout: &crate::Erase) {
        let output = &run.output;
        let can_stop = may_stop(output);
        if run.running {
            let step = output.find("step").map_or("Starting", |step| step.field(1));
            layout.set_heading(step.into());
            layout.set_below("Do not switch off the PC now.".into());
            let progress = output.find("progress").map(|progress| number(progress, 1) / 100.0);
            if let (Some(all), Some(done), true) = (output.find("total"), output.find("done"), can_stop) {
                layout.set_below(amounts(all, done).into());
                layout.set_has_progress(true);
                layout.set_part((number(done, 1) / number(all, 1).max(1.0)) as f32);
            } else if let (Some(part), true) = (progress, output.find("step").is_some_and(|step| step.field(1).starts_with("The SSD"))) {
                layout.set_has_progress(true);
                layout.set_part(part as f32);
            }
        } else if let Some(ready) = output.find("ready") {
            layout.set_heading(ready.field(1).into());
            layout.set_below(ready.field(2).into());
        } else {
            let is_partial = output.find("incomplete").is_some();
            let reason = output.find("error").map_or("It ended in the middle. Start it again.", |error| error.field(1));
            let heading = if is_partial { "The disk is not empty" } else { "Nothing was erased" };
            layout.set_heading(heading.into());
            layout.set_below(reason.into());
        }
        update(&self.lists.steps, steps(output, "step", false));
        let mut told = notes(output, "incomplete", Tone::Bad);
        let bad = output.find("done").map_or(0.0, |done| number(done, 4));
        if run.running && bad > 0.0 {
            let words = size_words(bad, 1024.0);
            told.push(CloneNote {
                text: slint::format!("{words} could not be written so far."),
                tone: Tone::Warn,
            });
        }
        told.extend(notes(output, "warning", Tone::Warn));
        update(&self.lists.notes, told);
        let button = match (run.running, can_stop) {
            (false, _) => Some(("Done", Action::StartAgain)),
            (true, true) => Some(("Stop", Action::AskToStop)),
            (true, false) => None,
        };
        layout.set_button(button.map_or("", |(words, _)| words).into());
        layout.set_main(!run.running);
        if let Some((_, action)) = button {
            layout.set_button_index(choices.add(Zone::Page, Some(act(action))));
        }
    }

    fn clear(&self, layout: &crate::Erase) {
        layout.set_asked("".into());
        layout.set_button("".into());
        layout.set_has_progress(false);
        update(&self.lists.lines, Vec::new());
        update(&self.lists.lost, Vec::new());
        update(&self.lists.displays, Vec::new());
        update(&self.lists.steps, Vec::new());
        update(&self.lists.notes, Vec::new());
    }
}

impl ModulePage for Erase {
    type Action = Action;
    const KIND: &'static str = "erase";

    fn new(window: &InterfaceWindow) -> Erase {
        let lists = Lists {
            lines: Rc::default(),
            lost: Rc::default(),
            displays: Rc::default(),
            steps: Rc::default(),
            notes: Rc::default(),
        };
        let layout = window.global::<crate::Erase>();
        layout.set_lines(ModelRc::from(lists.lines.clone()));
        layout.set_lost(ModelRc::from(lists.lost.clone()));
        layout.set_displays(ModelRc::from(lists.displays.clone()));
        layout.set_steps(ModelRc::from(lists.steps.clone()));
        layout.set_notes(ModelRc::from(lists.notes.clone()));
        Erase {
            disks: Job::default(),
            planning: Job::default(),
            disk: None,
            typed: Text::with_room(TYPED_ROOM),
            seen_run: 0,
            asks_to_stop: false,
            shown: false,
            lists,
        }
    }

    fn open(&mut self, shared: &mut Shared) {
        if self.disk.is_none() && !self.shows_run(shared) {
            self.show_disks();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Erase>();
        let shows_run = self.shows_run(shared);
        let Shared { modules, choices, .. } = shared;
        let Some(module) = modules.list.iter().find(|module| module.kind == Self::KIND) else {
            return;
        };
        let words = module.words.clone();
        self.clear(&layout);
        let (title, back) = if shows_run {
            let run = if module.now.running { &module.now } else { &module.last };
            self.describe_run(run, choices, &layout);
            (words.as_str(), None)
        } else if self.disk.is_some() {
            self.describe_plan(choices, &layout);
            (words.as_str(), Some(act(Action::GoBack)))
        } else {
            self.describe_disks(choices, &layout, module);
            ("", None)
        };
        shared.describe_header(window, title, back, None);
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::Choose(number) => {
                let disk = self.disks.output.records[number].field(1).to_string();
                self.show_plan(shared, disk);
            }
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::AskToStop => {
                self.asks_to_stop = true;
                let details = "The disk then is only partly erased. Its files can still be read in part.";
                shared.ask("Stop erasing?", details, Some(("Stop", act(Action::Stop))));
            }
            Action::Stop => {
                shared.close_dialog();
                self.asks_to_stop = false;
                if let Some(module) = shared.module_of(Self::KIND) {
                    shared.modules.stop(module);
                }
            }
            Action::StartAgain => {
                self.seen_run = module_of(shared).map_or(0, |module| module.run);
                shared.choices.to_top();
                self.show_disks();
            }
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.shows_run(shared) || self.disk.is_none() {
            return false;
        }
        shared.choices.to_top();
        self.show_disks();
        true
    }

    fn take_key(&mut self, _shared: &mut Shared, _key: Key) -> bool {
        false
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
        let run = module_of(shared).filter(|module| module.now.running);
        if self.asks_to_stop && run.is_none_or(|module| !may_stop(&module.now.output)) {
            self.asks_to_stop = false;
            shared.close_dialog();
        }
        let shows_run = self.shows_run(shared);
        if shows_run && !self.shown && shared.is_on(Page::Erase) {
            shared.choices.to_top();
        }
        self.shown = shows_run;
    }

    fn disks_changed(&mut self, shared: &mut Shared) {
        if !self.shows_run(shared) && self.disk.is_none() && !self.disks.output.is_empty() {
            self.disks.repeat(&["rescue-erase", "disks"]);
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.disks, &mut self.planning]
    }
}

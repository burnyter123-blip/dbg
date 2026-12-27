use super::Action as AnyAction;
use super::places::{Folder, line, size_words, steps};
use super::shared::{ModulePage, Shared, update};
use super::{Page, displays};
use crate::choices::{Choices, Text};
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::platform::keys::Key;
use crate::{CloneFact, CloneNote, OptionEntry, CloneStep, Display, InterfaceWindow, Line, Step, Tick, Tone, Zone};
use slint::{ComponentHandle, ModelRc, VecModel};
use std::rc::Rc;

const NAME_ROOM: usize = 200;
const OPTION_WORDS: [&str; 3] = ["everything", "check", "keep-size"];
const EVERYTHING: usize = 0;
const CHECK: usize = 1;
const KEEP_SIZE: usize = 2;
const BINARY: f64 = 1024.0;
const SECONDS_TOLD_IN_MINUTES: f64 = 5400.0;

#[derive(Clone, Copy)]
pub enum Action {
    ChooseSource(usize),
    ChooseTarget(usize),
    ShowPlaces { for_target: bool },
    OpenVolume(usize),
    ChooseShare(usize),
    OpenShareForm,
    ChooseEntry(usize),
    NameImage,
    ChooseName,
    Toggle(usize),
    AskToRun,
    Run,
    AskToStop,
    Stop,
    StartAgain,
    GoBack,
}

struct Lists {
    lines: Rc<VecModel<Line>>,
    notes: Rc<VecModel<CloneNote>>,
    lost: Rc<VecModel<CloneNote>>,
    displays: Rc<VecModel<Display>>,
    steps: Rc<VecModel<Step>>,
    options: Rc<VecModel<OptionEntry>>,
    bad: Rc<VecModel<CloneFact>>,
}

pub struct Clone {
    step: CloneStep,
    for_target: bool,
    sources: Job,
    targets: Job,
    volumes: Job,
    opening: Job,
    planning: Job,
    folder: Folder,
    source: String,
    target: String,
    image_name: Text,
    options: [bool; 3],
    seen_run: u32,
    asks_to_stop: bool,
    shown: bool,
    lists: Lists,
}

fn act(action: Action) -> AnyAction {
    AnyAction::Clone(action)
}

fn module_of(shared: &Shared) -> Option<&Module> {
    shared.module_of(Clone::KIND).map(|number| &shared.modules.list[number])
}

pub fn number(record: &Record, field: usize) -> f64 {
    record.field(field).parse().unwrap_or(0.0)
}

pub fn notes(output: &Output, kind: &str, tone: Tone) -> Vec<CloneNote> {
    let told = |record: &&Record| record.is(kind) && !record.field(1).is_empty();
    let note = |record: &Record| CloneNote {
        text: record.field(1).into(),
        tone,
    };
    output.records.iter().filter(told).map(note).collect()
}

pub fn disks(job: &Job, choices: &mut Choices, choose: impl Fn(usize) -> AnyAction) -> Vec<Line> {
    let mut lines = Vec::new();
    for (number, disk) in job.output.records.iter().enumerate() {
        if disk.is("disk") {
            lines.push(line(
                choices,
                disk.field(2),
                disk.field(3),
                Tone::Mute,
                choose(number),
            ));
        }
    }
    lines
}

fn time_left(seconds_left: &str) -> String {
    let left: f64 = seconds_left.parse().unwrap_or(0.0);
    if seconds_left.is_empty() {
        String::new()
    } else if left < 60.0 {
        ", less than a minute left".to_string()
    } else if left < SECONDS_TOLD_IN_MINUTES {
        format!(", about {:.0} minutes left", left / 60.0 + 0.5)
    } else {
        format!(", about {:.1} hours left", left / 3600.0)
    }
}

pub fn amounts(all: &Record, done: &Record) -> String {
    let copied = size_words(number(done, 1), BINARY);
    let total = size_words(number(all, 1), BINARY);
    if number(done, 2) > 0.0 {
        let speed = size_words(number(done, 2), BINARY);
        format!("{copied} of {total}, {speed} per second{}", time_left(done.field(3)))
    } else {
        format!("{copied} of {total}")
    }
}

fn unreadable(done: &Record) -> String {
    if number(done, 4) > 0.0 {
        format!("{} could not be read so far.", size_words(number(done, 4), BINARY))
    } else {
        String::new()
    }
}

fn bad_places(output: &Output) -> Vec<CloneFact> {
    let fact = |bad: &Record| {
        let places = if bad.field(2) == "1" { "place" } else { "places" };
        let bytes = size_words(number(bad, 3), BINARY);
        CloneFact {
            name: bad.field(1).into(),
            value: slint::format!("{bytes} in {} {places}", bad.field(2)),
        }
    };
    let records = output.records.iter();
    records.filter(|record| record.is("bad")).map(fact).collect()
}

impl Clone {
    fn shows_run(&self, shared: &Shared) -> bool {
        module_of(shared).is_some_and(|module| {
            let has_ended = !module.last.output.is_empty() || module.last.failed;
            module.now.running || (module.run != self.seen_run && has_ended)
        })
    }

    fn show_sources(&mut self) {
        self.step = CloneStep::Source;
        self.sources = Job::start(&["rescue-clone", "sources"]);
    }

    fn show_targets(&mut self, shared: &mut Shared) {
        self.step = CloneStep::Target;
        shared.choices.to_top();
        self.targets = Job::start(&["rescue-clone", "targets", &self.source]);
    }

    fn chosen_options(&self) -> impl Iterator<Item = &str> {
        let chosen = OPTION_WORDS.into_iter().zip(self.options);
        chosen.filter(|(_, on)| *on).map(|(word, _)| word)
    }

    fn show_plan(&mut self) {
        let mut command = vec!["rescue-clone", "plan", self.source.as_str(), self.target.as_str()];
        command.extend(self.chosen_options());
        let planning = Job::start(&command);
        self.step = CloneStep::Plan;
        self.planning = planning;
    }

    fn plan_anew(&mut self, shared: &mut Shared) {
        self.options = [false; 3];
        shared.choices.to_top();
        self.show_plan();
    }

    fn show_places(&mut self, shared: &mut Shared, for_target: bool) {
        self.for_target = for_target;
        self.step = CloneStep::Places;
        shared.choices.to_top();
        if !for_target {
            self.volumes = Job::start(&["rescue-files", "volumes"]);
        }
        shared.shares.look();
        self.opening = Job::default();
    }

    fn volumes_to_show(&self) -> &Job {
        if self.for_target { &self.targets } else { &self.volumes }
    }

    fn show_folder(&mut self, choices: &mut Choices, place: &str) {
        self.step = CloneStep::Folder;
        choices.zone = Zone::Page;
        self.folder.open(choices, place);
    }

    fn choose_entry(&mut self, shared: &mut Shared, number: usize) {
        let entry = &self.folder.entries[number];
        if entry.is_folder {
            let name = entry.name.clone();
            self.folder.enter(&mut shared.choices, &name);
        } else if !self.for_target {
            self.source = format!("{}/{}", self.folder.path, entry.name);
            self.show_targets(shared);
        }
    }

    fn name_image(&mut self, choices: &mut Choices) {
        let suggested = self.targets.output.find("suggest");
        self.image_name.set(suggested.map_or("disk.img", |name| name.field(1)));
        self.step = CloneStep::Name;
        choices.to_top();
    }

    fn choose_name(&mut self, shared: &mut Shared) {
        let name = self.image_name.get();
        if name.is_empty() || name.contains('/') {
            let details = "Write a name without a slash, for example disk.img.";
            shared.ask("The name cannot be used", details, None);
            return;
        }
        let has_end = name.len() > 4 && name.ends_with(".img");
        let end = if has_end { "" } else { ".img" };
        self.target = format!("{}/{name}{end}", self.folder.path);
        self.plan_anew(shared);
    }

    fn ask_to_run(&mut self, shared: &mut Shared) {
        let Some(lost) = self.planning.output.find("lost") else {
            return;
        };
        let (details, yes) = match lost.field(1) {
            "" => ("The source is only read.", "Write"),
            everything => (everything, "Overwrite"),
        };
        shared.ask(lost.field(2), details, Some((yes, act(Action::Run))));
    }

    fn run(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        let agreed = self.planning.output.find("agree");
        let (Some(module), Some(agreed)) = (shared.module_of(Self::KIND), agreed) else {
            return;
        };
        let mut arguments = vec![self.source.as_str(), self.target.as_str(), agreed.field(1)];
        arguments.extend(self.chosen_options());
        shared.modules.start(module, &arguments);
    }

    fn toggle(&mut self, option: usize) {
        if !self.planning.running {
            self.options[option] = !self.options[option];
            self.show_plan();
        }
    }

    fn ask_to_stop(&mut self, shared: &mut Shared) {
        self.asks_to_stop = true;
        let details = "What is on the target then is not complete and cannot be used.";
        shared.ask("Stop cloning?", details, Some(("Stop", act(Action::Stop))));
    }

    fn stop(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        self.asks_to_stop = false;
        if let Some(module) = shared.module_of(Self::KIND) {
            shared.modules.stop(module);
        }
    }

    fn start_again(&mut self, shared: &mut Shared) {
        self.seen_run = module_of(shared).map_or(0, |module| module.run);
        shared.choices.to_top();
        self.show_sources();
    }

    fn describe_sources(&self, choices: &mut Choices, layout: &crate::Clone) {
        let mut lines = disks(&self.sources, choices, |disk| act(Action::ChooseSource(disk)));
        lines.push(line(
            choices,
            "Image file",
            "a raw image on a disk or a network share",
            Tone::Mute,
            act(Action::ShowPlaces { for_target: false }),
        ));
        update(&self.lists.lines, lines);
        layout.set_error("".into());
        layout.set_waiting(if self.sources.running { "Looking for disks" } else { "" }.into());
        update(&self.lists.notes, notes(&self.sources.output, "note", Tone::Warn));
    }

    fn describe_targets(&self, choices: &mut Choices, layout: &crate::Clone) {
        let mut lines = disks(&self.targets, choices, |disk| act(Action::ChooseTarget(disk)));
        if self.source.starts_with("/dev/") {
            lines.push(line(
                choices,
                "Image file",
                "a new file on a USB disk or a network share",
                Tone::Mute,
                act(Action::ShowPlaces { for_target: true }),
            ));
        }
        update(&self.lists.lines, lines);
        layout.set_error("".into());
        layout.set_waiting(if self.targets.running { "Looking for disks" } else { "" }.into());
        update(&self.lists.notes, notes(&self.targets.output, "note", Tone::Faint));
    }

    fn describe_places(&self, shared: &mut Shared, layout: &crate::Clone) {
        let Shared { shares, choices, .. } = shared;
        let job = self.volumes_to_show();
        let error = self.opening.output.find("error");
        layout.set_error(error.map_or("", |error| error.field(1)).into());
        let mut lines = Vec::new();
        for (number, volume) in job.output.records.iter().enumerate() {
            if volume.is("volume") && volume.field(4) == "readable" {
                lines.push(line(
                    choices,
                    volume.field(2),
                    volume.field(3),
                    Tone::Mute,
                    act(Action::OpenVolume(number)),
                ));
            }
        }
        let choose_share = |number| act(Action::ChooseShare(number));
        lines.extend(shares.lines(choices, choose_share, act(Action::OpenShareForm)));
        update(&self.lists.lines, lines);
        let waiting = match (self.opening.running, job.running) {
            (true, _) => "Opening the volume",
            (false, true) => "Looking for volumes",
            (false, false) => "",
        };
        layout.set_waiting(waiting.into());
        update(&self.lists.notes, notes(&job.output, "note", Tone::Faint));
    }

    fn describe_name(&self, choices: &mut Choices, layout: &crate::Clone) {
        layout.set_name_index(choices.add_field(Zone::Page, &self.image_name));
        choices.add(Zone::Page, Some(act(Action::ChooseName)));
        layout.set_name(self.image_name.get().into());
    }

    fn option(&self, choices: &mut Choices, option: usize, on: bool, words: &str, more: &str) -> OptionEntry {
        OptionEntry {
            index: choices.add(Zone::Page, Some(act(Action::Toggle(option)))),
            on,
            words: words.into(),
            more: more.into(),
        }
    }

    fn describe_plan(&self, choices: &mut Choices, layout: &crate::Clone) {
        let output = &self.planning.output;
        let error = output.find("error");
        let can_start = error.is_none() && output.find("agree").is_some();
        layout.set_plans(self.planning.running);
        layout.set_has_plan(!self.planning.running && can_start);
        if self.planning.running {
            layout.set_heading("Plan".into());
            layout.set_below("Looking at both disks".into());
            return;
        }
        if !can_start {
            let reason = "The disks could not be looked at. Nothing was changed.";
            layout.set_heading("This does not work".into());
            layout.set_below(error.map_or(reason, |error| error.field(1)).into());
            return;
        }
        layout.set_heading("Plan".into());
        layout.set_below("".into());
        update(&self.lists.lost, notes(output, "lost", Tone::Warn));
        update(&self.lists.displays, displays::of(output, false, 0, choices));
        update(&self.lists.steps, steps(output, "do", true));
        let mut options = Vec::new();
        if let Some(grow) = output.find("grow") {
            let whole_target = !self.options[KEEP_SIZE];
            options.push(self.option(choices, KEEP_SIZE, whole_target, grow.field(1), grow.field(2)));
        }
        let (check, everything) = (self.options[CHECK], self.options[EVERYTHING]);
        options.push(self.option(choices, CHECK, check, "Compare afterwards", "reads both once more"));
        let longer = "also the unused ones; takes longer";
        options.push(self.option(choices, EVERYTHING, everything, "Copy every sector", longer));
        update(&self.lists.options, options);
        let mut told = notes(output, "warning", Tone::Warn);
        told.extend(notes(output, "note", Tone::Faint));
        update(&self.lists.notes, told);
        layout.set_button_index(choices.add(Zone::Page, Some(act(Action::AskToRun))));
    }

    fn describe_part(&self, output: &Output, layout: &crate::Clone) {
        let now = output.find("step").map_or("Starting", |step| step.field(1));
        let is_final = output.find("final").is_some();
        layout.set_heading(now.into());
        match (output.find("total"), output.find("done")) {
            (Some(all), Some(done)) if !is_final => {
                layout.set_below(amounts(all, done).into());
                layout.set_has_progress(true);
                layout.set_part((number(done, 1) / number(all, 1).max(1.0)) as f32);
                layout.set_unreadable(unreadable(done).into());
            }
            _ => {
                let below = if is_final {
                    "This part cannot be stopped."
                } else {
                    "The source is only read."
                };
                layout.set_below(below.into());
            }
        }
    }

    fn describe_end(&self, output: &Output, layout: &crate::Clone) {
        if let Some(ready) = output.find("ready") {
            layout.set_heading(ready.field(1).into());
            layout.set_below("".into());
            return;
        }
        let heading = match output.find("incomplete") {
            Some(_) => "The clone is not complete",
            None => "Nothing was cloned",
        };
        let reason = output
            .find("error")
            .map_or("It ended in the middle. Start it again.", |error| error.field(1));
        layout.set_heading(heading.into());
        layout.set_below(reason.into());
    }

    fn describe_run(&self, run: &Run, choices: &mut Choices, layout: &crate::Clone) {
        let output = &run.output;
        layout.set_runs(run.running);
        layout.set_has_progress(false);
        layout.set_unreadable("".into());
        if run.running {
            self.describe_part(output, layout);
        } else {
            self.describe_end(output, layout);
        }
        update(&self.lists.steps, steps(output, "step", false));
        update(&self.lists.bad, bad_places(output));
        let mut told = notes(output, "incomplete", Tone::Bad);
        told.extend(notes(output, "warning", Tone::Warn));
        told.extend(notes(output, "note", Tone::Mute));
        update(&self.lists.notes, told);
        let button = match (run.running, output.find("final")) {
            (false, _) => Some(("Done", Action::StartAgain)),
            (true, None) => Some(("Stop", Action::AskToStop)),
            (true, Some(_)) => None,
        };
        layout.set_button(button.map_or("", |(words, _)| words).into());
        if let Some((_, action)) = button {
            layout.set_button_index(choices.add(Zone::Page, Some(act(action))));
        }
    }

    fn describe_step(&self, shared: &mut Shared, window: &InterfaceWindow, layout: &crate::Clone) {
        match self.step {
            CloneStep::Source => self.describe_sources(&mut shared.choices, layout),
            CloneStep::Target => self.describe_targets(&mut shared.choices, layout),
            CloneStep::Places => self.describe_places(shared, layout),
            CloneStep::Share => shared.shares.describe_form(&mut shared.choices, window),
            CloneStep::Folder => {
                let choose = |number| act(Action::ChooseEntry(number));
                self.folder
                    .describe(&mut shared.choices, window, |_| Tick::None, choose);
            }
            CloneStep::Name => self.describe_name(&mut shared.choices, layout),
            CloneStep::Plan => self.describe_plan(&mut shared.choices, layout),
        }
    }

    fn title<'a>(&'a self, words: &'a str) -> &'a str {
        let below_top = self.folder.path_below_top();
        match self.step {
            CloneStep::Source => "",
            CloneStep::Folder if !below_top.is_empty() => below_top,
            _ => words,
        }
    }
}

impl ModulePage for Clone {
    type Action = Action;
    const KIND: &'static str = "clone";

    fn new(window: &InterfaceWindow) -> Clone {
        let lists = Lists {
            lines: Rc::default(),
            notes: Rc::default(),
            lost: Rc::default(),
            displays: Rc::default(),
            steps: Rc::default(),
            options: Rc::default(),
            bad: Rc::default(),
        };
        let layout = window.global::<crate::Clone>();
        layout.set_lines(ModelRc::from(lists.lines.clone()));
        layout.set_notes(ModelRc::from(lists.notes.clone()));
        layout.set_lost(ModelRc::from(lists.lost.clone()));
        layout.set_displays(ModelRc::from(lists.displays.clone()));
        layout.set_steps(ModelRc::from(lists.steps.clone()));
        layout.set_options(ModelRc::from(lists.options.clone()));
        layout.set_bad(ModelRc::from(lists.bad.clone()));
        Clone {
            step: CloneStep::Source,
            for_target: false,
            sources: Job::default(),
            targets: Job::default(),
            volumes: Job::default(),
            opening: Job::default(),
            planning: Job::default(),
            folder: Folder::new(window),
            source: String::new(),
            target: String::new(),
            image_name: Text::with_room(NAME_ROOM),
            options: [false; 3],
            seen_run: 0,
            asks_to_stop: false,
            shown: false,
            lists,
        }
    }

    fn open(&mut self, shared: &mut Shared) {
        if self.step == CloneStep::Source && !self.shows_run(shared) {
            self.show_sources();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Clone>();
        let Some(number) = shared.module_of(Self::KIND) else {
            return;
        };
        let shows_run = self.shows_run(shared);
        let Shared { modules, choices, .. } = shared;
        let module = &modules.list[number];
        let words = module.words.clone();
        layout.set_title(module.title.as_str().into());
        layout.set_shows_run(shows_run);
        layout.set_step(self.step);
        layout.set_for_target(self.for_target);
        if shows_run {
            let run = if module.now.running { &module.now } else { &module.last };
            self.describe_run(run, choices, &layout);
            shared.describe_header(window, &words, None, None);
            return;
        }
        self.describe_step(shared, window, &layout);
        let back = (self.step != CloneStep::Source).then_some(act(Action::GoBack));
        let puts_here = self.step == CloneStep::Folder && self.for_target;
        let button = puts_here.then_some(("Put it here", true, act(Action::NameImage)));
        shared.describe_header(window, self.title(&words), back, button);
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ChooseSource(number) => {
                self.source = self.sources.output.records[number].field(1).to_string();
                self.show_targets(shared);
            }
            Action::ChooseTarget(number) => {
                self.target = self.targets.output.records[number].field(1).to_string();
                self.plan_anew(shared);
            }
            Action::ShowPlaces { for_target } => self.show_places(shared, for_target),
            Action::OpenVolume(number) => {
                let device = self.volumes_to_show().output.records[number].field(1);
                let opening = Job::start(&["rescue-files", "open", device]);
                self.opening = opening;
            }
            Action::ChooseShare(number) => {
                let place = shared.shares.list.output.records[number].field(2).to_string();
                self.show_folder(&mut shared.choices, &place);
            }
            Action::OpenShareForm => {
                self.step = CloneStep::Share;
                shared.shares.begin_form(&mut shared.choices);
            }
            Action::ChooseEntry(number) => self.choose_entry(shared, number),
            Action::NameImage => self.name_image(&mut shared.choices),
            Action::ChooseName => self.choose_name(shared),
            Action::Toggle(option) => self.toggle(option),
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::AskToStop => self.ask_to_stop(shared),
            Action::Stop => self.stop(shared),
            Action::StartAgain => self.start_again(shared),
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.shows_run(shared) || self.step == CloneStep::Source {
            return false;
        }
        if self.step == CloneStep::Folder && self.folder.leave(&mut shared.choices) {
            return true;
        }
        let place = if self.step == CloneStep::Plan {
            &self.target
        } else {
            &self.source
        };
        let is_image = !place.starts_with("/dev/");
        shared.choices.to_top();
        match (self.step, is_image) {
            (CloneStep::Plan, false) => self.show_targets(shared),
            (CloneStep::Plan, true) => self.step = CloneStep::Name,
            (CloneStep::Name, _) => self.step = CloneStep::Folder,
            (CloneStep::Folder | CloneStep::Share, _) => self.show_places(shared, self.for_target),
            (CloneStep::Places, _) if self.for_target => self.show_targets(shared),
            (CloneStep::Target, true) => self.show_places(shared, false),
            (CloneStep::Places | CloneStep::Target | CloneStep::Source, _) => self.show_sources(),
        }
        true
    }

    fn take_key(&mut self, _shared: &mut Shared, _key: Key) -> bool {
        false
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
        let runs = module_of(shared).is_some_and(|module| module.now.running);
        if self.asks_to_stop && !runs {
            self.asks_to_stop = false;
            shared.close_dialog();
        }
        let shows_run = self.shows_run(shared);
        if shows_run && !self.shown && shared.is_on(Page::Clone) {
            shared.choices.to_top();
        }
        self.shown = shows_run;
        let place = self.opening.output.find("place");
        let place = place.map(|place| place.field(1).to_string());
        if let (CloneStep::Places, false, Some(place)) = (self.step, self.opening.running, place) {
            self.show_folder(&mut shared.choices, &place);
            self.opening = Job::default();
        }
        self.folder.jobs_ended(&mut shared.choices);
        if self.step == CloneStep::Share && shared.shares.has_opened() {
            self.show_places(shared, self.for_target);
        }
    }

    fn disks_changed(&mut self, shared: &mut Shared) {
        if self.shows_run(shared) {
            return;
        }
        match self.step {
            CloneStep::Source if !self.sources.output.is_empty() => self.sources.repeat(&["rescue-clone", "sources"]),
            CloneStep::Target => self.targets.repeat(&["rescue-clone", "targets", &self.source]),
            CloneStep::Places if !self.for_target => self.show_places(shared, false),
            _ => {}
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![
            &mut self.sources,
            &mut self.targets,
            &mut self.volumes,
            &mut self.opening,
            &mut self.planning,
            &mut self.folder.listing,
        ]
    }
}

use super::places::{Entry, Folder, line, printable, size_words};
use super::shared::{ModulePage, Shared, update};
use super::{Action as AnyAction, Page};
use crate::choices::Choices;
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::platform::keys::Key;
use crate::{FilesStep, InterfaceWindow, Line, SkippedFile, Tick, Tone, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::rc::Rc;

const TICK_BOX_REACH: f32 = 44.0;
const MOST_OF_A_PATH_IN_THE_TITLE: usize = 170;
const MOST_OF_A_NAME_IN_THE_TITLE: usize = 60;
const WHERE_VOLUMES_ARE_OPENED: &str = "/run/rescue/";
const SMALLEST_PART_FOR_A_GUESS: f64 = 0.01;
const SECONDS_BEFORE_A_GUESS: f64 = 5.0;
const SECONDS_TOLD_IN_MINUTES: f64 = 5400.0;

#[derive(Clone, Copy)]
pub enum Action {
    OpenVolume(usize),
    ChooseEntry(usize),
    ShowTargets,
    ChooseTarget(usize),
    ChooseShare(usize),
    OpenShareForm,
    Copy,
    AskToStop,
    Stop,
    StartAgain,
    ChooseOtherTarget,
    GoBack,
}

pub struct Files {
    step: FilesStep,
    volumes: Job,
    opening: Job,
    targets: Job,
    folder: Folder,
    chosen_volume: usize,
    source: String,
    target: String,
    ticked: Vec<String>,
    asks_to_stop: bool,
    seen_run: u32,
    showed_copy: bool,
    lines: Rc<VecModel<Line>>,
    locked: Rc<VecModel<SharedString>>,
    skipped: Rc<VecModel<SkippedFile>>,
}

fn module(shared: &Shared) -> Option<&Module> {
    shared.module_of(Files::KIND).map(|number| &shared.modules.list[number])
}

fn run_of(module: &Module) -> &Run {
    if module.now.running { &module.now } else { &module.last }
}

fn bytes_of(record: Option<&Record>) -> f64 {
    record.map_or(0.0, |record| record.field(1).parse().unwrap_or(0.0))
}

fn path_in_volume(full: &str) -> &str {
    let inner = full
        .strip_prefix(WHERE_VOLUMES_ARE_OPENED)
        .and_then(|below| below.find('/').map(|slash| &below[slash..]));
    inner.unwrap_or(full)
}

fn time_left(run: &Run, part: f64) -> String {
    let took = run.started.map_or(0.0, |started| started.elapsed().as_secs_f64());
    if part <= SMALLEST_PART_FOR_A_GUESS || took < SECONDS_BEFORE_A_GUESS {
        return String::new();
    }
    let left = took / part - took;
    if left < 0.0 {
        String::new()
    } else if left < 60.0 {
        ", less than a minute left".to_string()
    } else if left < SECONDS_TOLD_IN_MINUTES {
        format!(", about {:.0} minutes left", left / 60.0 + 0.5)
    } else {
        format!(", about {:.1} hours left", left / 3600.0)
    }
}

struct Progress {
    title: &'static str,
    below: String,
    part: f64,
}

fn progress_of(run: &Run) -> Progress {
    let (all, done) = (run.output.find("total"), run.output.find("done"));
    let (bytes, total) = (bytes_of(done), bytes_of(all));
    let part = if total > 0.0 { bytes / total } else { 0.0 };
    if run.output.find("writing").is_some() {
        Progress {
            title: "Saving",
            below: "The last files go to the target. Keep it plugged in.".to_string(),
            part: 1.0,
        }
    } else if all.is_none() {
        Progress {
            title: "Counting the files",
            below: "Large folders take a while.".to_string(),
            part,
        }
    } else {
        let (now, end) = (size_words(bytes, 1000.0), size_words(total, 1000.0));
        Progress {
            title: "Copying",
            below: format!("{now} of {end}{}", time_left(run, part)),
            part,
        }
    }
}

fn result_of(output: &Output) -> (String, String) {
    let stopped = output.find("stopped");
    let end = output.find("finished").or(stopped);
    match (output.find("error"), end) {
        (Some(error), _) => ("The copy did not finish".to_string(), error.field(1).to_string()),
        (None, None) => (
            "The copy did not finish".to_string(),
            "It ended in the middle. Copy the files again.".to_string(),
        ),
        (None, Some(end)) if end.field(1) == "0" => {
            let why = if stopped.is_some() {
                "The copy was stopped before the first file was finished."
            } else {
                "None of the files could be read."
            };
            ("Nothing was copied".to_string(), why.to_string())
        }
        (None, Some(end)) => {
            let count = end.field(1);
            let place = output.find("folder");
            let on_a_share = place.is_some_and(|place| !place.field(2).starts_with("/dev/"));
            let words = format!("{count} file{} copied", if count == "1" { "" } else { "s" });
            let below = format!(
                "{}They are in the folder \u{201c}{}\u{201d}{}.",
                if stopped.is_some() {
                    "The copy was stopped. "
                } else {
                    ""
                },
                place.map_or("", |place| place.field(1)),
                if on_a_share {
                    " on the share"
                } else {
                    ". You can unplug the disk now"
                },
            );
            (words, below)
        }
    }
}

fn skipped_of(output: &Output) -> Vec<SkippedFile> {
    let skipped = output.records.iter().filter(|record| record.is("skipped"));
    skipped
        .map(|file| SkippedFile {
            path: printable(path_in_volume(file.field(1))).into(),
            reason: file.field(2).into(),
        })
        .collect()
}

impl Files {
    fn shows_copy(&self, shared: &Shared) -> bool {
        module(shared).is_some_and(|module| {
            let ended_unseen = !module.last.output.is_empty() || module.last.failed;
            module.now.running || (module.run != self.seen_run && ended_unseen)
        })
    }

    fn look_for_volumes(&mut self) {
        self.step = FilesStep::Volumes;
        self.volumes = Job::start(&["rescue-files", "volumes"]);
    }

    fn show_targets(&mut self, shared: &mut Shared) {
        self.step = FilesStep::Targets;
        shared.choices.to_top();
        self.targets = Job::start(&["rescue-files", "targets", &self.source]);
        shared.shares.look();
    }

    fn path_of(&self, entry: &Entry) -> String {
        format!("{}/{}", self.folder.path, entry.name)
    }

    fn tick_covering(&self, path: &str) -> Option<usize> {
        let covers = |ticked: &String| {
            path.strip_prefix(ticked.as_str())
                .is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
        };
        self.ticked.iter().position(covers)
    }

    fn tick_of(&self, entry: &Entry) -> Tick {
        let path = self.path_of(entry);
        match self.tick_covering(&path) {
            None => Tick::Off,
            Some(tick) if self.ticked[tick] == path => Tick::On,
            Some(_) => Tick::OnAbove,
        }
    }

    fn toggle(&mut self, number: usize) {
        let path = self.path_of(&self.folder.entries[number]);
        match self.tick_covering(&path) {
            Some(tick) if self.ticked[tick] == path => {
                self.ticked.swap_remove(tick);
            }
            Some(_) => {}
            None => {
                let inside = format!("{path}/");
                for tick in (0..self.ticked.len()).rev() {
                    if self.ticked[tick].starts_with(&inside) {
                        self.ticked.swap_remove(tick);
                    }
                }
                self.ticked.push(path);
            }
        }
    }

    fn ask_to_copy(&mut self, shared: &mut Shared, target: &str, name: &str) {
        self.target = target.to_string();
        let details = "Everything goes into a new folder there, \u{201c}Rescued files\u{201d}. What is already on it stays as it is.";
        let copy = AnyAction::Files(Action::Copy);
        shared.ask(&format!("Copy to {name}?"), details, Some(("Copy", copy)));
    }

    fn copy(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        let mut arguments = vec![self.source.as_str(), self.target.as_str()];
        arguments.extend(self.ticked.iter().map(String::as_str));
        if let Some(module) = shared.module_of(Self::KIND) {
            shared.modules.start(module, &arguments);
        }
    }

    fn ask_to_stop(&mut self, shared: &mut Shared) {
        self.asks_to_stop = true;
        let stop = AnyAction::Files(Action::Stop);
        shared.ask(
            "Stop copying?",
            "What has been copied stays on the target.",
            Some(("Stop", stop)),
        );
    }

    fn stop(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        self.asks_to_stop = false;
        if let Some(module) = shared.module_of(Self::KIND) {
            shared.modules.stop(module);
        }
    }

    fn see_the_end(&mut self, shared: &Shared) {
        self.seen_run = module(shared).map_or(0, |module| module.run);
    }

    fn start_again(&mut self, shared: &mut Shared) {
        self.see_the_end(shared);
        self.ticked.clear();
        shared.choices.view.scroll = 0.0;
        self.look_for_volumes();
    }

    fn describe_copy(&mut self, choices: &mut Choices, layout: &crate::Files, module: &Module) {
        let run = run_of(module);
        layout.set_copy_runs(run.running);
        layout.set_view_top(choices.view.top);
        layout.set_view_bottom(choices.view.bottom);
        update(&self.skipped, skipped_of(&run.output));
        if run.running {
            let progress = progress_of(run);
            let done = run.output.find("done");
            layout.set_title(progress.title.into());
            layout.set_about(progress.below.into());
            layout.set_part(progress.part as f32);
            let file = done.map_or("", |done| path_in_volume(done.field(3)));
            layout.set_file(printable(file).into());
            layout.set_first_button(choices.add(Zone::Page, Some(AnyAction::Files(Action::AskToStop))));
            return;
        }
        let (title, below) = result_of(&run.output);
        layout.set_title(title.into());
        layout.set_about(below.into());
        let again = run.output.find("error").is_some() && !self.ticked.is_empty();
        let first = if again {
            Action::ChooseOtherTarget
        } else {
            Action::StartAgain
        };
        layout.set_first_button(choices.add(Zone::Page, Some(AnyAction::Files(first))));
        layout.set_offers_other_target(again);
        if again {
            choices.add(Zone::Page, Some(AnyAction::Files(Action::StartAgain)));
        }
    }

    fn describe_volumes(&mut self, shared: &mut Shared, layout: &crate::Files) {
        let open = |number| AnyAction::Files(Action::OpenVolume(number));
        let volumes = || {
            self.volumes
                .output
                .records
                .iter()
                .enumerate()
                .filter(|(_, volume)| volume.is("volume"))
        };
        let mut lines = Vec::new();
        layout.set_error(
            self.opening
                .output
                .find("error")
                .map_or("", |error| error.field(1))
                .into(),
        );
        if self.opening.running {
            layout.set_error("".into());
            layout.set_note("Opening the volume".into());
            update(&self.lines, lines);
            update(&self.locked, Vec::new());
            return;
        }
        for (number, volume) in volumes().filter(|(_, volume)| volume.field(4) == "readable") {
            lines.push(line(
                &mut shared.choices,
                volume.field(2),
                volume.field(3),
                Tone::Mute,
                open(number),
            ));
        }
        let note = match (self.volumes.running, lines.is_empty()) {
            (true, _) => "Looking for volumes",
            (false, true) => "No volume can be read here.",
            (false, false) => "",
        };
        layout.set_note(note.into());
        update(&self.lines, lines);
        let locked = volumes().filter(|(_, volume)| volume.field(4) == "locked");
        update(&self.locked, locked.map(|(_, volume)| volume.field(2).into()).collect());
    }

    fn describe_targets(&mut self, shared: &mut Shared) {
        let choose = |number| AnyAction::Files(Action::ChooseTarget(number));
        let mut lines = Vec::new();
        for (number, target) in self
            .targets
            .output
            .records
            .iter()
            .enumerate()
            .filter(|(_, target)| target.is("volume"))
        {
            lines.push(line(
                &mut shared.choices,
                target.field(2),
                target.field(3),
                Tone::Mute,
                choose(number),
            ));
        }
        let Shared { shares, choices, .. } = shared;
        let choose_share = |number| AnyAction::Files(Action::ChooseShare(number));
        lines.extend(shares.lines(choices, choose_share, AnyAction::Files(Action::OpenShareForm)));
        update(&self.lines, lines);
    }

    fn title(&self, words: &str) -> String {
        match self.step {
            FilesStep::Volumes => String::new(),
            FilesStep::Browse => {
                let volume = self
                    .volumes
                    .output
                    .records
                    .get(self.chosen_volume)
                    .map_or("", |volume| volume.field(2));
                let path: Vec<char> = self.folder.path_below_top().chars().collect();
                let shown = path.len().saturating_sub(MOST_OF_A_PATH_IN_THE_TITLE);
                volume
                    .chars()
                    .take(MOST_OF_A_NAME_IN_THE_TITLE)
                    .chain(path[shown..].iter().copied())
                    .collect()
            }
            FilesStep::Targets | FilesStep::Share => words.to_string(),
        }
    }
}

impl ModulePage for Files {
    type Action = Action;
    const KIND: &'static str = "files";

    fn new(window: &InterfaceWindow) -> Files {
        let files = Files {
            step: FilesStep::Volumes,
            volumes: Job::default(),
            opening: Job::default(),
            targets: Job::default(),
            folder: Folder::new(window),
            chosen_volume: 0,
            source: String::new(),
            target: String::new(),
            ticked: Vec::new(),
            asks_to_stop: false,
            seen_run: 0,
            showed_copy: false,
            lines: Rc::default(),
            locked: Rc::default(),
            skipped: Rc::default(),
        };
        let layout = window.global::<crate::Files>();
        layout.set_lines(ModelRc::from(files.lines.clone()));
        layout.set_locked(ModelRc::from(files.locked.clone()));
        layout.set_skipped(ModelRc::from(files.skipped.clone()));
        files
    }

    fn open(&mut self, shared: &mut Shared) {
        if self.step == FilesStep::Volumes && !self.shows_copy(shared) {
            self.look_for_volumes();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Files>();
        let shows_copy = self.shows_copy(shared);
        let Shared { modules, choices, .. } = shared;
        let module = modules.list.iter().find(|module| module.kind == Self::KIND);
        let words = module.map_or(String::new(), |module| module.words.clone());
        layout.set_shows_copy(shows_copy);
        if let (true, Some(module)) = (shows_copy, module) {
            self.describe_copy(choices, &layout, module);
            shared.describe_header(window, &words, None, None);
            return;
        }
        layout.set_title(module.map_or("", |module| &module.title).into());
        layout.set_about(module.map_or("", |module| &module.about).into());
        layout.set_step(self.step);
        match self.step {
            FilesStep::Volumes => self.describe_volumes(shared, &layout),
            FilesStep::Browse => {
                let entry = |number| AnyAction::Files(Action::ChooseEntry(number));
                self.folder
                    .describe(&mut shared.choices, window, |entry| self.tick_of(entry), entry);
            }
            FilesStep::Targets => self.describe_targets(shared),
            FilesStep::Share => shared.shares.describe_form(&mut shared.choices, window),
        }
        let back = (self.step != FilesStep::Volumes).then_some(AnyAction::Files(Action::GoBack));
        let copy = format!("Copy {}", self.ticked.len());
        let wants_copy = self.step == FilesStep::Browse && !self.ticked.is_empty();
        let button = wants_copy.then_some((copy.as_str(), true, AnyAction::Files(Action::ShowTargets)));
        shared.describe_header(window, &self.title(&words), back, button);
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::OpenVolume(number) => {
                self.source = self.volumes.output.records[number].field(1).to_string();
                self.chosen_volume = number;
                self.opening = Job::start(&["rescue-files", "open", &self.source]);
            }
            Action::ChooseEntry(number) => {
                let on_the_box = shared.choices.clicked_at.is_some_and(|at| at < TICK_BOX_REACH);
                let entry = &self.folder.entries[number];
                if !entry.is_folder || on_the_box {
                    self.toggle(number);
                } else {
                    let name = entry.name.clone();
                    self.folder.enter(&mut shared.choices, &name);
                }
            }
            Action::ShowTargets => self.show_targets(shared),
            Action::ChooseTarget(number) => {
                let target = &self.targets.output.records[number];
                let (device, name) = (target.field(1).to_string(), target.field(2).to_string());
                self.ask_to_copy(shared, &device, &name);
            }
            Action::ChooseShare(number) => {
                let address = shared.shares.list.output.records[number].field(1).to_string();
                self.ask_to_copy(shared, &address, &address);
            }
            Action::OpenShareForm => {
                self.step = FilesStep::Share;
                shared.shares.begin_form(&mut shared.choices);
            }
            Action::Copy => self.copy(shared),
            Action::AskToStop => self.ask_to_stop(shared),
            Action::Stop => self.stop(shared),
            Action::StartAgain => self.start_again(shared),
            Action::ChooseOtherTarget => {
                self.see_the_end(shared);
                self.show_targets(shared);
            }
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        shared.choices.to_top();
        if self.shows_copy(shared) {
            return false;
        }
        match self.step {
            FilesStep::Volumes => return false,
            FilesStep::Browse => {
                if !self.folder.leave(&mut shared.choices) {
                    self.ticked.clear();
                    self.look_for_volumes();
                }
            }
            FilesStep::Targets => self.step = FilesStep::Browse,
            FilesStep::Share => self.show_targets(shared),
        }
        true
    }

    fn take_key(&mut self, shared: &mut Shared, key: Key) -> bool {
        let chosen = shared.choices.chosen();
        let on_an_entry = shared.choices.zone == Zone::Page && chosen < self.folder.entries.len();
        let browses = self.step == FilesStep::Browse && !self.shows_copy(shared);
        if !browses || key != Key::Space || !on_an_entry {
            return false;
        }
        self.toggle(chosen);
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
        let shows_copy = self.shows_copy(shared);
        if self.asks_to_stop && !module(shared).is_some_and(|module| module.now.running) {
            self.asks_to_stop = false;
            shared.close_dialog();
        }
        if shows_copy && !self.showed_copy && shared.is_on(Page::Files) {
            shared.choices.to_top();
        }
        self.showed_copy = shows_copy;
        let place = self
            .opening
            .output
            .find("place")
            .map(|place| place.field(1).to_string());
        if let (false, Some(place)) = (self.opening.running, place) {
            self.ticked.clear();
            self.step = FilesStep::Browse;
            self.folder.open(&mut shared.choices, &place);
            self.opening = Job::default();
        }
        self.folder.jobs_ended(&mut shared.choices);
        if self.step == FilesStep::Share && shared.shares.has_opened() {
            self.show_targets(shared);
        }
    }

    fn disks_changed(&mut self, shared: &mut Shared) {
        if self.shows_copy(shared) {
            return;
        }
        if self.step == FilesStep::Volumes && !self.volumes.output.is_empty() {
            self.volumes.repeat(&["rescue-files", "volumes"]);
        } else if self.step == FilesStep::Targets {
            self.targets.repeat(&["rescue-files", "targets", &self.source]);
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![
            &mut self.volumes,
            &mut self.opening,
            &mut self.targets,
            &mut self.folder.listing,
        ]
    }
}

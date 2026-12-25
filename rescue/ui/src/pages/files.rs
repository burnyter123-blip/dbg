use super::Action as AnyAction;
use super::places::{Entry, Folder, line};
use super::shared::{ModulePage, Shared, update};
use crate::jobs::Job;
use crate::platform::keys::Key;
use crate::{FilesStep, InterfaceWindow, Line, Tick, Tone, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::rc::Rc;

const TICK_BOX_REACH: f32 = 44.0;
const MOST_OF_A_PATH_IN_THE_TITLE: usize = 170;
const MOST_OF_A_NAME_IN_THE_TITLE: usize = 60;

#[derive(Clone, Copy)]
pub enum Action {
    OpenVolume(usize),
    ChooseEntry(usize),
    ShowTargets,
    ChooseTarget(usize),
    ChooseShare(usize),
    OpenShareForm,
    Copy,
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
    lines: Rc<VecModel<Line>>,
    locked: Rc<VecModel<SharedString>>,
}

impl Files {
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
                self.ticked.retain(|ticked| !ticked.starts_with(&inside));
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
            lines: Rc::default(),
            locked: Rc::default(),
        };
        window
            .global::<crate::Files>()
            .set_lines(ModelRc::from(files.lines.clone()));
        window
            .global::<crate::Files>()
            .set_locked(ModelRc::from(files.locked.clone()));
        files
    }

    fn open(&mut self, _shared: &mut Shared) {
        if self.step == FilesStep::Volumes {
            self.look_for_volumes();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Files>();
        let module = shared.module_of(Self::KIND).map(|number| &shared.modules.list[number]);
        let words = module.map_or(String::new(), |module| module.words.clone());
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
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        shared.choices.to_top();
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
        if self.step != FilesStep::Browse || key != Key::Space || !on_an_entry {
            return false;
        }
        self.toggle(chosen);
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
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
        if self.step == FilesStep::Volumes && !self.volumes.output.is_empty() {
            self.look_for_volumes();
        } else if self.step == FilesStep::Targets {
            self.show_targets(shared);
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

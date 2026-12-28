use super::Action as AnyAction;
use super::places::{Folder, files_words, printable, size_words, time_left_words};
use super::shared::{ModulePage, Shared};
use super::sheet::Sheet;
use crate::jobs::{Job, Output};
use crate::modules::{Module, Run};
use crate::{SkippedFile, Tone};

const MOST_OF_A_PATH_IN_THE_TITLE: usize = 170;
const MOST_OF_A_NAME_IN_THE_TITLE: usize = 60;
const WHERE_VOLUMES_ARE_OPENED: &str = "/run/rescue/";
const SMALLEST_PART_FOR_A_GUESS: f64 = 0.01;
const SECONDS_BEFORE_A_GUESS: f64 = 5.0;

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
    StartAgain,
    ChooseOtherTarget,
}

#[derive(Clone, Copy, Default, PartialEq)]
enum Step {
    #[default]
    Volumes,
    Browse,
    Targets,
    Share,
}

#[derive(Default)]
pub struct Files {
    step: Step,
    volumes: Job,
    opening: Job,
    targets: Job,
    folder: Folder,
    volume_name: String,
    source: String,
    target: String,
}

fn path_in_volume(full: &str) -> &str {
    let inner = full
        .strip_prefix(WHERE_VOLUMES_ARE_OPENED)
        .and_then(|below| below.find('/').map(|slash| &below[slash..]));
    inner.unwrap_or(full)
}

pub fn time_left(run: &Run, part: f64) -> String {
    let took = run.started.map_or(0.0, |started| started.elapsed().as_secs_f64());
    if part <= SMALLEST_PART_FOR_A_GUESS || took < SECONDS_BEFORE_A_GUESS || part > 1.0 {
        String::new()
    } else {
        time_left_words(took / part - took)
    }
}

pub fn describe_saving(sheet: &mut Sheet, run: &Run, title: &str) {
    let number = |kind| run.output.find(kind).map_or(0.0, |record| record.number(1));
    let (now, all) = (number("done"), number("total"));
    let part = if all > 0.0 { now / all } else { 0.0 };
    if run.output.has("writing") {
        sheet.heading("Saving", "Keep the target plugged in.");
        sheet.bar(1.0);
    } else {
        let (now, all) = (size_words(now, 1000.0), size_words(all, 1000.0));
        sheet.heading(title, format!("{now} of {all}{}", time_left(run, part)));
        sheet.bar(part);
    }
}

pub fn where_it_is(output: &Output) -> String {
    let place = output.find("folder");
    let on_a_share = place.is_some_and(|place| !place.field(2).starts_with("/dev/"));
    format!(
        "in the folder \u{201c}{}\u{201d}{}",
        place.map_or("", |place| place.field(1)),
        if on_a_share { " on the share." } else { ". You can unplug the disk now." }
    )
}

fn result_of(output: &Output) -> (String, String) {
    let stopped = output.has("stopped");
    match (output.text("error"), output.text("finished").or(output.text("stopped"))) {
        (Some(error), _) => ("The copy did not finish".to_string(), error.to_string()),
        (None, None) => (
            "The copy did not finish".to_string(),
            "It ended early. Copy the files again.".to_string(),
        ),
        (None, Some("0")) => {
            let why = if stopped { "The copy was stopped." } else { "None of the files could be read." };
            ("Nothing was copied".to_string(), why.to_string())
        }
        (None, Some(count)) => {
            let stopped = if stopped { "The copy was stopped. " } else { "" };
            (
                format!("{} copied", files_words(count)),
                format!("{stopped}They are {}", where_it_is(output)),
            )
        }
    }
}

pub fn skipped_of(output: &Output) -> Vec<SkippedFile> {
    let skipped = output.all("skipped").map(|file| SkippedFile {
        path: printable(path_in_volume(file.field(1))).into(),
        reason: file.field(2).into(),
    });
    skipped.collect()
}

impl Files {
    fn open_volume(&mut self, device: String, name: String) {
        self.opening = Job::start(&["rescue-files", "open", &device]);
        self.source = device;
        self.volume_name = name;
    }

    pub fn show_volume(&mut self, shared: &mut Shared, (device, name): (String, String)) {
        shared.see_the_end();
        self.look_for_volumes();
        self.open_volume(device, name);
    }

    fn look_for_volumes(&mut self) {
        self.folder.ticked.clear();
        self.step = Step::Volumes;
        self.volumes = Job::start(&["rescue-files", "volumes"]);
    }

    fn show_targets(&mut self, shared: &mut Shared) {
        self.step = Step::Targets;
        shared.choices.to_top();
        self.targets = Job::start(&["rescue-files", "targets", &self.source]);
        shared.shares.look();
    }

    fn ask_to_copy(&mut self, shared: &mut Shared, target: String, name: &str) {
        self.target = target;
        let details = "The files go into a new folder, \u{201c}Rescued files\u{201d}.";
        shared.ask(&format!("Copy to {name}?"), details, Some(("Copy", Action::Copy.into())));
    }

    fn describe_volumes(&self, sheet: &mut Sheet, module: &Module) {
        sheet.first_step(&module.title, &module.about);
        if self.opening.running {
            sheet.text("Opening the volume", Tone::Faint);
            return;
        }
        if let Some(error) = self.opening.output.text("error") {
            sheet.text(error, Tone::Bad);
            sheet.space(12.0);
        }
        let in_state = |state| {
            let volumes = self.volumes.output.numbered("volume");
            volumes.filter(move |(_, volume)| volume.field(4) == state)
        };
        sheet.lines(in_state("readable"), Action::OpenVolume);
        if self.volumes.running {
            sheet.text("Looking for volumes", Tone::Faint);
        } else if in_state("readable").next().is_none() {
            sheet.text("No volume can be read here.", Tone::Faint);
        }
        for (_, volume) in in_state("locked") {
            sheet.space(8.0);
            sheet.fact(volume.field(2), "locked", Tone::Faint);
        }
    }

    fn browser_title(&self) -> String {
        let path: Vec<char> = self.folder.path_below_top().chars().collect();
        let shown = path.len().saturating_sub(MOST_OF_A_PATH_IN_THE_TITLE);
        let name = self.volume_name.chars().take(MOST_OF_A_NAME_IN_THE_TITLE);
        name.chain(path[shown..].iter().copied()).collect()
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::OpenVolume(number) => {
                let volume = &self.volumes.output.records[number];
                let (device, name) = (volume.field(1).to_string(), volume.field(2).to_string());
                self.open_volume(device, name);
            }
            Action::ChooseEntry(number) => self.folder.tick_or_enter(&mut shared.choices, number),
            Action::ShowTargets => self.show_targets(shared),
            Action::ChooseTarget(number) => {
                let target = &self.targets.output.records[number];
                let (device, name) = (target.field(1).to_string(), target.field(2).to_string());
                self.ask_to_copy(shared, device, &name);
            }
            Action::ChooseShare(number) => {
                let address = shared.shares.list.output.records[number].field(1).to_string();
                self.ask_to_copy(shared, address.clone(), &address);
            }
            Action::OpenShareForm => {
                self.step = Step::Share;
                shared.shares.begin_form(&mut shared.choices);
            }
            Action::Copy => {
                let mut arguments = vec![self.source.as_str(), self.target.as_str()];
                arguments.extend(self.folder.ticked.iter().map(String::as_str));
                shared.start(&arguments);
            }
            Action::AskToStop => shared.ask_to_stop("Stop copying?", "Copied files stay on the target."),
            Action::StartAgain => {
                shared.see_the_end();
                shared.choices.view.scroll = 0.0;
                self.look_for_volumes();
            }
            Action::ChooseOtherTarget => {
                shared.see_the_end();
                self.show_targets(shared);
            }
        }
    }
}

impl ModulePage for Files {
    fn open(&mut self, _shared: &mut Shared, shows_run: bool) {
        if self.step == Step::Volumes && !shows_run {
            self.look_for_volumes();
        }
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        match self.step {
            Step::Volumes => self.describe_volumes(sheet, module),
            Step::Browse => {
                sheet.title = self.browser_title();
                let count = self.folder.ticked.len();
                sheet.button = (count > 0).then(|| (format!("Copy {count}"), true, Action::ShowTargets.into()));
                sheet.top = Folder::TOP;
                sheet.small("Enter opens, Space ticks, Tab goes to the button.");
                sheet.space(10.0);
                self.folder.describe(sheet, true, Action::ChooseEntry);
            }
            Step::Targets => {
                sheet.heading("Where to?", "Plug in a USB disk or open a network share.");
                sheet.lines(self.targets.output.numbered("volume"), Action::ChooseTarget);
                sheet.share_lines(Action::ChooseShare, Action::OpenShareForm);
            }
            Step::Share => sheet.shares.describe_form(sheet),
        }
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        if run.running {
            if output.has("total") || output.has("writing") {
                describe_saving(sheet, run, "Copying");
            } else {
                sheet.heading("Counting the files", "");
                sheet.bar(0.0);
            }
            sheet.space(12.0);
            sheet.file(printable(output.find("done").map_or("", |done| path_in_volume(done.field(3)))));
            sheet.space(14.0);
            sheet.button("Stop", false, Action::AskToStop);
            sheet.space(4.0);
        } else {
            let (title, below) = result_of(output);
            sheet.heading(title, below);
            if output.has("error") && !self.folder.ticked.is_empty() {
                let other_target = ("Other target", Action::ChooseOtherTarget);
                sheet.buttons(true, other_target, ("Cancel", Action::StartAgain));
            } else {
                sheet.button("Done", true, Action::StartAgain);
            }
        }
        sheet.left_out(skipped_of(output));
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.step == Step::Volumes {
            return false;
        }
        shared.choices.to_top();
        match self.step {
            Step::Browse if self.folder.leave(&mut shared.choices) => {}
            Step::Targets => self.step = Step::Browse,
            Step::Share => self.show_targets(shared),
            Step::Volumes | Step::Browse => self.look_for_volumes(),
        }
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared, _appears: bool) {
        if let (false, Some(place)) = (self.opening.running, self.opening.output.text("place")) {
            self.step = Step::Browse;
            self.folder.open(&mut shared.choices, place);
            self.opening = Job::default();
        }
        self.folder.jobs_ended(&mut shared.choices);
        if self.step == Step::Share && shared.shares.has_opened() {
            self.show_targets(shared);
        }
    }

    fn disks_changed(&mut self, _shared: &mut Shared) {
        if self.step == Step::Volumes && !self.volumes.output.is_empty() {
            self.volumes.repeat(&["rescue-files", "volumes"]);
        } else if self.step == Step::Targets {
            self.targets.repeat(&["rescue-files", "targets", &self.source]);
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.volumes, &mut self.opening, &mut self.targets, &mut self.folder.listing]
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Files(action)
    }
}

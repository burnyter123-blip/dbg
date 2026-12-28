use super::Action as AnyAction;
use super::places::{Folder, size_words, time_left_words};
use super::shared::{ModulePage, Shared};
use super::sheet::Sheet;
use super::displays;
use crate::choices::{Choices, Text};
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::{Tone, Zone};

const NAME_ROOM: usize = 200;
const OPTION_WORDS: [&str; 3] = ["everything", "check", "keep-size"];
const EVERYTHING: usize = 0;
const CHECK: usize = 1;
const KEEP_SIZE: usize = 2;
const BINARY: f64 = 1024.0;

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
    StartAgain,
}

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Source,
    Target,
    Places,
    Share,
    Folder,
    Name,
    Plan,
}

pub struct Clone {
    step: Step,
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
}

pub fn describe_amounts(sheet: &mut Sheet, heading: &str, all: &Record, done: &Record) {
    let words = |bytes| size_words(bytes, BINARY);
    let mut below = format!("{} of {}", words(done.number(1)), words(all.number(1)));
    if done.number(2) > 0.0 {
        below += &format!(", {} per second", words(done.number(2)));
        if !done.field(3).is_empty() {
            below += &time_left_words(done.number(3));
        }
    }
    sheet.heading(heading, below);
    sheet.bar(done.number(1) / all.number(1).max(1.0));
    sheet.space(18.0);
}

pub fn describe_unreadable(sheet: &mut Sheet, output: &Output, what: &str) {
    let bytes = output.find("done").map_or(0.0, |done| done.number(4));
    if bytes > 0.0 {
        sheet.text(format!("{} could not be {what} so far.", size_words(bytes, BINARY)), Tone::Warn);
        sheet.space(6.0);
    }
}

fn describe_waiting(sheet: &mut Sheet, waiting: &str) {
    if !waiting.is_empty() {
        sheet.space(8.0);
        sheet.text(waiting, Tone::Faint);
    }
}

fn describe_end(sheet: &mut Sheet, output: &Output) {
    if let Some(ready) = output.text("ready") {
        sheet.heading(ready, "");
        return;
    }
    let heading = if output.has("incomplete") { "The clone is not complete" } else { "Nothing was cloned" };
    sheet.heading(heading, output.text("error").unwrap_or("It ended early. Start it again."));
}

fn is_disk(place: &str) -> bool {
    place.starts_with("/dev/")
}

impl Clone {
    pub fn new() -> Clone {
        Clone {
            step: Step::Source,
            for_target: false,
            sources: Job::default(),
            targets: Job::default(),
            volumes: Job::default(),
            opening: Job::default(),
            planning: Job::default(),
            folder: Folder::default(),
            source: String::new(),
            target: String::new(),
            image_name: Text::with_room(NAME_ROOM),
            options: [false; 3],
        }
    }

    fn show_sources(&mut self) {
        self.step = Step::Source;
        self.sources = Job::start(&["rescue-clone", "sources"]);
    }

    fn show_targets(&mut self, shared: &mut Shared) {
        self.step = Step::Target;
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
        self.step = Step::Plan;
        self.planning = planning;
    }

    fn plan_anew(&mut self, shared: &mut Shared, target: String) {
        self.target = target;
        self.options = [false; 3];
        shared.choices.to_top();
        self.show_plan();
    }

    fn show_places(&mut self, shared: &mut Shared, for_target: bool) {
        self.for_target = for_target;
        self.step = Step::Places;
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
        self.step = Step::Folder;
        choices.zone = Zone::Page;
        self.folder.open(choices, place);
    }

    fn choose_entry(&mut self, shared: &mut Shared, number: usize) {
        let entry = &self.folder.entries[number];
        if entry.is_folder {
            self.folder.enter(&mut shared.choices, number);
        } else if !self.for_target {
            self.source = self.folder.path_of(entry);
            self.show_targets(shared);
        }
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
        self.plan_anew(shared, format!("{}/{name}{end}", self.folder.path));
    }

    fn ask_to_run(&self, shared: &mut Shared) {
        let Some(lost) = self.planning.output.find("lost") else {
            return;
        };
        let (details, yes) = match lost.field(1) {
            "" => ("The source is only read.", "Write"),
            everything => (everything, "Overwrite"),
        };
        shared.ask(lost.field(2), details, Some((yes, Action::Run.into())));
    }

    fn run(&self, shared: &mut Shared) {
        shared.close_dialog();
        if let Some(agreed) = self.planning.output.text("agree") {
            let mut arguments = vec![self.source.as_str(), self.target.as_str(), agreed];
            arguments.extend(self.chosen_options());
            shared.start(&arguments);
        }
    }

    fn describe_disks(&self, sheet: &mut Sheet, disks: &Job, image: Option<&str>, notes: Tone) {
        let choose = if self.step == Step::Source { Action::ChooseSource } else { Action::ChooseTarget };
        sheet.lines(disks.output.numbered("disk"), choose);
        if let Some(place) = image {
            let for_target = self.step == Step::Target;
            sheet.line("Image file", place, Tone::Mute, Action::ShowPlaces { for_target });
        }
        describe_waiting(sheet, if disks.running { "Looking for disks" } else { "" });
        sheet.space(14.0);
        sheet.notes(&disks.output, "note", notes);
    }

    fn describe_places(&self, sheet: &mut Sheet) {
        let job = self.volumes_to_show();
        let heading = if self.for_target { "Where to put the image?" } else { "Where is the image?" };
        sheet.heading(heading, "");
        if let Some(error) = self.opening.output.text("error") {
            sheet.text(error, Tone::Bad);
            sheet.space(12.0);
        }
        let readable = job.output.numbered("volume").filter(|(_, volume)| volume.field(4) == "readable");
        sheet.lines(readable, Action::OpenVolume);
        sheet.share_lines(Action::ChooseShare, Action::OpenShareForm);
        let waiting = match (self.opening.running, job.running) {
            (true, _) => "Opening the volume",
            (false, true) => "Looking for volumes",
            (false, false) => "",
        };
        describe_waiting(sheet, waiting);
        if self.for_target {
            sheet.space(14.0);
            sheet.notes(&job.output, "note", Tone::Faint);
        }
    }

    fn describe_folder(&self, sheet: &mut Sheet) {
        let below_top = self.folder.path_below_top();
        if !below_top.is_empty() {
            sheet.title = below_top.to_string();
        }
        sheet.button = self.for_target.then(|| ("Put it here".to_string(), true, Action::NameImage.into()));
        sheet.top = Folder::TOP;
        let help = "Open the folder, then press Tab for the button.";
        sheet.small(if self.for_target { help } else { "Choose the image." });
        sheet.space(10.0);
        self.folder.describe(sheet, false, Action::ChooseEntry);
    }

    fn describe_plan(&self, sheet: &mut Sheet) {
        let output = &self.planning.output;
        if self.planning.running {
            sheet.heading("Plan", "Looking at both disks");
            return;
        }
        if output.has("error") || !output.has("agree") {
            let reason = output.text("error").unwrap_or("The disks could not be read.");
            sheet.heading("This does not work", reason);
            return;
        }
        sheet.heading("Plan", "");
        sheet.notes(output, "lost", Tone::Warn);
        sheet.space(14.0);
        displays::describe(sheet, output, false, 0);
        sheet.space(18.0);
        sheet.plan_steps(output, "do");
        sheet.space(4.0);
        if let Some(grow) = output.find("grow") {
            let whole_target = !self.options[KEEP_SIZE];
            sheet.option(whole_target, grow.field(1), grow.field(2), Action::Toggle(KEEP_SIZE));
        }
        let (check, everything) = (self.options[CHECK], self.options[EVERYTHING]);
        sheet.option(check, "Compare afterwards", "reads both disks again", Action::Toggle(CHECK));
        sheet.option(everything, "Copy every sector", "takes longer", Action::Toggle(EVERYTHING));
        sheet.space(12.0);
        sheet.notes(output, "warning", Tone::Warn);
        sheet.notes(output, "note", Tone::Faint);
        sheet.space(14.0);
        sheet.button("Clone", true, Action::AskToRun);
        sheet.space(6.0);
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ChooseSource(number) => {
                self.source = self.sources.output.records[number].field(1).to_string();
                self.show_targets(shared);
            }
            Action::ChooseTarget(number) => {
                let target = self.targets.output.records[number].field(1).to_string();
                self.plan_anew(shared, target);
            }
            Action::ShowPlaces { for_target } => self.show_places(shared, for_target),
            Action::OpenVolume(number) => {
                let device = self.volumes_to_show().output.records[number].field(1);
                self.opening = Job::start(&["rescue-files", "open", device]);
            }
            Action::ChooseShare(number) => {
                let place = shared.shares.list.output.records[number].field(2);
                self.show_folder(&mut shared.choices, place);
            }
            Action::OpenShareForm => {
                self.step = Step::Share;
                shared.shares.begin_form(&mut shared.choices);
            }
            Action::ChooseEntry(number) => self.choose_entry(shared, number),
            Action::NameImage => {
                self.image_name.set(self.targets.output.text("suggest").unwrap_or("disk.img"));
                self.step = Step::Name;
                shared.choices.to_top();
            }
            Action::ChooseName => self.choose_name(shared),
            Action::Toggle(option) => {
                if !self.planning.running {
                    self.options[option] = !self.options[option];
                    self.show_plan();
                }
            }
            Action::AskToRun => self.ask_to_run(shared),
            Action::Run => self.run(shared),
            Action::AskToStop => shared.ask_to_stop("Stop cloning?", "The target cannot be used then."),
            Action::StartAgain => {
                shared.see_the_end();
                shared.choices.to_top();
                self.show_sources();
            }
        }
    }
}

impl ModulePage for Clone {
    fn open(&mut self, _shared: &mut Shared, shows_run: bool) {
        if self.step == Step::Source && !shows_run {
            self.show_sources();
        }
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        match self.step {
            Step::Source => {
                sheet.first_step(&module.title, "What should be copied?");
                let place = Some("on a disk or a network share");
                self.describe_disks(sheet, &self.sources, place, Tone::Warn);
            }
            Step::Target => {
                sheet.heading("Where to?", "Plug in the target disk. Everything on it is overwritten.");
                let place = is_disk(&self.source).then_some("on a USB disk or a network share");
                self.describe_disks(sheet, &self.targets, place, Tone::Faint);
            }
            Step::Places => self.describe_places(sheet),
            Step::Share => sheet.shares.describe_form(sheet),
            Step::Folder => self.describe_folder(sheet),
            Step::Name => {
                sheet.heading("Name of the image", "");
                sheet.field("Name", &self.image_name);
                sheet.space(18.0);
                sheet.button("Continue", true, Action::ChooseName);
                sheet.move_beside_the_names();
            }
            Step::Plan => self.describe_plan(sheet),
        }
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        if run.running {
            let heading = output.text("step").unwrap_or("Starting");
            match (output.find("total"), output.find("done")) {
                _ if !run.can_stop() => sheet.heading(heading, "This part cannot be stopped."),
                (Some(all), Some(done)) => {
                    describe_amounts(sheet, heading, all, done);
                    describe_unreadable(sheet, output, "read");
                }
                _ => sheet.heading(heading, ""),
            }
            sheet.space(6.0);
        } else {
            describe_end(sheet, output);
        }
        sheet.run_steps(output);
        sheet.space(8.0);
        for bad in output.all("bad") {
            let places = if bad.field(2) == "1" { "place" } else { "places" };
            let bytes = size_words(bad.number(3), BINARY);
            sheet.fact(bad.field(1), format!("{bytes} in {} {places}", bad.field(2)), Tone::Warn);
        }
        sheet.notes(output, "incomplete", Tone::Bad);
        sheet.notes(output, "warning", Tone::Warn);
        sheet.notes(output, "note", Tone::Mute);
        sheet.space(14.0);
        if !run.running {
            sheet.button("Done", true, Action::StartAgain);
        } else if run.can_stop() {
            sheet.button("Stop", false, Action::AskToStop);
        } else {
            sheet.space(34.0);
        }
        sheet.space(2.0);
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if self.step == Step::Source {
            return false;
        }
        if self.step == Step::Folder && self.folder.leave(&mut shared.choices) {
            return true;
        }
        shared.choices.to_top();
        match self.step {
            Step::Plan if is_disk(&self.target) => self.show_targets(shared),
            Step::Plan => self.step = Step::Name,
            Step::Name => self.step = Step::Folder,
            Step::Folder | Step::Share => self.show_places(shared, self.for_target),
            Step::Places if self.for_target => self.show_targets(shared),
            Step::Target if !is_disk(&self.source) => self.show_places(shared, false),
            Step::Places | Step::Target | Step::Source => self.show_sources(),
        }
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared, _appears: bool) {
        let place = self.opening.output.text("place").map(str::to_string);
        if let (Step::Places, false, Some(place)) = (self.step, self.opening.running, place) {
            self.show_folder(&mut shared.choices, &place);
            self.opening = Job::default();
        }
        self.folder.jobs_ended(&mut shared.choices);
        if self.step == Step::Share && shared.shares.has_opened() {
            self.show_places(shared, self.for_target);
        }
    }

    fn disks_changed(&mut self, shared: &mut Shared) {
        match self.step {
            Step::Source if !self.sources.output.is_empty() => self.sources.repeat(&["rescue-clone", "sources"]),
            Step::Target => self.targets.repeat(&["rescue-clone", "targets", &self.source]),
            Step::Places if !self.for_target => self.show_places(shared, false),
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

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Clone(action)
    }
}

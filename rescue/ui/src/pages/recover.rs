use super::Action as AnyAction;
use super::files::{describe_saving, skipped_of, time_left, where_it_is};
use super::places::{Deleted, Folder, files_words, printable};
use super::shared::{ModulePage, Shared, update};
use super::sheet::Sheet;
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::{DisplayKind, Listing, Tone};
use slint::{ComponentHandle, SharedString};

const KIND: &str = "recover";
const EVERY_KIND: &str = "all";
const TICKED_AT_FIRST: [&str; 3] = ["pictures", "documents", "videos"];
const LEAST_NAME: f32 = 180.0;
const ENDED_IN_THE_MIDDLE: &str = "It ended early. Try it again.";
const DONE: (&str, Action) = ("Done", Action::StartAgain);
const BY_CONTENT: (&str, Action) = ("Search by content", Action::SearchByContent);

#[derive(Clone, Copy, PartialEq)]
pub enum Way {
    Deleted,
    Lost,
    Content,
}

impl Way {
    fn word(self) -> &'static str {
        match self {
            Way::Deleted => "deleted",
            Way::Lost => "lost",
            Way::Content => "content",
        }
    }
}

#[derive(Clone, Copy)]
pub enum Action {
    ChooseWay(Way),
    ChooseSource(usize),
    ChooseKind(usize),
    ToggleKind(usize),
    ChooseEntry(usize),
    ShowTargets,
    ChooseTarget(usize),
    ChooseShare(usize),
    OpenShareForm,
    Save,
    AskToStop,
    SearchByContent,
    SearchDeeper,
    ShowLost(usize),
    ShowPlan,
    PutBack,
    Undo,
    BackToTheList,
    ChooseOtherTarget,
    StartAgain,
}

#[derive(Clone, Copy, PartialEq)]
enum Stage {
    Ways,
    Sources,
    Browse,
    Kinds,
    Targets,
    Share,
    Lost,
    Plan,
}

pub struct Recover {
    stage: Stage,
    way: Way,
    kinds: Job,
    sources: Job,
    targets: Job,
    planning: Job,
    folder: Folder,
    filter: usize,
    chosen_kinds: Vec<String>,
    source: String,
    source_name: String,
    target: String,
    lost: Option<Record>,
    was_running: bool,
}

fn mode_of(output: &Output) -> &str {
    output.text("mode").unwrap_or("")
}

fn percent_of(output: &Output) -> Option<f64> {
    output.text("progress")?.parse().ok()
}

fn describe_buttons(sheet: &mut Sheet, first_is_main: bool, first: (&str, Action), second: (&str, Action)) {
    sheet.space(20.0);
    sheet.buttons(first_is_main, first, second);
}

fn describe_button(sheet: &mut Sheet, main: bool, (words, action): (&str, Action)) {
    sheet.space(20.0);
    sheet.button(words, main, action);
}

fn describe_stop(sheet: &mut Sheet) {
    describe_button(sheet, false, ("Stop", Action::AskToStop));
}

fn describe_part(sheet: &mut Sheet, part: f64) {
    sheet.bar(part);
    sheet.space(18.0);
}

fn describe_problem(sheet: &mut Sheet, problem: Option<&str>) {
    if let Some(problem) = problem {
        sheet.text(problem, Tone::Warn);
        sheet.space(12.0);
    }
}

fn describe_waiting(sheet: &mut Sheet, waiting: &str) {
    if !waiting.is_empty() {
        sheet.space(4.0);
        sheet.text(waiting, Tone::Faint);
    }
}

fn describe_failure(sheet: &mut Sheet, heading: &str, output: &Output) {
    sheet.heading(heading, output.text("error").unwrap_or(ENDED_IN_THE_MIDDLE));
}

fn describe_deleted(sheet: &mut Sheet, run: &Run) {
    let output = &run.output;
    if run.running {
        let name = output.find("mode").map_or("", |mode| mode.field(3));
        sheet.heading("Looking for deleted files", format!("On {name}. This takes some minutes."));
        describe_waiting(sheet, output.find("progress").map_or("", |progress| progress.field(2)));
        describe_stop(sheet);
    } else if let Some(unnamed) = output.text("unnamed") {
        sheet.heading("The names are gone", unnamed);
        describe_buttons(sheet, true, BY_CONTENT, DONE);
    } else if let Some(found) = output.find("found") {
        let below = match found.field(2) {
            "0" => "A search by content may still find some.".to_string(),
            gone => format!(
                "The content of {} is overwritten or erased. A search by content may still find others.",
                files_words(gone)
            ),
        };
        sheet.heading("Nothing to recover here", below);
        describe_buttons(sheet, true, BY_CONTENT, DONE);
    } else {
        if output.has("stopped") {
            sheet.heading("The search was stopped", "Nothing was changed.");
        } else {
            describe_failure(sheet, "The search did not finish", output);
        }
        describe_button(sheet, true, DONE);
    }
}

fn describe_saved(sheet: &mut Sheet, output: &Output) {
    let stopped = if output.has("stopped") { "It was stopped. " } else { "" };
    let count = output.text("finished").or(output.text("stopped"));
    match (output.text("error"), count) {
        (Some(_), _) | (None, None) => describe_failure(sheet, "The files were not all saved", output),
        (None, Some("0")) => sheet.heading("Nothing was saved", "None of the files could be read."),
        (None, Some(count)) => {
            let below = format!("{stopped}Look {}", where_it_is(output));
            sheet.heading(format!("{} saved", files_words(count)), below);
        }
    }
    let partly = output.text("partly").map(files_words);
    let partly = partly.map(|files| format!("{files} had been partly overwritten and may not open."));
    describe_problem(sheet, partly.as_deref());
    if output.has("error") {
        describe_buttons(sheet, true, ("Other target", Action::ChooseOtherTarget), DONE);
    } else if count.is_some() {
        describe_buttons(sheet, true, DONE, ("Back to the list", Action::BackToTheList));
    } else {
        describe_button(sheet, true, DONE);
    }
}

fn describe_save(sheet: &mut Sheet, run: &Run) {
    let output = &run.output;
    if run.running {
        describe_saving(sheet, run, "Saving");
        sheet.space(18.0);
        let file = output.find("done").map_or("", |done| done.field(3));
        if !file.is_empty() {
            sheet.file(printable(file));
            sheet.space(4.0);
        }
        describe_stop(sheet);
    } else {
        describe_saved(sheet, output);
    }
    sheet.left_out(skipped_of(output));
}

fn describe_table(sheet: &mut Sheet, run: &Run) {
    let output = &run.output;
    let undoes = mode_of(output) == "undo";
    let ready = output.text("ready");
    match (run.running, ready, undoes) {
        (true, _, false) => sheet.heading("Putting it back", "Do not switch off the PC now."),
        (true, _, true) => sheet.heading("Undoing it", "Do not switch off the PC now."),
        (false, Some(_), true) => sheet.heading("Undone", ""),
        (false, Some(name), false) => {
            let below = "If something is wrong with it, undo it before you restart.";
            sheet.heading(format!("\u{201c}{name}\u{201d} is back"), below);
        }
        (false, None, _) => describe_failure(sheet, "It did not work", output),
    }
    sheet.run_steps(output);
    if !run.running && ready.is_some() && !undoes {
        describe_buttons(sheet, true, DONE, ("Undo", Action::Undo));
    } else if !run.running {
        describe_button(sheet, true, DONE);
    }
}

fn describe_lost(sheet: &mut Sheet, run: &Run) {
    let output = &run.output;
    let (disk, depth) = output.find("mode").map_or(("", ""), |mode| (mode.field(3), mode.field(4)));
    if run.running {
        let part = percent_of(output).unwrap_or(0.0) / 100.0;
        sheet.heading("Looking for lost volumes", format!("On {disk}{}", time_left(run, part)));
        describe_part(sheet, part);
        describe_stop(sheet);
        return;
    }
    let count = output.all("lost").count();
    let is_deep = depth == "deep";
    let heading = match (output.has("error"), count) {
        (true, _) => "The search did not finish".to_string(),
        (false, 0) => "No lost volume was found".to_string(),
        (false, 1) => "1 lost volume found".to_string(),
        (false, count) => format!("{count} lost volumes found"),
    };
    let below = match output.text("error") {
        Some(error) => error.to_string(),
        None if output.has("stopped") => "The search was stopped early.".to_string(),
        None if count > 0 => format!("{disk} does not list them any more."),
        None if is_deep => "Search the disk by content to find single files.".to_string(),
        None => "A thorough search can take hours.".to_string(),
    };
    sheet.heading(heading, below);
    sheet.lines(output.numbered("lost"), Action::ShowLost);
    if output.has("unlisted") {
        sheet.space(10.0);
        sheet.small("This disk has no partition table.");
    }
    let deeper = ("Search more thoroughly", Action::SearchDeeper);
    match (is_deep, count) {
        (true, _) => describe_button(sheet, true, DONE),
        (false, 0) => describe_buttons(sheet, true, deeper, DONE),
        (false, _) => describe_buttons(sheet, false, DONE, deeper),
    }
}

impl Recover {
    pub fn new() -> Recover {
        Recover {
            stage: Stage::Ways,
            way: Way::Deleted,
            kinds: Job::default(),
            sources: Job::default(),
            targets: Job::default(),
            planning: Job::default(),
            folder: Folder::default(),
            filter: 0,
            chosen_kinds: TICKED_AT_FIRST.map(String::from).to_vec(),
            source: String::new(),
            source_name: String::new(),
            target: String::new(),
            lost: None,
            was_running: false,
        }
    }

    pub fn lost_volume(&self) -> Option<(String, String)> {
        let lost = self.lost.as_ref()?;
        Some((lost.field(1).to_string(), lost.field(2).to_string()))
    }

    fn describe_counts(&self, sheet: &mut Sheet, counts: &Record) {
        for number in (2..14).step_by(2) {
            let (kind, count) = (counts.field(number), counts.field(number + 1));
            if !kind.is_empty() && count != "0" {
                let known = self.kinds.output.records.iter().find(|known| known.field(1) == kind);
                sheet.fact(known.map_or("Other files", |known| known.field(2)), count, Tone::Ink);
            }
        }
    }

    fn describe_content(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        let is_ending = output.has("writing");
        let stopped = output.has("stopped");
        let percent = percent_of(output);
        let part = if is_ending { 1.0 } else { percent.unwrap_or(0.0) / 100.0 };
        let count = output.text("finished").or(output.text("stopped"));
        if run.running {
            let heading = match output.text("counts") {
                None | Some("0") => "Searching".to_string(),
                Some(found) => format!("{} found so far", files_words(found)),
            };
            let below = match percent {
                _ if is_ending => "Sorting them. Keep the target plugged in.".to_string(),
                Some(percent) => format!("{percent:.0}% searched{}", time_left(run, part)),
                None => "Preparing the search".to_string(),
            };
            sheet.heading(heading, below);
        } else if let (None, Some(count)) = (output.text("error"), count) {
            if count == "0" {
                sheet.heading("Nothing was found", if stopped { "The search was stopped early." } else { "" });
            } else {
                let stopped = if stopped { "The search was stopped. " } else { "" };
                let below = format!("{stopped}They are sorted by kind, {}", where_it_is(output));
                sheet.heading(format!("{} saved", files_words(count)), below);
            }
        } else {
            describe_failure(sheet, "The search did not finish", output);
        }
        describe_problem(sheet, output.text("warning"));
        if run.running {
            describe_part(sheet, part);
        }
        if let Some(counts) = output.find("counts") {
            self.describe_counts(sheet, counts);
        }
        sheet.small_notes(output, 10.0);
        if !run.running {
            describe_button(sheet, true, DONE);
        } else if !is_ending {
            describe_stop(sheet);
        }
    }

    fn describe_ways(&self, sheet: &mut Sheet, module: &Module) {
        sheet.first_step(&module.title, format!("{} What happened?", module.about));
        for (way, name, value) in [
            (Way::Deleted, "Files were deleted", "with their names and folders"),
            (Way::Lost, "A volume is missing", "or a disk seems to be empty"),
            (Way::Content, "Nothing else helped", "searches by content, without names"),
        ] {
            sheet.line(name, value, Tone::Mute, Action::ChooseWay(way));
        }
        sheet.space(10.0);
        sheet.small("Do not use the disk until its files are saved, or they can be overwritten.");
    }

    fn describe_sources(&self, sheet: &mut Sheet) {
        let output = &self.sources.output;
        let (heading, below) = match self.way {
            Way::Deleted => ("Where were they?", ""),
            Way::Lost => ("Which disk?", "A search takes minutes to an hour."),
            Way::Content => ("Where to search?", "A whole disk can take many hours."),
        };
        sheet.heading(heading, below);
        let sources = output.records.iter().enumerate();
        let sources = sources.filter(|(_, source)| source.is("volume") || source.is("disk"));
        let (locked, open): (Vec<_>, Vec<_>) =
            sources.partition(|(_, source)| source.field(4) == "locked" && self.way == Way::Deleted);
        for (number, source) in &open {
            let all_of = if source.is("disk") && self.way == Way::Content { "All of " } else { "" };
            let name = format!("{all_of}{}", source.field(2));
            sheet.line(&name, source.field(3), Tone::Mute, Action::ChooseSource(*number));
        }
        if open.is_empty() {
            let nothing = "There is nothing to search.";
            describe_waiting(sheet, if self.sources.running { "Looking for disks" } else { nothing });
        }
        for (_, source) in locked {
            let name = source.field(2);
            sheet.space(10.0);
            sheet.small(format!("{name} is locked. Open it with its key under “Reset password” first."));
        }
        sheet.small_notes(output, 10.0);
    }

    fn describe_kinds(&self, sheet: &mut Sheet) {
        sheet.heading("What are you looking for?", "The files come back without their names.");
        let everything = [(EVERY_KIND, "Everything", "also rare kinds")];
        let known = self.kinds.output.all("kind");
        let known = known.map(|kind| (kind.field(1), kind.field(2), kind.field(3)));
        for (number, (kind, words, more)) in known.chain(everything).enumerate() {
            let on = self.chosen_kinds.iter().any(|chosen| chosen == kind);
            sheet.option(on, words, more, Action::ToggleKind(number));
        }
        if !self.chosen_kinds.is_empty() {
            describe_button(sheet, true, ("Continue", Action::ShowTargets));
        }
    }

    fn describe_volume(&self, sheet: &mut Sheet, lost: &Record) {
        let (state, cannot_return) = (lost.field(4), lost.field(8));
        sheet.heading(lost.field(2), lost.field(3));
        if state == "readable" {
            sheet.line("Look at its files", "and copy them to another disk", Tone::Mute, AnyAction::LookAtLostFiles);
        } else if state == "damaged" {
            sheet.line("Search it by content", "its folders cannot be read", Tone::Mute, Action::SearchByContent);
        }
        if cannot_return.is_empty() {
            sheet.line("Put it back", "so that the PC lists it again", Tone::Mute, Action::ShowPlan);
        }
        if state == "locked" {
            sheet.space(10.0);
            sheet.small("Encrypted. Put it back, then open it with its key.");
        }
        if !cannot_return.is_empty() {
            sheet.space(10.0);
            sheet.small(cannot_return);
        }
    }

    fn describe_plan(&self, sheet: &mut Sheet, lost: &Record) {
        let plan = &self.planning.output;
        let heading = format!("Put \u{201c}{}\u{201d} back", lost.field(2));
        if self.planning.running {
            sheet.heading(heading, "Looking at the disk");
        } else if !plan.has("agree") {
            sheet.heading("It cannot be put back", plan.text("error").unwrap_or("It could not be read."));
        } else {
            sheet.heading(heading, "This writes to the disk.");
            describe_problem(sheet, plan.text("warning"));
            sheet.plan_steps(plan, "step");
            sheet.small_notes(plan, 10.0);
            describe_button(sheet, true, ("Put it back", Action::PutBack));
        }
    }

    fn describe_list(&self, sheet: &mut Sheet) {
        sheet.title = format!("{}{}", self.source_name, self.folder.path_below_top());
        if !self.folder.entries.is_empty() {
            let save = match self.folder.ticked.len() {
                0 => "Save all".to_string(),
                count => format!("Save {count}"),
            };
            sheet.button = Some((save, true, Action::ShowTargets.into()));
        }
        sheet.top = Folder::TOP;
        sheet.add_kind(DisplayKind::Filters);
        sheet.space(12.0);
        self.folder.describe(sheet, true, Action::ChooseEntry);
        let known = self.kinds.output.all("kind").map(|kind| kind.field(2));
        let filters: Vec<SharedString> = std::iter::once("All").chain(known).map(SharedString::from).collect();
        for number in 0..filters.len() {
            sheet.choices.add(crate::Zone::Page, Action::ChooseKind(number));
        }
        let listing = sheet.window.global::<Listing>();
        listing.set_filter(self.filter as i32);
        update(listing.get_filters(), filters, |filters| listing.set_filters(filters));
        sheet.space(14.0);
        sheet.small("Enter opens, Space ticks, Tab goes to the button.");
    }

    fn kind(&self, number: usize) -> &str {
        self.kinds.output.all("kind").nth(number).map_or(EVERY_KIND, |kind| kind.field(1))
    }

    fn take_source_of_the_run(&mut self, shared: &Shared) {
        if let Some(mode) = module_of(shared).and_then(|module| module.shown_run().output.find("mode")) {
            self.source = mode.field(2).to_string();
            self.source_name = mode.field(3).to_string();
        }
    }

    fn show(&mut self, shared: &mut Shared, stage: Stage) {
        self.stage = stage;
        shared.choices.to_top();
    }

    fn show_list(&mut self, shared: &mut Shared) {
        self.take_source_of_the_run(shared);
        shared.see_the_end();
        self.stage = Stage::Browse;
        self.way = Way::Deleted;
        self.list(shared, 0);
    }

    fn list(&mut self, shared: &mut Shared, filter: usize) {
        self.filter = filter;
        let kind = if filter == 0 { EVERY_KIND } else { self.kind(filter - 1) };
        self.folder.deleted = Some(Deleted {
            device: self.source.clone(),
            kind: kind.to_string(),
        });
        self.folder.open(&mut shared.choices, "");
    }

    fn open_finished_list(&mut self, shared: &mut Shared) {
        let run = module_of(shared).and_then(Module::unseen_run);
        let has_files = run.is_some_and(|run| {
            let found = run.output.text("found").is_some_and(|found| found != "0");
            !run.running && mode_of(&run.output) == "deleted" && found
        });
        if has_files {
            self.show_list(shared);
        }
    }

    fn choose_way(&mut self, shared: &mut Shared, way: Way) {
        self.way = way;
        self.show(shared, Stage::Sources);
        self.sources = Job::start(&["rescue-recover", "sources", way.word()]);
    }

    fn choose_source(&mut self, shared: &mut Shared, number: usize) {
        let source = &self.sources.output.records[number];
        self.source = source.field(1).to_string();
        self.source_name = source.field(2).to_string();
        if self.way == Way::Content {
            self.show(shared, Stage::Kinds);
        } else {
            shared.start(&[self.way.word(), &self.source]);
        }
    }

    fn search_by_content(&mut self, shared: &mut Shared) {
        if let Some((device, name)) = self.lost_volume() {
            (self.source, self.source_name) = (device, name);
            self.lost = None;
        } else {
            self.take_source_of_the_run(shared);
        }
        shared.see_the_end();
        self.way = Way::Content;
        self.show(shared, Stage::Kinds);
    }

    fn show_targets(&mut self, shared: &mut Shared) {
        self.show(shared, Stage::Targets);
        self.targets = Job::start(&["rescue-files", "targets", &self.source]);
        shared.shares.look();
    }

    fn ask_to_save(&mut self, shared: &mut Shared, target: String, name: &str) {
        self.target = target;
        let (hours, yes) = match self.way {
            Way::Content => (" The search can take hours.", "Search"),
            _ => ("", "Save"),
        };
        let details = format!("The files go into a new folder, \u{201c}Recovered files\u{201d}.{hours}");
        shared.ask(&format!("Save to {name}?"), &details, Some((yes, Action::Save.into())));
    }

    fn save(&self, shared: &mut Shared) {
        let mut arguments;
        if self.way == Way::Content {
            arguments = vec!["content", &self.source, &self.target];
            arguments.extend(self.chosen_kinds.iter().map(String::as_str));
        } else {
            let kind = self.folder.deleted.as_ref().map_or(EVERY_KIND, |deleted| &deleted.kind);
            arguments = vec!["save", &self.source, &self.target, kind];
            arguments.extend(self.folder.ticked.iter().map(|path| path.trim_start_matches('/')));
            if self.folder.ticked.is_empty() {
                arguments.push("");
            }
        }
        shared.start(&arguments);
    }

    fn ask_to_stop(&self, shared: &mut Shared) {
        let mode = module_of(shared).map_or("", |module| mode_of(&module.now.output));
        let (question, details) = match mode {
            "save" => ("Stop saving?", "Saved files stay on the target."),
            "content" => ("Stop searching?", "Found files stay on the target."),
            _ => ("Stop searching?", "A new search starts from the beginning."),
        };
        shared.ask_to_stop(question, details);
    }

    fn toggle_kind(&mut self, number: usize) {
        let kind = self.kind(number).to_string();
        if let Some(place) = self.chosen_kinds.iter().position(|chosen| *chosen == kind) {
            self.chosen_kinds.remove(place);
        } else {
            let excludes = |chosen: &String| kind == EVERY_KIND || chosen == EVERY_KIND;
            self.chosen_kinds.retain(|chosen| !excludes(chosen));
            self.chosen_kinds.push(kind);
        }
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ChooseWay(way) => self.choose_way(shared, way),
            Action::ChooseSource(number) => self.choose_source(shared, number),
            Action::ChooseKind(number) => self.list(shared, number),
            Action::ToggleKind(number) => self.toggle_kind(number),
            Action::ChooseEntry(number) => self.folder.tick_or_enter(&mut shared.choices, number),
            Action::ShowTargets => self.show_targets(shared),
            Action::ChooseTarget(number) => {
                let target = &self.targets.output.records[number];
                let (device, name) = (target.field(1).to_string(), target.field(2).to_string());
                self.ask_to_save(shared, device, &name);
            }
            Action::ChooseShare(number) => {
                let address = shared.shares.list.output.records[number].field(1).to_string();
                self.ask_to_save(shared, address.clone(), &address);
            }
            Action::OpenShareForm => {
                self.stage = Stage::Share;
                shared.shares.begin_form(&mut shared.choices);
            }
            Action::Save => self.save(shared),
            Action::AskToStop => self.ask_to_stop(shared),
            Action::SearchByContent => self.search_by_content(shared),
            Action::SearchDeeper => {
                self.take_source_of_the_run(shared);
                shared.start(&["lost", &self.source, "deep"]);
            }
            Action::ShowLost(number) => {
                self.lost = module_of(shared).map(|module| module.last.output.records[number].clone());
                self.show(shared, Stage::Lost);
            }
            Action::ShowPlan => {
                self.show(shared, Stage::Plan);
                if let Some(lost) = &self.lost {
                    let [disk, start, size] = place_of(lost);
                    self.planning = Job::start(&["rescue-recover", "plan", disk, start, size]);
                }
            }
            Action::PutBack => {
                if let (Some(lost), Some(agreed)) = (&self.lost, self.planning.output.text("agree")) {
                    let [disk, start, size] = place_of(lost);
                    shared.start(&["back", disk, start, size, agreed]);
                }
            }
            Action::Undo => {
                self.take_source_of_the_run(shared);
                shared.start(&["undo", &self.source]);
            }
            Action::BackToTheList => self.show_list(shared),
            Action::ChooseOtherTarget => {
                self.take_source_of_the_run(shared);
                shared.see_the_end();
                self.show_targets(shared);
            }
            Action::StartAgain => {
                shared.see_the_end();
                self.lost = None;
                self.show(shared, Stage::Ways);
            }
        }
    }
}

fn module_of(shared: &Shared) -> Option<&Module> {
    shared.modules.of_kind(KIND).map(|number| &shared.modules.list[number])
}

fn place_of(lost: &Record) -> [&str; 3] {
    [lost.field(5), lost.field(6), lost.field(7)]
}

impl ModulePage for Recover {
    fn shown_run<'a>(&self, module: &'a Module) -> Option<&'a Run> {
        let shows_lost = matches!(self.stage, Stage::Lost | Stage::Plan) && !module.now.running;
        module.unseen_run().filter(|_| !shows_lost)
    }

    fn open(&mut self, shared: &mut Shared, _shows_run: bool) {
        if self.kinds.output.is_empty() && !self.kinds.running {
            self.kinds = Job::start(&["rescue-recover", "kinds"]);
        }
        self.open_finished_list(shared);
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        sheet.least_name = LEAST_NAME;
        match (self.stage, &self.lost) {
            (Stage::Browse, _) => self.describe_list(sheet),
            (Stage::Share, _) => sheet.shares.describe_form(sheet),
            (Stage::Sources, _) => self.describe_sources(sheet),
            (Stage::Kinds, _) => self.describe_kinds(sheet),
            (Stage::Targets, _) => {
                sheet.heading("Where to save them?", "Plug in a USB disk or open a network share.");
                sheet.lines(self.targets.output.numbered("volume"), Action::ChooseTarget);
                sheet.share_lines(Action::ChooseShare, Action::OpenShareForm);
            }
            (Stage::Lost, Some(lost)) => self.describe_volume(sheet, lost),
            (Stage::Plan, Some(lost)) => self.describe_plan(sheet, lost),
            (Stage::Ways | Stage::Lost | Stage::Plan, _) => self.describe_ways(sheet, module),
        }
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        sheet.least_name = LEAST_NAME;
        match mode_of(&run.output) {
            "deleted" => describe_deleted(sheet, run),
            "save" => describe_save(sheet, run),
            "content" => self.describe_content(sheet, run),
            "lost" => describe_lost(sheet, run),
            "back" | "undo" => describe_table(sheet, run),
            _ if run.running => sheet.heading("Starting", ""),
            _ => {
                describe_failure(sheet, "It did not start", &run.output);
                describe_button(sheet, true, DONE);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        match self.stage {
            Stage::Ways => return false,
            Stage::Browse if self.folder.leave(&mut shared.choices) => {}
            Stage::Browse | Stage::Kinds => self.choose_way(shared, self.way),
            Stage::Share => self.show_targets(shared),
            Stage::Targets if self.way == Way::Content => self.show(shared, Stage::Kinds),
            Stage::Targets => self.show(shared, Stage::Browse),
            Stage::Sources | Stage::Lost => self.show(shared, Stage::Ways),
            Stage::Plan => self.show(shared, Stage::Lost),
        }
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared, _appears: bool) {
        let number = shared.modules.of_kind(KIND);
        let is_on = number.is_some_and(|number| shared.is_on(number));
        let is_running = module_of(shared).is_some_and(|module| module.now.running);
        if is_running && !self.was_running {
            if matches!(self.stage, Stage::Lost | Stage::Plan | Stage::Sources) {
                self.stage = Stage::Ways;
            }
            if is_on {
                shared.choices.to_top();
            }
        }
        self.was_running = is_running;
        if is_on {
            self.open_finished_list(shared);
        }
        self.folder.jobs_ended(&mut shared.choices);
        if self.stage == Stage::Share && shared.shares.has_opened() {
            self.show_targets(shared);
        }
    }

    fn disks_changed(&mut self, _shared: &mut Shared) {
        if self.stage == Stage::Sources {
            self.sources.repeat(&["rescue-recover", "sources", self.way.word()]);
        } else if self.stage == Stage::Targets {
            self.targets.repeat(&["rescue-files", "targets", &self.source]);
        }
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![
            &mut self.kinds,
            &mut self.sources,
            &mut self.targets,
            &mut self.planning,
            &mut self.folder.listing,
        ]
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Recover(action)
    }
}

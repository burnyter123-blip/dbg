use super::files::{bytes_of, run_of, skipped_of, time_left};
use super::places::{Deleted, Folder, Ticks, line, printable, size_words, steps};
use super::shared::{ModulePage, Shared, update};
use super::{Action as AnyAction, Page};
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::platform::keys::Key;
use crate::{InterfaceWindow, Line, OptionEntry, RecoverButton, RecoverCount, RecoverKind, SkippedFile, Tone, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::rc::Rc;

const TICK_BOX_REACH: f32 = 44.0;
const EVERY_KIND: &str = "all";
const TICKED_AT_FIRST: [&str; 3] = ["pictures", "documents", "videos"];

#[derive(Clone, Copy, PartialEq)]
pub enum Way {
    Deleted,
    Lost,
    Content,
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
    Stop,
    SearchByContent,
    SearchDeeper,
    ShowLost(usize),
    LookAtFiles,
    ShowPlan,
    PutBack,
    Undo,
    BackToTheList,
    ChooseOtherTarget,
    StartAgain,
    GoBack,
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

#[derive(Default)]
struct Sheet {
    heading: String,
    below: String,
    problem: String,
    lines: Vec<Line>,
    note: String,
    part: Option<f64>,
    file: String,
    counts: Vec<RecoverCount>,
    options: Vec<OptionEntry>,
    steps: Vec<crate::Step>,
    notes: Vec<SharedString>,
    buttons: Vec<(&'static str, Action)>,
    skipped: Vec<SkippedFile>,
}

impl Sheet {
    fn headed(heading: impl Into<String>, below: impl Into<String>) -> Sheet {
        Sheet {
            heading: heading.into(),
            below: below.into(),
            ..Sheet::default()
        }
    }

    fn with_buttons(self, buttons: &[(&'static str, Action)]) -> Sheet {
        Sheet {
            buttons: buttons.to_vec(),
            ..self
        }
    }
}

struct LostVolume {
    device: String,
    name: String,
    detail: String,
    state: String,
    disk: String,
    start: String,
    size: String,
    cannot_return: String,
}

impl LostVolume {
    fn new(record: &Record) -> LostVolume {
        let field = |number| record.field(number).to_string();
        LostVolume {
            device: field(1),
            name: field(2),
            detail: field(3),
            state: field(4),
            disk: field(5),
            start: field(6),
            size: field(7),
            cannot_return: field(8),
        }
    }
}

pub struct Recover {
    pub wanted_volume: Option<(String, String)>,
    stage: Stage,
    way: Way,
    kinds: Job,
    sources: Job,
    targets: Job,
    planning: Job,
    folder: Folder,
    ticked: Ticks,
    filter: usize,
    chosen_kinds: Vec<String>,
    source: String,
    source_name: String,
    target: String,
    lost: Option<LostVolume>,
    asks_to_stop: bool,
    seen_run: u32,
    showed_run: bool,
    filters: Rc<VecModel<RecoverKind>>,
    lines: Rc<VecModel<Line>>,
    counts: Rc<VecModel<RecoverCount>>,
    options: Rc<VecModel<OptionEntry>>,
    steps: Rc<VecModel<crate::Step>>,
    notes: Rc<VecModel<SharedString>>,
    buttons: Rc<VecModel<RecoverButton>>,
    skipped: Rc<VecModel<SkippedFile>>,
}

fn module(shared: &Shared) -> Option<&Module> {
    shared
        .module_of(Recover::KIND)
        .map(|number| &shared.modules.list[number])
}

fn mode_of(output: &Output) -> &str {
    output.find("mode").map_or("", |mode| mode.field(1))
}

fn files_in_words(count: &str) -> String {
    match count {
        "1" => "1 file".to_string(),
        count => format!("{count} files"),
    }
}

fn percent_of(output: &Output) -> Option<f64> {
    output.find("progress")?.field(1).parse().ok()
}

fn texts(output: &Output, kind: &str) -> Vec<SharedString> {
    let records = output.records.iter().filter(|record| record.is(kind));
    records.map(|record| record.field(1).into()).collect()
}

fn where_it_is(output: &Output) -> String {
    let place = output.find("folder");
    let on_a_share = place.is_some_and(|place| !place.field(2).starts_with("/dev/"));
    format!(
        "in the folder \u{201c}{}\u{201d}{}",
        place.map_or("", |place| place.field(1)),
        if on_a_share {
            " on the share."
        } else {
            ". You can unplug the disk now."
        }
    )
}

fn error_of(output: &Output) -> Option<&str> {
    output.find("error").map(|error| error.field(1))
}

const ENDED_IN_THE_MIDDLE: &str = "It ended in the middle. Try it again.";

fn deleted_sheet(run: &Run) -> Sheet {
    let output = &run.output;
    let name = output.find("mode").map_or("", |mode| mode.field(3));
    if run.running {
        let found = output.find("progress").map_or("", |progress| progress.field(2));
        return Sheet {
            note: found.to_string(),
            ..Sheet::headed("Looking for deleted files", format!("On {name}. This takes some minutes."))
        }
        .with_buttons(&[("Stop", Action::AskToStop)]);
    }
    let by_content = [("Search by content", Action::SearchByContent), ("Done", Action::StartAgain)];
    if let Some(unnamed) = output.find("unnamed") {
        return Sheet::headed("The names are gone", unnamed.field(1)).with_buttons(&by_content);
    }
    if let Some(found) = output.find("found") {
        let below = match found.field(2) {
            "0" => "This volume knows of none. A search by content may still find some.".to_string(),
            gone => format!(
                "It remembers {}, but the content is overwritten or erased. A search by content may still find others.",
                files_in_words(gone)
            ),
        };
        return Sheet::headed("Nothing to recover here", below).with_buttons(&by_content);
    }
    if output.find("stopped").is_some() {
        return Sheet::headed("The search was stopped", "Nothing was changed.")
            .with_buttons(&[("Done", Action::StartAgain)]);
    }
    let reason = error_of(output).unwrap_or(ENDED_IN_THE_MIDDLE);
    Sheet::headed("The search did not finish", reason).with_buttons(&[("Done", Action::StartAgain)])
}

fn save_sheet(run: &Run) -> Sheet {
    let output = &run.output;
    let done = output.find("done");
    let skipped = skipped_of(output);
    if run.running {
        let (all, now) = (bytes_of(output.find("total")), bytes_of(done));
        let part = if all > 0.0 { now / all } else { 0.0 };
        let is_ending = output.find("writing").is_some();
        let below = if is_ending {
            "The last files go to the target. Keep it plugged in.".to_string()
        } else {
            let (now, end) = (size_words(now, 1000.0), size_words(all, 1000.0));
            format!("{now} of {end}{}", time_left(run, part))
        };
        return Sheet {
            part: Some(if is_ending { 1.0 } else { part }),
            file: printable(done.map_or("", |done| done.field(3))),
            skipped,
            ..Sheet::headed("Saving", below)
        }
        .with_buttons(&[("Stop", Action::AskToStop)]);
    }
    let stopped = output.find("stopped");
    let end = output.find("finished").or(stopped);
    let sheet = match (error_of(output), end) {
        (Some(error), _) => Sheet::headed("The files were not all saved", error).with_buttons(&[
            ("Other target", Action::ChooseOtherTarget),
            ("Done", Action::StartAgain),
        ]),
        (None, None) => Sheet::headed("The files were not all saved", ENDED_IN_THE_MIDDLE)
            .with_buttons(&[("Done", Action::StartAgain)]),
        (None, Some(end)) => {
            let heading = match end.field(1) {
                "0" => "Nothing was saved".to_string(),
                count => format!("{} saved", files_in_words(count)),
            };
            let below = match end.field(1) {
                "0" => "None of the files could be read.".to_string(),
                _ => format!(
                    "{}Look {}",
                    if stopped.is_some() { "It was stopped. " } else { "" },
                    where_it_is(output)
                ),
            };
            Sheet::headed(heading, below)
                .with_buttons(&[("Done", Action::StartAgain), ("Back to the list", Action::BackToTheList)])
        }
    };
    let partly = output.find("partly").map(|partly| {
        let words = files_in_words(partly.field(1));
        format!("{words} had been partly overwritten and may not open.")
    });
    Sheet {
        problem: partly.unwrap_or_default(),
        skipped,
        ..sheet
    }
}

impl Recover {
    fn counts_of(&self, output: &Output) -> Vec<RecoverCount> {
        let Some(counts) = output.find("counts") else {
            return Vec::new();
        };
        let name_of = |kind: &str| {
            let known = self.kinds.output.records.iter().find(|known| known.field(1) == kind);
            known.map_or("Other files", |known| known.field(2)).to_string()
        };
        (2..14)
            .step_by(2)
            .map(|number| (counts.field(number), counts.field(number + 1)))
            .filter(|(kind, count)| !kind.is_empty() && *count != "0")
            .map(|(kind, count)| RecoverCount {
                name: name_of(kind).into(),
                value: count.into(),
            })
            .collect()
    }

    fn content_sheet(&self, run: &Run) -> Sheet {
        let output = &run.output;
        let found = output.find("counts").map_or("0", |counts| counts.field(1));
        let sheet = Sheet {
            counts: self.counts_of(output),
            notes: texts(output, "note"),
            problem: output
                .find("warning")
                .map_or(String::new(), |warning| warning.field(1).to_string()),
            ..Sheet::default()
        };
        if run.running {
            let percent = percent_of(output);
            let part = percent.unwrap_or(0.0) / 100.0;
            let is_ending = output.find("writing").is_some();
            return Sheet {
                heading: match found {
                    "0" => "Searching".to_string(),
                    found => format!("{} found so far", files_in_words(found)),
                },
                below: if is_ending {
                    "Sorting them into folders. Keep the target plugged in.".to_string()
                } else {
                    percent.map_or("Preparing the search".to_string(), |percent| {
                        format!("{percent:.0}% searched{}", time_left(run, part))
                    })
                },
                part: Some(if is_ending { 1.0 } else { part }),
                buttons: if is_ending {
                    Vec::new()
                } else {
                    vec![("Stop", Action::AskToStop)]
                },
                ..sheet
            };
        }
        let stopped = output.find("stopped");
        let (heading, below) = match (error_of(output), output.find("finished").or(stopped)) {
            (Some(error), _) => ("The search did not finish".to_string(), error.to_string()),
            (None, None) => ("The search did not finish".to_string(), ENDED_IN_THE_MIDDLE.to_string()),
            (None, Some(end)) if end.field(1) == "0" => (
                "Nothing was found".to_string(),
                if stopped.is_some() {
                    "The search was stopped early."
                } else {
                    "There is no file of these kinds left."
                }
                .to_string(),
            ),
            (None, Some(end)) => (
                format!("{} saved", files_in_words(end.field(1))),
                format!(
                    "{}They are sorted by kind, {}",
                    if stopped.is_some() { "The search was stopped. " } else { "" },
                    where_it_is(output)
                ),
            ),
        };
        Sheet { heading, below, ..sheet }.with_buttons(&[("Done", Action::StartAgain)])
    }

    fn lost_sheet(&self, shared: &mut Shared) -> Sheet {
        let Some(number) = shared.module_of(Self::KIND) else {
            return Sheet::default();
        };
        let Shared { modules, choices, .. } = shared;
        let run = run_of(&modules.list[number]);
        let output = &run.output;
        let mode = output.find("mode");
        let is_deep = mode.is_some_and(|mode| mode.field(4) == "deep");
        let disk = mode.map_or("", |mode| mode.field(3));
        if run.running {
            let part = percent_of(output).unwrap_or(0.0) / 100.0;
            return Sheet {
                part: Some(part),
                notes: vec!["The disk is only read.".into()],
                ..Sheet::headed("Looking for lost volumes", format!("On {disk}{}", time_left(run, part)))
            }
            .with_buttons(&[("Stop", Action::AskToStop)]);
        }
        let mut lines = Vec::new();
        for (number, lost) in output.records.iter().enumerate().filter(|(_, record)| record.is("lost")) {
            let show = AnyAction::Recover(Action::ShowLost(number));
            lines.push(line(choices, lost.field(2), lost.field(3), Tone::Mute, show));
        }
        let deeper = ("Search more thoroughly", Action::SearchDeeper);
        let done = ("Done", Action::StartAgain);
        let buttons = match (is_deep, lines.is_empty()) {
            (true, _) => vec![done],
            (false, true) => vec![deeper, done],
            (false, false) => vec![done, deeper],
        };
        let heading = match (error_of(output), lines.len()) {
            (Some(_), _) => "The search did not finish".to_string(),
            (None, 0) => "No lost volume was found".to_string(),
            (None, 1) => "1 lost volume found".to_string(),
            (None, count) => format!("{count} lost volumes found"),
        };
        let below = match error_of(output) {
            Some(error) => error.to_string(),
            None if output.find("stopped").is_some() => "The search was stopped early.".to_string(),
            None if !lines.is_empty() => format!("{disk} does not list them any more."),
            None if is_deep => "Search the disk by content to find single files.".to_string(),
            None => "A thorough search looks at every place of the disk. It can take hours.".to_string(),
        };
        let note = output.find("unlisted").map(|_| "This disk has no partition table at all.".into());
        Sheet {
            lines,
            notes: note.into_iter().collect(),
            ..Sheet::headed(heading, below)
        }
        .with_buttons(&buttons)
    }

    fn table_sheet(run: &Run) -> Sheet {
        let output = &run.output;
        let undoes = mode_of(output) == "undo";
        let ready = output.find("ready");
        let sheet = match (run.running, ready, undoes) {
            (true, _, false) => Sheet::headed("Putting it back", "Do not switch off the PC now."),
            (true, _, true) => Sheet::headed("Undoing it", "Do not switch off the PC now."),
            (false, Some(_), true) => Sheet::headed("Undone", "The partition table is as it was.")
                .with_buttons(&[("Done", Action::StartAgain)]),
            (false, Some(ready), false) => Sheet::headed(
                format!("\u{201c}{}\u{201d} is back", ready.field(1)),
                "The PC lists it again. If something is wrong with it, undo it before you restart.",
            )
            .with_buttons(&[("Done", Action::StartAgain), ("Undo", Action::Undo)]),
            (false, None, _) => {
                let reason = error_of(output).unwrap_or(ENDED_IN_THE_MIDDLE);
                Sheet::headed("It did not work", reason).with_buttons(&[("Done", Action::StartAgain)])
            }
        };
        Sheet {
            steps: steps(output, "step", false),
            ..sheet
        }
    }

    fn run_sheet(&self, shared: &mut Shared) -> Sheet {
        let Some(module) = module(shared) else {
            return Sheet::default();
        };
        let run = run_of(module);
        match mode_of(&run.output) {
            "deleted" => deleted_sheet(run),
            "save" => save_sheet(run),
            "content" => self.content_sheet(run),
            "lost" => self.lost_sheet(shared),
            "back" | "undo" => Self::table_sheet(run),
            _ if run.running => Sheet::headed("Starting", ""),
            _ => Sheet::headed("It did not start", error_of(&run.output).unwrap_or(ENDED_IN_THE_MIDDLE))
                .with_buttons(&[("Done", Action::StartAgain)]),
        }
    }

    fn ways_sheet(&self, shared: &mut Shared) -> Sheet {
        let (heading, below) = module(shared).map_or(Default::default(), |module| {
            (module.title.clone(), module.about.clone())
        });
        let ways = [
            (Way::Deleted, "Files were deleted", "with their names and folders"),
            (Way::Lost, "A volume is missing", "or a disk seems to be empty"),
            (Way::Content, "Nothing else helped", "searches by content, without names"),
        ];
        let lines = ways
            .into_iter()
            .map(|(way, name, value)| {
                let choose = AnyAction::Recover(Action::ChooseWay(way));
                line(&mut shared.choices, name, value, Tone::Mute, choose)
            })
            .collect();
        Sheet {
            lines,
            notes: vec!["Do not use the disk until its files are saved. What is written to it now can overwrite them.".into()],
            ..Sheet::headed(heading, format!("{below} What happened?"))
        }
    }

    fn sources_sheet(&self, shared: &mut Shared) -> Sheet {
        let output = &self.sources.output;
        let mut lines = Vec::new();
        let mut notes = Vec::new();
        for (number, source) in output
            .records
            .iter()
            .enumerate()
            .filter(|(_, record)| record.is("volume") || record.is("disk"))
        {
            let locked = source.field(4) == "locked" && self.way == Way::Deleted;
            let is_disk = source.is("disk") && self.way == Way::Content;
            let name = if is_disk { format!("All of {}", source.field(2)) } else { source.field(2).to_string() };
            if !locked {
                let choose = AnyAction::Recover(Action::ChooseSource(number));
                lines.push(line(&mut shared.choices, &name, source.field(3), Tone::Mute, choose));
            } else {
                notes.push(format!("{name} is locked. Open it with its key under “Reset password” first.").into());
            }
        }
        let (heading, below) = match self.way {
            Way::Deleted => ("Where were they?", "The volume is only read."),
            Way::Lost => ("Which disk?", "The disk is only read. A search takes minutes to an hour."),
            Way::Content => (
                "Where to search?",
                "On a volume, only its free space is searched where possible. A whole disk can take many hours.",
            ),
        };
        let note = match (self.sources.running, lines.is_empty()) {
            (true, true) => "Looking for disks",
            (false, true) => "There is nothing that can be searched.",
            _ => "",
        };
        Sheet {
            lines,
            note: note.to_string(),
            notes: notes.into_iter().chain(texts(output, "note")).collect(),
            ..Sheet::headed(heading, below)
        }
    }

    fn kinds_sheet(&self, shared: &mut Shared) -> Sheet {
        let known = self.kinds.output.records.iter().filter(|record| record.is("kind"));
        let mut options: Vec<(String, String, String)> = known
            .map(|kind| (kind.field(1).into(), kind.field(2).into(), kind.field(3).into()))
            .collect();
        options.push((EVERY_KIND.into(), "Everything".into(), "also rare kinds".into()));
        let options = options.into_iter().enumerate().map(|(number, (kind, words, more))| OptionEntry {
            index: shared
                .choices
                .add(Zone::Page, Some(AnyAction::Recover(Action::ToggleKind(number)))),
            on: self.chosen_kinds.contains(&kind),
            words: words.into(),
            more: more.into(),
        });
        let below = "They are found by their content, so their old names are not known. Fewer kinds are faster to look through later.";
        let sheet = Sheet {
            options: options.collect(),
            ..Sheet::headed("What are you looking for?", below)
        };
        if self.chosen_kinds.is_empty() {
            sheet
        } else {
            sheet.with_buttons(&[("Continue", Action::ShowTargets)])
        }
    }

    fn targets_sheet(&self, shared: &mut Shared) -> Sheet {
        let mut lines = Vec::new();
        for (number, target) in self.targets.output.records.iter().enumerate().filter(|(_, record)| record.is("volume")) {
            let choose = AnyAction::Recover(Action::ChooseTarget(number));
            lines.push(line(&mut shared.choices, target.field(2), target.field(3), Tone::Mute, choose));
        }
        let Shared { shares, choices, .. } = shared;
        let choose_share = |number| AnyAction::Recover(Action::ChooseShare(number));
        lines.extend(shares.lines(choices, choose_share, AnyAction::Recover(Action::OpenShareForm)));
        Sheet {
            lines,
            ..Sheet::headed(
                "Where to save them?",
                "Plug in a USB disk. It appears here by itself. Disks of this PC, the searched disk and the dongle are never offered.",
            )
        }
    }

    fn volume_sheet(&self, shared: &mut Shared) -> Sheet {
        let Some(lost) = &self.lost else {
            return Sheet::default();
        };
        let mut lines = Vec::new();
        let mut add = |name: &str, value: &str, action: Action| {
            lines.push(line(&mut shared.choices, name, value, Tone::Mute, AnyAction::Recover(action)));
        };
        if lost.state == "readable" {
            add("Look at its files", "and copy them to another disk", Action::LookAtFiles);
        } else if lost.state == "damaged" {
            add("Search it by content", "its folders cannot be read", Action::SearchByContent);
        }
        if lost.cannot_return.is_empty() {
            add("Put it back", "so that the PC lists it again", Action::ShowPlan);
        }
        let locked = (lost.state == "locked").then(|| "It is encrypted. Put it back, then open it with its key.".into());
        let reason = Some(lost.cannot_return.as_str()).filter(|reason| !reason.is_empty());
        Sheet {
            lines,
            notes: locked.into_iter().chain(reason.map(SharedString::from)).collect(),
            ..Sheet::headed(&lost.name, &lost.detail)
        }
    }

    fn plan_sheet(&self) -> Sheet {
        let plan = &self.planning.output;
        let name = self.lost.as_ref().map_or("", |lost| &lost.name);
        if self.planning.running {
            return Sheet::headed(format!("Put \u{201c}{name}\u{201d} back"), "Looking at the disk");
        }
        if plan.find("agree").is_none() {
            let reason = error_of(plan).unwrap_or("It could not be looked at. Nothing was changed.");
            return Sheet::headed("It cannot be put back", reason);
        }
        Sheet {
            problem: plan.find("warning").map_or(String::new(), |warning| warning.field(1).to_string()),
            steps: steps(plan, "step", true),
            notes: texts(plan, "note"),
            ..Sheet::headed(format!("Put \u{201c}{name}\u{201d} back"), "This writes to the disk:")
        }
        .with_buttons(&[("Put it back", Action::PutBack)])
    }

    fn show(&self, shared: &mut Shared, layout: &crate::Recover, sheet: Sheet) {
        layout.set_heading(sheet.heading.into());
        layout.set_below(sheet.below.into());
        layout.set_problem(sheet.problem.into());
        layout.set_note(sheet.note.into());
        layout.set_has_progress(sheet.part.is_some());
        layout.set_part(sheet.part.unwrap_or(0.0) as f32);
        layout.set_file(sheet.file.into());
        layout.set_view_top(shared.choices.view.top);
        layout.set_view_bottom(shared.choices.view.bottom);
        let quiet = [Action::StartAgain, Action::AskToStop, Action::Undo, Action::BackToTheList];
        let is_quiet = |action: &Action| {
            let same = |other: &Action| std::mem::discriminant(other) == std::mem::discriminant(action);
            quiet.iter().any(same)
        };
        let only_quiet = sheet.buttons.iter().all(|(_, action)| is_quiet(action));
        let buttons = sheet.buttons.into_iter().map(|(text, action)| RecoverButton {
            index: shared.choices.add(Zone::Page, Some(AnyAction::Recover(action))),
            text: text.into(),
            main: !is_quiet(&action) || (only_quiet && matches!(action, Action::StartAgain)),
        });
        update(&self.buttons, buttons.collect());
        update(&self.lines, sheet.lines);
        update(&self.counts, sheet.counts);
        update(&self.options, sheet.options);
        update(&self.steps, sheet.steps);
        update(&self.notes, sheet.notes);
        update(&self.skipped, sheet.skipped);
    }

    fn describe_list(&self, shared: &mut Shared, window: &InterfaceWindow, layout: &crate::Recover) {
        let entry = |number| AnyAction::Recover(Action::ChooseEntry(number));
        self.folder.describe(
            &mut shared.choices,
            window,
            |entry| self.ticked.of(&self.folder.path_of(entry)),
            entry,
        );
        let kinds = self.filters().into_iter().enumerate().map(|(number, (_, text))| RecoverKind {
            index: shared
                .choices
                .add(Zone::Page, Some(AnyAction::Recover(Action::ChooseKind(number)))),
            text: text.into(),
            on: number == self.filter,
        });
        update(&self.filters, kinds.collect());
        layout.set_note("Enter opens a folder, Space ticks it, Tab goes to the button at the top.".into());
    }

    fn filters(&self) -> Vec<(String, String)> {
        let known = self.kinds.output.records.iter().filter(|record| record.is("kind"));
        let named = known.map(|kind| (kind.field(1).to_string(), kind.field(2).to_string()));
        std::iter::once((EVERY_KIND.to_string(), "All".to_string()))
            .chain(named)
            .collect()
    }

    fn is_running(shared: &Shared) -> bool {
        module(shared).is_some_and(|module| module.now.running)
    }

    fn shows_run(&self, shared: &Shared) -> bool {
        module(shared).is_some_and(|module| {
            let ended_unseen = !module.last.output.is_empty() || module.last.failed;
            module.now.running || (module.run != self.seen_run && ended_unseen)
        })
    }

    fn shows_lost(&self, shared: &Shared) -> bool {
        matches!(self.stage, Stage::Lost | Stage::Plan) && !Self::is_running(shared)
    }

    fn see_the_end(&mut self, shared: &Shared) {
        self.seen_run = module(shared).map_or(0, |module| module.run);
    }

    fn take_source_of_the_run(&mut self, shared: &Shared) {
        if let Some(mode) = module(shared).and_then(|module| run_of(module).output.find("mode")) {
            self.source = mode.field(2).to_string();
            self.source_name = mode.field(3).to_string();
        }
    }

    fn show_list(&mut self, shared: &mut Shared) {
        self.take_source_of_the_run(shared);
        self.see_the_end(shared);
        self.stage = Stage::Browse;
        self.way = Way::Deleted;
        self.filter = 0;
        self.ticked.paths.clear();
        self.list(shared, "");
    }

    fn list(&mut self, shared: &mut Shared, folder: &str) {
        let kind = self.filters()[self.filter].0.clone();
        let device = self.source.clone();
        self.folder.deleted = Some(Deleted { device, kind });
        self.folder.open(&mut shared.choices, folder);
    }

    fn open_finished_list(&mut self, shared: &mut Shared) {
        let has_files = module(shared).is_some_and(|module| {
            let output = &module.last.output;
            let found = output.find("found").is_some_and(|found| found.field(1) != "0");
            mode_of(output) == "deleted" && found
        });
        if has_files && self.shows_run(shared) && !Self::is_running(shared) {
            self.show_list(shared);
        }
    }

    fn choose_way(&mut self, shared: &mut Shared, way: Way) {
        self.way = way;
        self.stage = Stage::Sources;
        shared.choices.to_top();
        self.sources = Job::start(&["rescue-recover", "sources", self.source_word()]);
    }

    fn source_word(&self) -> &'static str {
        match self.way {
            Way::Deleted => "deleted",
            Way::Lost => "lost",
            Way::Content => "content",
        }
    }

    fn choose_source(&mut self, shared: &mut Shared, number: usize) {
        let source = &self.sources.output.records[number];
        self.source = source.field(1).to_string();
        self.source_name = source.field(2).to_string();
        match self.way {
            Way::Content => {
                self.stage = Stage::Kinds;
                shared.choices.to_top();
            }
            _ => self.start(shared, &[self.source_word(), &self.source]),
        }
    }

    fn search_by_content(&mut self, shared: &mut Shared) {
        if let Some(lost) = self.lost.take() {
            self.source = lost.device;
            self.source_name = lost.name;
        } else {
            self.take_source_of_the_run(shared);
        }
        self.see_the_end(shared);
        self.way = Way::Content;
        self.stage = Stage::Kinds;
        shared.choices.to_top();
    }

    fn start(&self, shared: &mut Shared, arguments: &[&str]) {
        shared.close_dialog();
        if let Some(module) = shared.module_of(Self::KIND) {
            shared.modules.start(module, arguments);
        }
    }

    fn show_targets(&mut self, shared: &mut Shared) {
        self.stage = Stage::Targets;
        shared.choices.to_top();
        self.targets = Job::start(&["rescue-files", "targets", &self.source]);
        shared.shares.look();
    }

    fn ask_to_save(&mut self, shared: &mut Shared, target: String, name: &str) {
        self.target = target;
        let details = match self.way {
            Way::Content => "What is found goes into a new folder there, \u{201c}Recovered files\u{201d}. The search can take hours. It can be stopped, and what was found by then stays.",
            _ => "The files go into a new folder there, \u{201c}Recovered files\u{201d}. What is already on it stays as it is.",
        };
        let yes = if self.way == Way::Content { "Search" } else { "Save" };
        let save = AnyAction::Recover(Action::Save);
        shared.ask(&format!("Save to {name}?"), details, Some((yes, save)));
    }

    fn save(&mut self, shared: &mut Shared) {
        let mut arguments;
        if self.way == Way::Content {
            arguments = vec!["content", &self.source, &self.target];
            arguments.extend(self.chosen_kinds.iter().map(String::as_str));
        } else {
            let kind = self.folder.deleted.as_ref().map_or(EVERY_KIND, |deleted| &deleted.kind);
            arguments = vec!["save", &self.source, &self.target, kind];
            arguments.extend(self.ticked.paths.iter().map(|path| path.trim_start_matches('/')));
            if self.ticked.paths.is_empty() {
                arguments.push("");
            }
        }
        self.start(shared, &arguments);
    }

    fn ask_to_stop(&mut self, shared: &mut Shared) {
        self.asks_to_stop = true;
        let mode = module(shared).map_or("", |module| mode_of(&module.now.output));
        let (question, details) = match mode {
            "save" => ("Stop saving?", "What has been saved stays on the target."),
            "content" => ("Stop searching?", "What was found until now stays on the target, sorted into folders."),
            _ => ("Stop searching?", "The search starts from the beginning next time."),
        };
        shared.ask(question, details, Some(("Stop", AnyAction::Recover(Action::Stop))));
    }

    fn stop(&mut self, shared: &mut Shared) {
        shared.close_dialog();
        self.asks_to_stop = false;
        if let Some(module) = shared.module_of(Self::KIND) {
            shared.modules.stop(module);
        }
    }

    fn start_again(&mut self, shared: &mut Shared) {
        self.see_the_end(shared);
        self.lost = None;
        self.stage = Stage::Ways;
        shared.choices.to_top();
    }

    fn show_plan(&mut self, shared: &mut Shared) {
        if let Some(lost) = &self.lost {
            self.stage = Stage::Plan;
            shared.choices.to_top();
            self.planning = Job::start(&["rescue-recover", "plan", &lost.disk, &lost.start, &lost.size]);
        }
    }

    fn put_back(&mut self, shared: &mut Shared) {
        let agreed = self.planning.output.find("agree").map(|agree| agree.field(1));
        if let (Some(lost), Some(agreed)) = (&self.lost, agreed) {
            self.start(shared, &["back", &lost.disk, &lost.start, &lost.size, agreed]);
        }
    }

    fn undo(&mut self, shared: &mut Shared) {
        self.take_source_of_the_run(shared);
        self.start(shared, &["undo", &self.source]);
    }

    fn choose_kind(&mut self, shared: &mut Shared, number: usize) {
        self.filter = number;
        self.ticked.paths.clear();
        self.list(shared, "");
    }

    fn toggle_kind(&mut self, number: usize) {
        let mut kinds: Vec<String> = self.filters().into_iter().skip(1).map(|(kind, _)| kind).collect();
        kinds.push(EVERY_KIND.to_string());
        let kind = kinds.swap_remove(number);
        match self.chosen_kinds.iter().position(|chosen| *chosen == kind) {
            Some(place) => {
                self.chosen_kinds.remove(place);
            }
            None if kind == EVERY_KIND => self.chosen_kinds = vec![kind],
            None => {
                self.chosen_kinds.retain(|chosen| chosen != EVERY_KIND);
                self.chosen_kinds.push(kind);
            }
        }
    }
}

impl ModulePage for Recover {
    type Action = Action;
    const KIND: &'static str = "recover";

    fn new(window: &InterfaceWindow) -> Recover {
        let recover = Recover {
            wanted_volume: None,
            stage: Stage::Ways,
            way: Way::Deleted,
            kinds: Job::default(),
            sources: Job::default(),
            targets: Job::default(),
            planning: Job::default(),
            folder: Folder::new(window),
            ticked: Ticks::default(),
            filter: 0,
            chosen_kinds: TICKED_AT_FIRST.map(String::from).to_vec(),
            source: String::new(),
            source_name: String::new(),
            target: String::new(),
            lost: None,
            asks_to_stop: false,
            seen_run: 0,
            showed_run: false,
            filters: Rc::default(),
            lines: Rc::default(),
            counts: Rc::default(),
            options: Rc::default(),
            steps: Rc::default(),
            notes: Rc::default(),
            buttons: Rc::default(),
            skipped: Rc::default(),
        };
        let layout = window.global::<crate::Recover>();
        layout.set_kinds(ModelRc::from(recover.filters.clone()));
        layout.set_lines(ModelRc::from(recover.lines.clone()));
        layout.set_counts(ModelRc::from(recover.counts.clone()));
        layout.set_options(ModelRc::from(recover.options.clone()));
        layout.set_steps(ModelRc::from(recover.steps.clone()));
        layout.set_notes(ModelRc::from(recover.notes.clone()));
        layout.set_buttons(ModelRc::from(recover.buttons.clone()));
        layout.set_skipped(ModelRc::from(recover.skipped.clone()));
        recover
    }

    fn open(&mut self, shared: &mut Shared) {
        if self.kinds.output.is_empty() && !self.kinds.running {
            self.kinds = Job::start(&["rescue-recover", "kinds"]);
        }
        self.open_finished_list(shared);
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Recover>();
        let words = module(shared).map_or(String::new(), |module| module.words.clone());
        let back = Some(AnyAction::Recover(Action::GoBack));
        let shows_lost = self.shows_lost(shared);
        let shows_run = !shows_lost && self.shows_run(shared);
        layout.set_browses(!shows_run && self.stage == Stage::Browse);
        layout.set_for_share(!shows_run && self.stage == Stage::Share);
        if shows_run {
            let sheet = self.run_sheet(shared);
            self.show(shared, &layout, sheet);
            shared.describe_header(window, &words, None, None);
            return;
        }
        let sheet = match self.stage {
            Stage::Browse => {
                self.describe_list(shared, window, &layout);
                let count = self.ticked.paths.len();
                let save = if count == 0 { "Save all".to_string() } else { format!("Save {count}") };
                let has_files = !self.folder.entries.is_empty();
                let button = has_files.then_some((save.as_str(), true, AnyAction::Recover(Action::ShowTargets)));
                let title = format!("{}{}", self.source_name, self.folder.path_below_top());
                shared.describe_header(window, &title, back, button);
                return;
            }
            Stage::Share => {
                shared.shares.describe_form(&mut shared.choices, window);
                shared.describe_header(window, &words, back, None);
                return;
            }
            Stage::Ways => self.ways_sheet(shared),
            Stage::Sources => self.sources_sheet(shared),
            Stage::Kinds => self.kinds_sheet(shared),
            Stage::Targets => self.targets_sheet(shared),
            Stage::Lost => self.volume_sheet(shared),
            Stage::Plan => self.plan_sheet(),
        };
        self.show(shared, &layout, sheet);
        let is_first = self.stage == Stage::Ways;
        let title = if is_first { "" } else { words.as_str() };
        shared.describe_header(window, title, back.filter(|_| !is_first), None);
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::ChooseWay(way) => self.choose_way(shared, way),
            Action::ChooseSource(number) => self.choose_source(shared, number),
            Action::ChooseKind(number) => self.choose_kind(shared, number),
            Action::ToggleKind(number) => self.toggle_kind(number),
            Action::ChooseEntry(number) => {
                let on_the_box = shared.choices.clicked_at.is_some_and(|at| at < TICK_BOX_REACH);
                let entry = &self.folder.entries[number];
                if !entry.is_folder || on_the_box {
                    self.ticked.toggle(self.folder.path_of(entry));
                } else {
                    let name = entry.name.clone();
                    self.folder.enter(&mut shared.choices, &name);
                }
            }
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
            Action::Stop => self.stop(shared),
            Action::SearchByContent => self.search_by_content(shared),
            Action::SearchDeeper => {
                self.take_source_of_the_run(shared);
                self.start(shared, &["lost", &self.source, "deep"]);
            }
            Action::ShowLost(number) => {
                let records = module(shared).map(|module| &module.last.output.records);
                self.lost = records.map(|records| LostVolume::new(&records[number]));
                self.stage = Stage::Lost;
                shared.choices.to_top();
            }
            Action::LookAtFiles => {
                self.wanted_volume = self.lost.as_ref().map(|lost| (lost.device.clone(), lost.name.clone()));
            }
            Action::ShowPlan => self.show_plan(shared),
            Action::PutBack => self.put_back(shared),
            Action::Undo => self.undo(shared),
            Action::BackToTheList => self.show_list(shared),
            Action::ChooseOtherTarget => {
                self.take_source_of_the_run(shared);
                self.see_the_end(shared);
                self.show_targets(shared);
            }
            Action::StartAgain => self.start_again(shared),
            Action::GoBack => {
                self.go_back(shared);
            }
        }
    }

    fn go_back(&mut self, shared: &mut Shared) -> bool {
        if !self.shows_lost(shared) && self.shows_run(shared) {
            return false;
        }
        let stage = match self.stage {
            Stage::Ways => return false,
            Stage::Browse if self.folder.leave(&mut shared.choices) => return true,
            Stage::Browse | Stage::Kinds => {
                self.choose_way(shared, self.way);
                return true;
            }
            Stage::Share => {
                self.show_targets(shared);
                return true;
            }
            Stage::Sources => Stage::Ways,
            Stage::Targets if self.way == Way::Content => Stage::Kinds,
            Stage::Targets => Stage::Browse,
            Stage::Lost => Stage::Ways,
            Stage::Plan => Stage::Lost,
        };
        self.stage = stage;
        shared.choices.to_top();
        true
    }

    fn take_key(&mut self, shared: &mut Shared, key: Key) -> bool {
        let chosen = shared.choices.chosen();
        let on_an_entry = shared.choices.zone == Zone::Page && chosen < self.folder.entries.len();
        let browses = self.stage == Stage::Browse && !self.shows_run(shared);
        if !browses || key != Key::Space || !on_an_entry {
            return false;
        }
        self.ticked.toggle(self.folder.path_of(&self.folder.entries[chosen]));
        true
    }

    fn jobs_ended(&mut self, shared: &mut Shared) {
        let is_running = Self::is_running(shared);
        if self.asks_to_stop && !is_running {
            self.asks_to_stop = false;
            shared.close_dialog();
        }
        let shows_run = self.shows_run(shared);
        if is_running && !self.showed_run {
            if matches!(self.stage, Stage::Lost | Stage::Plan | Stage::Sources) {
                self.stage = Stage::Ways;
            }
            if shared.is_on(Page::Recover) {
                shared.choices.to_top();
            }
        }
        self.showed_run = is_running;
        if shows_run && shared.is_on(Page::Recover) {
            self.open_finished_list(shared);
        }
        self.folder.jobs_ended(&mut shared.choices);
        if self.stage == Stage::Share && shared.shares.has_opened() {
            self.show_targets(shared);
        }
    }

    fn disks_changed(&mut self, shared: &mut Shared) {
        if self.shows_run(shared) {
            return;
        }
        if self.stage == Stage::Sources {
            self.sources.repeat(&["rescue-recover", "sources", self.source_word()]);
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

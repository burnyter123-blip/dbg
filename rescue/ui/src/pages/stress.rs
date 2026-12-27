use super::clone::notes;
use super::places::line;
use super::shared::{ModulePage, Shared, state_of, update};
use super::{Action as AnyAction, Page};
use crate::choices::Choices;
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::platform::keys::Key;
use crate::{CloneNote, InterfaceWindow, Line, State, StressFact, StressFinding, Tone, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::fmt::Write;
use std::rc::Rc;

const LENGTHS: [(&str, &str, &str); 3] = [
    ("5", "5 minutes", "a quick look at heat and faults"),
    ("15", "15 minutes", "finds most faults"),
    ("60", "1 hour", "for a PC that crashes rarely"),
];
const CURVE_HEIGHT: f32 = 150.0;
const COOLEST: f32 = 20.0;
const ABOVE_THE_LIMIT: f32 = 10.0;
const SLOW: f32 = 80.0;

#[derive(Clone, Copy)]
pub enum Action {
    AskToRun(usize),
    Run(usize),
    AskToStop,
    Stop,
    StartAgain,
}

struct Lists {
    facts: Rc<VecModel<StressFact>>,
    lengths: Rc<VecModel<Line>>,
    notes: Rc<VecModel<CloneNote>>,
    findings: Rc<VecModel<StressFinding>>,
}

pub struct Stress {
    about: Job,
    seen_run: u32,
    asks_to_stop: bool,
    shown: bool,
    lists: Lists,
}

fn act(action: Action) -> AnyAction {
    AnyAction::Stress(action)
}

fn module_of(shared: &Shared) -> Option<&Module> {
    shared
        .module_of(Stress::KIND)
        .map(|number| &shared.modules.list[number])
}

fn number(record: &Record, field: usize) -> f32 {
    record.field(field).parse().unwrap_or(0.0)
}

fn fact(name: &str, value: impl Into<SharedString>) -> StressFact {
    StressFact {
        name: name.into(),
        value: value.into(),
        state: State::None,
    }
}

fn length_words(seconds: f32) -> SharedString {
    match (seconds / 60.0).round() as u32 {
        60 => "1 hour".into(),
        1 => "1 minute".into(),
        minutes => slint::format!("{minutes} minutes"),
    }
}

fn clock_words(seconds: f32) -> String {
    format!("{}:{:02}", seconds as u32 / 60, seconds as u32 % 60)
}

fn slowest(output: &Output) -> f32 {
    let points = output.records.iter().filter(|record| record.is("point"));
    points.map(|point| number(point, 3)).fold(100.0, f32::min)
}

fn faults(output: &Output) -> StressFact {
    let (wrong, broken) = output
        .find("faults")
        .map_or((0.0, 0.0), |faults| (number(faults, 1), number(faults, 2)));
    let (value, state) = match (wrong > 0.0, broken > 0.0) {
        (false, false) => ("none", State::None),
        (true, false) => ("the processor calculated wrong", State::Fail),
        (false, true) => ("the memory lost its content", State::Fail),
        (true, true) => ("processor and memory", State::Fail),
    };
    StressFact {
        state,
        ..fact("Faults", value)
    }
}

fn speed(percent: f32) -> StressFact {
    let slows = percent < SLOW;
    StressFact {
        state: if slows { State::Care } else { State::None },
        ..fact(
            "Speed",
            slint::format!("{percent:.0}% of its best{}", if slows { ", it slows down" } else { "" }),
        )
    }
}

fn describe_heat(output: &Output, columns: f32, layout: &crate::Stress) {
    let (Some(now), Some(mode)) = (output.find("now"), output.find("mode")) else {
        layout.set_has_heat(false);
        return;
    };
    let (heat, limit, highest) = (number(now, 2), number(now, 3), number(now, 7));
    layout.set_has_heat(highest > 0.0);
    let hottest_shown = highest.max(limit) + ABOVE_THE_LIMIT;
    let across = |second: f32| second / number(mode, 1).max(1.0) * columns;
    let down = |heat: f32| CURVE_HEIGHT * (1.0 - (heat.max(COOLEST) - COOLEST) / (hottest_shown - COOLEST));
    let newest = output.records.iter().filter(|record| record.is("point")).chain([now]);
    let measured = newest.filter(|point| !point.field(2).is_empty());
    let mut curve = String::new();
    for (place, point) in measured.enumerate() {
        let word = if place == 0 { 'M' } else { 'L' };
        let (x, y) = (across(number(point, 1)), down(number(point, 2)));
        let _ = write!(curve, "{word} {x:.1} {y:.1} ");
    }
    layout.set_curve(curve.into());
    layout.set_curve_height(CURVE_HEIGHT);
    layout.set_end_x(across(number(now, 1)));
    layout.set_end_y(down(heat));
    layout.set_limit_at(down(limit).round());
    layout.set_limit(slint::format!("Limit {limit:.0} °C"));
    layout.set_length(length_words(number(mode, 1)));
}

impl Stress {
    fn shows_run(&self, shared: &Shared) -> bool {
        module_of(shared).is_some_and(|module| {
            let has_ended = !module.last.output.is_empty() || module.last.failed;
            module.now.running || (module.run != self.seen_run && has_ended)
        })
    }

    fn look(&mut self) {
        self.about = Job::start(&["rescue-stress", "about"]);
    }

    fn ask_to_run(&mut self, shared: &mut Shared, length: usize) {
        let details = "The PC gets hot and loud. If it switches off or restarts during the test, that is the fault: heat or a weak power supply.";
        let question = format!("Test for {}?", LENGTHS[length].1);
        shared.ask(&question, details, Some(("Start", act(Action::Run(length)))));
    }

    fn describe_begin(&self, choices: &mut Choices, layout: &crate::Stress, module: &Module) {
        let output = &self.about.output;
        layout.set_heading(module.title.as_str().into());
        layout.set_below(module.about.as_str().into());
        let mut facts = Vec::new();
        if let Some(processor) = output.find("processor") {
            let value = slint::format!("{}, {} threads", processor.field(1), processor.field(2));
            facts.push(fact("Processor", value));
        }
        if let Some(memory) = output.find("memory") {
            facts.push(fact("Memory", slint::format!("{} are tested", memory.field(1))));
        }
        if let Some(heat) = output.find("heat") {
            let value = slint::format!("{} °C now, its limit is {} °C", heat.field(1), heat.field(2));
            facts.push(fact("Heat", value));
        }
        update(&self.lists.facts, facts);
        let mut told = notes(output, "warning", Tone::Warn);
        told.extend(notes(output, "note", Tone::Faint));
        update(&self.lists.notes, told);
        let lengths = LENGTHS.iter().enumerate();
        let lines = lengths.map(|(length, (_, words, more))| {
            line(choices, words, more, Tone::Mute, act(Action::AskToRun(length)))
        });
        update(&self.lists.lengths, lines.collect());
    }

    fn describe_run(&self, run: &Run, choices: &mut Choices, layout: &crate::Stress) {
        let output = &run.output;
        let now = output.find("now");
        let tested = now.map_or(0.0, |now| number(now, 1));
        let length = output.find("mode").map_or(0.0, |mode| number(mode, 1));
        let result = output.find("result");
        layout.set_runs(run.running);
        layout.set_part(tested / length.max(1.0));
        if run.running {
            layout.set_heading("Testing".into());
            layout.set_below(slint::format!("{} of {}", clock_words(tested), length_words(length)));
        } else if let Some(result) = result {
            let is_good = result.field(1) == "good";
            let found = output.records.iter().filter(|record| record.is("finding")).count();
            let heading = match found {
                0 => result.field(2).into(),
                1 => "One problem found".into(),
                _ => slint::format!("{found} problems found"),
            };
            layout.set_heading(heading);
            layout.set_below(if is_good { result.field(3) } else { "" }.into());
        } else {
            let reason = output.find("error").map_or("It ended in the middle. Start it again.", |error| error.field(1));
            layout.set_heading("The test did not work".into());
            layout.set_below(reason.into());
        }
        describe_heat(output, choices.view.columns, layout);
        if let Some(now) = now {
            let heat = if run.running { now.field(2) } else { now.field(7) };
            let is_at_limit = heat.parse().unwrap_or(0.0) >= number(now, 3);
            layout.set_heat(if heat.is_empty() { "-" } else { heat }.into());
            layout.set_heat_state(if is_at_limit { State::Care } else { State::None });
            let highest = slint::format!("Highest {} °C", now.field(7));
            layout.set_highest(if run.running { highest } else { "Highest heat".into() });
        }
        let mut facts = Vec::new();
        if let Some(now) = now {
            let clock = number(now, 5);
            if run.running {
                facts.push(speed(number(now, 4)));
                if clock > 0.0 {
                    facts.push(fact("Clock", slint::format!("{:.1} GHz", clock / 1000.0)));
                }
                if !now.field(6).is_empty() {
                    facts.push(fact("Fan", slint::format!("{} turns per minute", now.field(6))));
                }
                facts.push(faults(output));
            } else {
                facts.push(fact("Tested", slint::format!("{} minutes", clock_words(tested))));
                facts.push(StressFact {
                    name: "Slowest".into(),
                    ..speed(slowest(output))
                });
            }
        }
        if let Some(mode) = output.find("mode") {
            facts.push(fact("Processor", mode.field(2)));
            facts.push(fact("Memory", mode.field(4)));
        }
        update(&self.lists.facts, facts);
        let findings = output.records.iter().filter(|record| record.is("finding"));
        let finding = |record: &Record| StressFinding {
            state: state_of(record.field(1)),
            text: record.field(2).into(),
            advice: record.field(3).into(),
        };
        update(&self.lists.findings, findings.map(finding).collect());
        let mut told = notes(output, "note", Tone::Faint);
        if run.running {
            told.push(CloneNote {
                text: "If the PC switches off or restarts now, that is the fault: heat or a weak power supply.".into(),
                tone: Tone::Faint,
            });
        }
        update(&self.lists.notes, told);
        let (words, action) = if run.running {
            ("Stop", Action::AskToStop)
        } else {
            ("Done", Action::StartAgain)
        };
        layout.set_button(words.into());
        layout.set_button_index(choices.add(Zone::Page, Some(act(action))));
    }
}

impl ModulePage for Stress {
    type Action = Action;
    const KIND: &'static str = "stress";

    fn new(window: &InterfaceWindow) -> Stress {
        let lists = Lists {
            facts: Rc::default(),
            lengths: Rc::default(),
            notes: Rc::default(),
            findings: Rc::default(),
        };
        let layout = window.global::<crate::Stress>();
        layout.set_facts(ModelRc::from(lists.facts.clone()));
        layout.set_lengths(ModelRc::from(lists.lengths.clone()));
        layout.set_notes(ModelRc::from(lists.notes.clone()));
        layout.set_findings(ModelRc::from(lists.findings.clone()));
        Stress {
            about: Job::default(),
            seen_run: 0,
            asks_to_stop: false,
            shown: false,
            lists,
        }
    }

    fn open(&mut self, shared: &mut Shared) {
        if !self.shows_run(shared) {
            self.look();
        }
    }

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Stress>();
        let shows_run = self.shows_run(shared);
        let Shared { modules, choices, .. } = shared;
        let Some(module) = modules.list.iter().find(|module| module.kind == Self::KIND) else {
            return;
        };
        layout.set_shows_run(shows_run);
        if shows_run {
            let run = if module.now.running { &module.now } else { &module.last };
            self.describe_run(run, choices, &layout);
        } else {
            self.describe_begin(choices, &layout, module);
        }
        let title = if shows_run { module.words.clone() } else { String::new() };
        shared.describe_header(window, &title, None, None);
    }

    fn act(&mut self, shared: &mut Shared, action: Action) {
        let module = shared.module_of(Self::KIND);
        match (action, module) {
            (Action::AskToRun(length), _) => self.ask_to_run(shared, length),
            (Action::Run(length), Some(module)) => {
                shared.close_dialog();
                shared.modules.start(module, &[LENGTHS[length].0]);
            }
            (Action::AskToStop, _) => {
                self.asks_to_stop = true;
                let details = "It tells what it found until now.";
                shared.ask("Stop the test?", details, Some(("Stop", act(Action::Stop))));
            }
            (Action::Stop, Some(module)) => {
                shared.close_dialog();
                self.asks_to_stop = false;
                shared.modules.stop(module);
            }
            (Action::StartAgain, _) => {
                self.seen_run = module_of(shared).map_or(0, |module| module.run);
                shared.choices.to_top();
                self.look();
            }
            (_, None) => {}
        }
    }

    fn go_back(&mut self, _shared: &mut Shared) -> bool {
        false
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
        if shows_run && !self.shown && shared.is_on(Page::Stress) {
            shared.choices.to_top();
        }
        self.shown = shows_run;
    }

    fn disks_changed(&mut self, _shared: &mut Shared) {}

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.about]
    }
}

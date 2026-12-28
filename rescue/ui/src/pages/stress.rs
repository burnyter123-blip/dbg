use super::Action as AnyAction;
use super::shared::{ModulePage, Shared, state_of};
use super::sheet::Sheet;
use crate::jobs::{Job, Output, Record};
use crate::modules::{Module, Run};
use crate::{Display, DisplayKind, Heat, State, Tone};
use slint::ComponentHandle;
use std::fmt::Write;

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
    StartAgain,
}

#[derive(Default)]
pub struct Stress {
    about: Job,
}

fn number(record: &Record, field: usize) -> f32 {
    record.number(field) as f32
}

fn length_words(seconds: f32) -> String {
    match (seconds / 60.0).round() as u32 {
        60 => "1 hour".to_string(),
        1 => "1 minute".to_string(),
        minutes => format!("{minutes} minutes"),
    }
}

fn clock_words(seconds: f32) -> String {
    format!("{}:{:02}", seconds as u32 / 60, seconds as u32 % 60)
}

fn describe_faults(sheet: &mut Sheet, output: &Output) {
    let count = |field| output.find("faults").map_or(0.0, |faults| number(faults, field));
    let (words, tone) = match (count(1) > 0.0, count(2) > 0.0) {
        (false, false) => ("none", Tone::Ink),
        (true, false) => ("the processor calculated wrong", Tone::Bad),
        (false, true) => ("the memory lost its content", Tone::Bad),
        (true, true) => ("processor and memory", Tone::Bad),
    };
    sheet.fact("Faults", words, tone);
}

fn describe_speed(sheet: &mut Sheet, name: &str, percent: f32) {
    let (slows, tone) = if percent < SLOW { (", it slows down", Tone::Warn) } else { ("", Tone::Ink) };
    sheet.fact(name, format!("{percent:.0}% of its best{slows}"), tone);
}

fn describe_heat(sheet: &mut Sheet, run: &Run, now: &Record, length: f32) {
    let layout = sheet.window.global::<Heat>();
    let (heat, limit, highest) = (number(now, 2), number(now, 3), number(now, 7));
    let hottest_shown = highest.max(limit) + ABOVE_THE_LIMIT;
    let across = |second: f32| second / length.max(1.0) * sheet.choices.view.columns;
    let down = |heat: f32| CURVE_HEIGHT * (1.0 - (heat.max(COOLEST) - COOLEST) / (hottest_shown - COOLEST));
    let measured = run.output.all("point").chain([now]).filter(|point| !point.field(2).is_empty());
    let mut curve = String::new();
    for (place, point) in measured.enumerate() {
        let word = if place == 0 { 'M' } else { 'L' };
        let (x, y) = (across(number(point, 1)), down(number(point, 2)));
        let _ = write!(curve, "{word} {x:.1} {y:.1} ");
    }
    let shown = now.field(if run.running { 2 } else { 7 });
    let highest = if run.running { format!("Highest {} °C", now.field(7)) } else { "Highest heat".to_string() };
    layout.set_runs(run.running);
    layout.set_now(if shown.is_empty() { "-" } else { shown }.into());
    layout.set_state(if shown.parse().unwrap_or(0.0) >= limit { State::Care } else { State::None });
    layout.set_highest(highest.into());
    layout.set_curve(curve.into());
    layout.set_curve_height(CURVE_HEIGHT);
    layout.set_end_x(across(number(now, 1)));
    layout.set_end_y(down(heat));
    layout.set_limit_at(down(limit).round());
    layout.set_limit(slint::format!("Limit {limit:.0} °C"));
    layout.set_length(length_words(length).into());
    sheet.space(4.0);
    sheet.add_kind(DisplayKind::Heat);
}

fn describe_heading(sheet: &mut Sheet, run: &Run, tested: f32, length: f32) {
    let output = &run.output;
    if run.running {
        sheet.heading("Testing", format!("{} of {}", clock_words(tested), length_words(length)));
    } else if let Some(result) = output.find("result") {
        let heading = match output.all("finding").count() {
            0 => result.field(2).to_string(),
            1 => "One problem found".to_string(),
            found => format!("{found} problems found"),
        };
        sheet.heading(heading, if result.field(1) == "good" { result.field(3) } else { "" });
    } else {
        let reason = output.text("error").unwrap_or("It ended early. Start it again.");
        sheet.heading("The test did not work", reason);
    }
}

fn describe_now(sheet: &mut Sheet, run: &Run, now: &Record, tested: f32) {
    if !run.running {
        let points = run.output.all("point");
        let slowest = points.map(|point| number(point, 3)).fold(100.0, f32::min);
        sheet.fact("Tested", format!("{} minutes", clock_words(tested)), Tone::Ink);
        describe_speed(sheet, "Slowest", slowest);
        return;
    }
    describe_speed(sheet, "Speed", number(now, 4));
    let clock = number(now, 5);
    if clock > 0.0 {
        sheet.fact("Clock", format!("{:.1} GHz", clock / 1000.0), Tone::Ink);
    }
    if !now.field(6).is_empty() {
        sheet.fact("Fan", format!("{} turns per minute", now.field(6)), Tone::Ink);
    }
    describe_faults(sheet, &run.output);
}

impl Stress {
    fn look(&mut self) {
        self.about = Job::start(&["rescue-stress", "about"]);
    }

    pub fn act(&mut self, shared: &mut Shared, action: Action) {
        match action {
            Action::AskToRun(length) => {
                let question = format!("Test for {}?", LENGTHS[length].1);
                shared.ask(&question, "The PC gets hot and loud.", Some(("Start", Action::Run(length).into())));
            }
            Action::Run(length) => shared.start(&[LENGTHS[length].0]),
            Action::AskToStop => shared.ask_to_stop("Stop the test?", "You see what it found so far."),
            Action::StartAgain => {
                shared.see_the_end();
                shared.choices.to_top();
                self.look();
            }
        }
    }
}

impl ModulePage for Stress {
    fn open(&mut self, _shared: &mut Shared, shows_run: bool) {
        if !shows_run {
            self.look();
        }
    }

    fn describe(&self, sheet: &mut Sheet, module: &Module) {
        let output = &self.about.output;
        sheet.first_step(&module.title, &module.about);
        if let Some(processor) = output.find("processor") {
            let value = format!("{}, {} threads", processor.field(1), processor.field(2));
            sheet.fact("Processor", value, Tone::Ink);
        }
        if let Some(memory) = output.text("memory") {
            sheet.fact("Memory", format!("{memory} are tested"), Tone::Ink);
        }
        if let Some(heat) = output.find("heat") {
            let value = format!("{} °C now, its limit is {} °C", heat.field(1), heat.field(2));
            sheet.fact("Heat", value, Tone::Ink);
        }
        sheet.space(14.0);
        sheet.notes(output, "warning", Tone::Warn);
        sheet.notes(output, "note", Tone::Faint);
        if output.has("warning") || output.has("note") {
            sheet.space(8.0);
        }
        for (length, (_, words, more)) in LENGTHS.iter().enumerate() {
            sheet.line(words, more, Tone::Mute, Action::AskToRun(length));
        }
    }

    fn describe_run(&self, sheet: &mut Sheet, run: &Run) {
        let output = &run.output;
        let (now, mode) = (output.find("now"), output.find("mode"));
        let tested = now.map_or(0.0, |now| number(now, 1));
        let length = mode.map_or(0.0, |mode| number(mode, 1));
        describe_heading(sheet, run, tested, length);
        for finding in output.all("finding") {
            sheet.add(Display {
                kind: DisplayKind::Finding,
                state: state_of(finding.field(1)),
                name: finding.field(2).into(),
                meaning: finding.field(3).into(),
                ..Default::default()
            });
        }
        if let (Some(now), Some(_)) = (now.filter(|now| number(now, 7) > 0.0), mode) {
            describe_heat(sheet, run, now, length);
        } else if run.running {
            sheet.bar((tested / length.max(1.0)).into());
            sheet.space(18.0);
        }
        if let Some(now) = now {
            describe_now(sheet, run, now, tested);
        }
        if let Some(mode) = mode {
            sheet.fact("Processor", mode.field(2), Tone::Ink);
            sheet.fact("Memory", mode.field(4), Tone::Ink);
        }
        sheet.space(14.0);
        sheet.notes(output, "note", Tone::Faint);
        if run.running {
            let cause = "If the PC switches off or restarts now, the cause is heat or a weak power supply.";
            sheet.text(cause, Tone::Faint);
            sheet.space(6.0);
        }
        sheet.space(8.0);
        if run.running {
            sheet.button("Stop", false, Action::AskToStop);
        } else {
            sheet.button("Done", true, Action::StartAgain);
        }
        sheet.space(12.0);
    }

    fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.about]
    }
}

impl From<Action> for AnyAction {
    fn from(action: Action) -> AnyAction {
        AnyAction::Stress(action)
    }
}

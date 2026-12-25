use super::shared::{Shared, state_of, update};
use super::{Action, Pages, score};
use crate::choices::Choices;
use crate::jobs::Record;
use crate::modules::Module;
use crate::{CheckLine, InterfaceWindow, ScoreArea, Segment, Start, Tone, Zone};
use slint::{ComponentHandle, ModelRc, VecModel};
use std::rc::Rc;

pub struct Lists {
    segments: Rc<VecModel<Segment>>,
    areas: Rc<VecModel<ScoreArea>>,
    lines: Rc<VecModel<CheckLine>>,
}

impl Lists {
    pub fn new(window: &InterfaceWindow) -> Lists {
        let lists = Lists {
            segments: Rc::default(),
            areas: Rc::default(),
            lines: Rc::default(),
        };
        let start = window.global::<Start>();
        start.set_segments(ModelRc::from(lists.segments.clone()));
        start.set_areas(ModelRc::from(lists.areas.clone()));
        start.set_lines(ModelRc::from(lists.lines.clone()));
        lists
    }
}

fn runs_first(module: &Module) -> bool {
    module.last.output.is_empty() && (module.now.running || (module.run == 0 && module.starts_by("auto")))
}

fn summary_of(module: &Module) -> Option<&Record> {
    module
        .last
        .output
        .records
        .iter()
        .rfind(|record| record.kind().starts_with("summary-"))
}

fn line_of(module: &Module) -> CheckLine {
    let summary = summary_of(module);
    let (value, tone) = match summary.map(|summary| (summary.kind(), summary.field(1))) {
        Some(("summary-fail", words)) => (words, Tone::Bad),
        Some(("summary-care", words)) => (words, Tone::Warn),
        Some((_, words)) => (words, Tone::Mute),
        None if runs_first(module) => (module.busy.as_str(), Tone::Faint),
        None if module.last.failed => ("No result", Tone::Faint),
        None => (module.idle.as_str(), Tone::Faint),
    };
    CheckLine {
        name: module.words.as_str().into(),
        value: value.into(),
        tone,
    }
}

pub fn describe(pages: &mut Pages, window: &InterfaceWindow) {
    let Pages {
        shared: Shared { modules, choices, .. },
        arrival,
        lists,
        before_checks,
        ..
    } = pages;
    let start = window.global::<Start>();
    let score_module = modules.named("score");
    let output = score_module.map(|number| &modules.list[number].last.output);
    let result = output.and_then(|output| output.find("score"));
    let wait = modules
        .list
        .iter()
        .any(|module| module.starts_by("auto") && runs_first(module));
    arrival.moving = false;

    let told = result.filter(|result| !wait || result.field(1).parse().is_ok_and(|number: i32| number < 90));
    let (heading, below) = match told {
        Some(result) => (result.field(3), result.field(4)),
        None => ("Checking this PC", "The results appear here by themselves."),
    };
    start.set_heading(heading.into());
    start.set_below(below.into());

    start.set_scored(result.is_some());
    let mut areas = Vec::new();
    if let (Some(output), Some(score_module), Some(result)) = (output, score_module, result) {
        let (number, state) = score::number(output, wait, arrival);
        start.set_number(number);
        start.set_state(state);
        start.set_checked(result.field(5).into());
        update(&lists.start.segments, score::segments(output));
        let area_records: Vec<_> = output.records.iter().filter(|record| record.is("segment")).collect();
        keep_choice(choices, before_checks, area_records.len() + 1);
        choices.add(Zone::Page, Some(Action::OpenCheck(score_module)));
        for area in area_records {
            let costs = area.field(6).parse().is_ok_and(|cost: i32| cost > 0);
            let index = match modules.named(area.field(5)) {
                Some(module) => choices.add(Zone::Page, Some(Action::OpenCheck(module))),
                None => -1,
            };
            areas.push(ScoreArea {
                name: area.field(1).into(),
                state: state_of(area.field(3)),
                text: Default::default(),
                cost: if costs {
                    slint::format!("-{}", area.field(6))
                } else {
                    Default::default()
                },
                index,
            });
        }
    } else {
        keep_choice(choices, before_checks, 0);
    }
    update(&lists.start.areas, areas);

    let mut lines = Vec::new();
    start.set_first_line(choices.count(Zone::Page) as i32);
    for (number, module) in modules.list.iter().enumerate() {
        if module.kind == "check" {
            lines.push(line_of(module));
            choices.add(Zone::Page, Some(Action::OpenCheck(number)));
        }
    }
    update(&lists.start.lines, lines);
}

fn keep_choice(choices: &mut Choices, before_checks: &mut usize, now: usize) {
    let focus = &mut choices.focus[Zone::Page as usize];
    if choices.zone == Zone::Page && *focus >= *before_checks {
        *focus = *focus + now - *before_checks;
    }
    *before_checks = now;
}

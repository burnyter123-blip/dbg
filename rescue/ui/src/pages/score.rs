use super::Action;
use super::shared::{state_of, update};
use crate::choices::Choices;
use crate::jobs::Output;
use crate::modules::Modules;
use crate::{InterfaceWindow, Score, ScoreArea, Segment, State, Zone};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::f32::consts::TAU;
use std::rc::Rc;
use std::time::{Duration, Instant};

const ARRIVES: Duration = Duration::from_millis(500);

#[derive(Default)]
pub struct Arrival {
    from: i32,
    to: Option<(i32, Instant)>,
    pub moving: bool,
}

impl Arrival {
    fn shown(&mut self, number: i32) -> i32 {
        let since = match self.to {
            Some((to, since)) if to == number => since,
            before => {
                self.from = before.map_or(0, |(to, _)| to);
                self.to = Some((number, Instant::now()));
                Instant::now()
            }
        };
        let part = (since.elapsed().as_secs_f32() / ARRIVES.as_secs_f32()).min(1.0);
        self.moving |= part < 1.0;
        let eased = 1.0 - (1.0 - part).powi(3);
        (self.from as f32 + (number - self.from) as f32 * eased).round() as i32
    }
}

pub struct Lists {
    segments: Rc<VecModel<Segment>>,
    areas: Rc<VecModel<ScoreArea>>,
}

impl Lists {
    pub fn new(window: &InterfaceWindow) -> Lists {
        let lists = Lists {
            segments: Rc::default(),
            areas: Rc::default(),
        };
        window
            .global::<Score>()
            .set_segments(ModelRc::from(lists.segments.clone()));
        window.global::<Score>().set_areas(ModelRc::from(lists.areas.clone()));
        lists
    }
}

pub fn number(output: &Output, wait: bool, arrival: &mut Arrival) -> (SharedString, State) {
    let Some(result) = output.find("score") else {
        return (SharedString::new(), State::None);
    };
    let known = !wait && !result.field(1).is_empty();
    let number = result.field(1).parse().unwrap_or(0);
    let shown = if known {
        arrival.shown(number).to_string()
    } else {
        String::new()
    };
    (shown.into(), state_of(result.field(2)))
}

pub fn segments(output: &Output) -> Vec<Segment> {
    let areas: Vec<_> = output.records.iter().filter(|record| record.is("segment")).collect();
    let size = |area: &&crate::jobs::Record| area.field(2).parse().unwrap_or(0.0);
    let sum: f32 = areas.iter().map(size).sum();
    let mut turn = 0.0;
    let mut segments = Vec::new();
    for area in &areas {
        let part = size(area) / sum.max(1.0);
        segments.push(Segment {
            from: turn,
            to: turn + part,
            state: state_of(area.field(3)),
        });
        turn += part;
    }
    segments
}

pub fn arc(from: f32, to: f32) -> SharedString {
    let point = |turn: f32| ((turn * TAU).sin(), -(turn * TAU).cos());
    let (start, end) = (point(from), point(to));
    if to <= from {
        return slint::format!("M {:.5} {:.5} L {:.5} {:.5}", start.0, start.1, end.0, end.1);
    }
    let large = if to - from > 0.5 { 1 } else { 0 };
    slint::format!(
        "M {:.5} {:.5} A 1 1 0 {large} 1 {:.5} {:.5}",
        start.0,
        start.1,
        end.0,
        end.1
    )
}

pub fn describe(
    modules: &Modules,
    choices: &mut Choices,
    arrival: &mut Arrival,
    lists: &Lists,
    window: &InterfaceWindow,
    output: &Output,
) {
    let score = window.global::<Score>();
    arrival.moving = false;
    let result = output.find("score");
    score.set_known(result.is_some());
    let Some(result) = result else {
        return;
    };
    let (number, state) = number(output, false, arrival);
    score.set_number(number);
    score.set_state(state);
    update(&lists.segments, segments(output));
    score.set_text(result.field(3).into());
    score.set_advice(result.field(4).into());
    score.set_checked(result.field(5).into());
    score.set_hint(output.find("hint").map_or("", |hint| hint.field(1)).into());
    let mut areas = Vec::new();
    for area in output.records.iter().filter(|record| record.is("segment")) {
        let cost = match (area.field(3), area.field(6)) {
            ("unknown", _) => String::new(),
            (_, "0") => "0".to_string(),
            (_, cost) => format!("-{cost}"),
        };
        let index = match modules.named(area.field(5)) {
            Some(module) => choices.add(Zone::Page, Some(Action::OpenCheck(module))),
            None => -1,
        };
        areas.push(ScoreArea {
            name: area.field(1).into(),
            state: state_of(area.field(3)),
            text: area.field(4).into(),
            cost: cost.into(),
            index,
        });
    }
    update(&lists.areas, areas);
}

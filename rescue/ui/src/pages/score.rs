use super::shared::{state_of, update};
use super::sheet::Sheet;
use super::{Action, Page};
use crate::jobs::{Output, Record};
use crate::{DisplayKind, Score, ScoreArea, Segment, Zone};
use slint::{ComponentHandle, SharedString};
use std::f32::consts::TAU;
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

fn segments(output: &Output) -> Vec<Segment> {
    let sum: f64 = output.all("segment").map(|area| area.number(2)).sum();
    let mut turn = 0.0;
    let segment = |area: &Record| {
        let from = turn;
        turn += (area.number(2) / sum.max(1.0)) as f32;
        Segment {
            from,
            to: turn,
            state: state_of(area.field(3)),
        }
    };
    output.all("segment").map(segment).collect()
}

pub fn describe(sheet: &mut Sheet, kind: DisplayKind, output: &Output, result: &Record, wait: bool, arrival: &mut Arrival) {
    let score = sheet.window.global::<Score>();
    let number = result.field(1).parse().ok().filter(|_| !wait);
    score.set_number(number.map_or(String::new(), |number| arrival.shown(number).to_string()).into());
    score.set_state(state_of(result.field(2)));
    score.set_text(result.field(3).into());
    score.set_advice(result.field(4).into());
    score.set_checked(result.field(5).into());
    score.set_hint(output.text("hint").unwrap_or("").into());
    let choices = &mut sheet.choices;
    let modules = sheet.modules;
    let area = |area: &Record| ScoreArea {
        name: area.field(1).into(),
        state: state_of(area.field(3)),
        text: area.field(4).into(),
        cost: match (area.field(3), area.field(6)) {
            ("unknown", _) => "".into(),
            (_, "0") => "0".into(),
            (_, cost) => slint::format!("-{cost}"),
        },
        index: match modules.named(area.field(5)) {
            Some(module) => choices.add(Zone::Page, Action::Open(Page::Module(module))),
            None => -1,
        },
    };
    update(score.get_areas(), output.all("segment").map(area).collect(), |areas| score.set_areas(areas));
    update(score.get_segments(), segments(output), |segments| score.set_segments(segments));
    sheet.add_kind(kind);
}

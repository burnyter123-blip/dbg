use super::Action;
use super::shared::state_of;
use super::sheet::Sheet;
use crate::choices::View;
use crate::jobs::{Output, Record};
use crate::platform::picture::white_where;
use crate::{Display, DisplayKind, Hop, Piece, PieceKind, Tone, Zone};
use slint::{Image, ModelRc, VecModel};

const STRIPE_EVERY: u32 = 8;
const STRIPE_WIDTH: u32 = 3;
const MAP_GAP: f32 = 2.0;
const MAP_SMALLEST: f32 = 6.0;

pub fn stripes() -> Image {
    let places = 0..STRIPE_EVERY * STRIPE_EVERY;
    let striped = places.map(|place| (place % STRIPE_EVERY + place / STRIPE_EVERY) % STRIPE_EVERY < STRIPE_WIDTH);
    white_where(STRIPE_EVERY, STRIPE_EVERY, striped.map(|striped| if striped { 255 } else { 0 }))
}

fn percent(text: &str) -> f32 {
    text.parse::<f32>().unwrap_or(0.0).clamp(0.0, 100.0) / 100.0
}

fn display(kind: DisplayKind, name: &str, value: &str) -> Display {
    Display {
        kind,
        name: name.into(),
        value: value.into(),
        ..Default::default()
    }
}

fn run_of<'a>(records: &'a [Record], kind: &str) -> &'a [Record] {
    let count = records.iter().take_while(|record| record.is(kind)).count();
    &records[..count]
}

fn meter(record: &Record) -> Display {
    let kind = if record.is("scale") {
        DisplayKind::Scale
    } else {
        DisplayKind::Meter
    };
    Display {
        measured: !record.field(3).is_empty(),
        part: percent(record.field(3)),
        state: state_of(record.field(4)),
        meaning: record.field(5).into(),
        ..display(kind, record.field(1), record.field(2))
    }
}

fn condition(record: &Record) -> Display {
    Display {
        part: if record.field(1).is_empty() {
            1.0
        } else {
            percent(record.field(1))
        },
        state: state_of(record.field(2)),
        meaning: record.field(4).into(),
        ..display(DisplayKind::Condition, record.field(3), record.field(1))
    }
}

fn map(pieces: &[Record], view: &View) -> Display {
    let bytes = |piece: &Record| piece.field(2).parse().unwrap_or(0.0);
    let sum: f32 = pieces.iter().map(bytes).sum();
    let room = (view.columns - MAP_GAP * pieces.len().saturating_sub(1) as f32) * view.pixels;
    let smallest = MAP_SMALLEST * view.pixels;
    let is_small = |piece: &Record| bytes(piece) / sum * room < smallest;
    let small_ones = pieces.iter().filter(|piece| is_small(piece)).count();
    let large_bytes: f32 = pieces.iter().filter(|piece| !is_small(piece)).map(bytes).sum();
    let room_for_large = room - small_ones as f32 * smallest;
    let mut left = 0.0;
    let piece = |piece: &Record| {
        let (name, used, label) = (piece.field(1), piece.field(5), piece.field(6));
        let width = if is_small(piece) {
            smallest
        } else {
            bytes(piece) / large_bytes * room_for_large
        };
        let from = left;
        left += width + MAP_GAP * view.pixels;
        Piece {
            kind: match piece.field(3) {
                "windows" => PieceKind::Windows,
                "linux" => PieceKind::Linux,
                "data" => PieceKind::Data,
                "boot" => PieceKind::Boot,
                "locked" => PieceKind::Locked,
                "free" => PieceKind::Free,
                _ => PieceKind::Other,
            },
            left: from.round() / view.pixels,
            width: ((from + width).round() - from.round()) / view.pixels,
            measured: !used.is_empty(),
            full: percent(used),
            label: if label.is_empty() { name } else { label }.into(),
            words: piece.field(4).into(),
            used: if used.is_empty() {
                Default::default()
            } else {
                slint::format!("{used}% used")
            },
            name: if label.is_empty() { "" } else { name }.into(),
        }
    };
    let pieces: VecModel<Piece> = pieces.iter().map(piece).collect();
    Display {
        pieces: ModelRc::new(pieces),
        ..display(DisplayKind::Map, "", "")
    }
}

fn way(hops: &[Record]) -> Display {
    let hop = |hop: &Record| Hop {
        name: hop.field(1).into(),
        state: state_of(hop.field(2)),
        value: hop.field(3).into(),
    };
    let hops: VecModel<Hop> = hops.iter().map(hop).collect();
    Display {
        hops: ModelRc::new(hops),
        ..display(DisplayKind::Way, "", "")
    }
}

fn group(record: &Record) -> Display {
    let count = if record.field(2) == "1" {
        "once".to_string()
    } else {
        format!("{} times", record.field(2))
    };
    Display {
        state: state_of(record.field(3)),
        meaning: record.field(4).into(),
        ..display(DisplayKind::Group, record.field(1), &count)
    }
}

fn event(record: &Record, follows: bool) -> Display {
    Display {
        state: state_of(record.field(2)),
        meaning: record.field(4).into(),
        hint: record.field(5).into(),
        follows,
        ..display(DisplayKind::Event, record.field(3), record.field(1))
    }
}

fn entry(record: &Record) -> Display {
    Display {
        state: state_of(record.field(3)),
        meaning: record.field(4).into(),
        ..display(DisplayKind::Entry, record.field(2), record.field(1))
    }
}

fn part(record: &Record) -> Display {
    Display {
        icon: record.field(3).into(),
        ..display(DisplayKind::Part, record.field(1), record.field(2))
    }
}

pub fn describe(sheet: &mut Sheet, output: &Output, running: bool, opened: u32) {
    let records = &output.records;
    let mut hidden = 0;
    let mut shown = true;
    let mut at = 0;
    while at < records.len() {
        let record = &records[at];
        let (first, name, value) = (at <= 1, record.field(1), record.field(2));
        at += 1;
        match record.kind() {
            "part" => {
                sheet.space(if first { 0.0 } else { 24.0 });
                sheet.add(part(record));
            }
            "line" if name.is_empty() => sheet.space(8.0),
            "line" => {
                sheet.mono(name);
                sheet.space(3.0);
            }
            "hint" => {
                sheet.space(14.0);
                sheet.small(name);
            }
            "row" | "good" => sheet.fact(name, value, Tone::Ink),
            "care" => sheet.fact(name, value, Tone::Warn),
            "fail" => sheet.fact(name, value, Tone::Bad),
            "meter" | "scale" => sheet.add(meter(record)),
            "condition" => sheet.add(condition(record)),
            "entry" => sheet.add(entry(record)),
            "group" => {
                sheet.space(if first { 0.0 } else { 16.0 });
                sheet.add(group(record));
            }
            "event" => sheet.add(event(record, records.get(at).is_some_and(|next| next.is("event")))),
            "map" => {
                let pieces = run_of(&records[at..], "piece");
                sheet.add(map(pieces, &sheet.choices.view));
                at += pieces.len();
            }
            "hop" => {
                let hops = run_of(&records[at - 1..], "hop");
                sheet.add(way(hops));
                at += hops.len() - 1;
            }
            "more" => {
                shown = opened >> hidden & 1 == 1;
                let index = sheet.choices.add(Zone::Page, Action::ToggleMore(hidden));
                sheet.add(Display {
                    on: shown,
                    index,
                    ..display(DisplayKind::More, name, "")
                });
                hidden = (hidden + 1).min(31);
            }
            "raw" if shown => sheet.add(display(DisplayKind::Raw, name, value)),
            "progress" if running => {
                sheet.space(8.0);
                sheet.bar(percent(name).into());
                sheet.space(10.0);
                sheet.text(value, Tone::Mute);
                sheet.space(8.0);
            }
            _ => {}
        }
    }
}

use super::Action;
use super::shared::state_of;
use crate::choices::{Choices, View};
use crate::jobs::{Output, Record};
use crate::{Display, DisplayKind, Hop, Piece, PieceKind, Zone};
use slint::{Image, ModelRc, Rgba8Pixel, SharedPixelBuffer, VecModel};

const STRIPE_EVERY: u32 = 8;
const STRIPE_WIDTH: u32 = 3;
const MAP_GAP: f32 = 2.0;
const MAP_SMALLEST: f32 = 6.0;

pub fn stripes() -> Image {
    let mut tile = SharedPixelBuffer::<Rgba8Pixel>::new(STRIPE_EVERY, STRIPE_EVERY);
    for (place, pixel) in tile.make_mut_slice().iter_mut().enumerate() {
        let (column, row) = (place as u32 % STRIPE_EVERY, place as u32 / STRIPE_EVERY);
        let striped = (column + row) % STRIPE_EVERY < STRIPE_WIDTH;
        *pixel = Rgba8Pixel {
            r: 255,
            g: 255,
            b: 255,
            a: if striped { 255 } else { 0 },
        };
    }
    Image::from_rgba8(tile)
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

fn plain(record: &Record) -> Option<Display> {
    let (name, value) = (record.field(1), record.field(2));
    Some(match record.kind() {
        "part" => Display {
            icon: record.field(3).into(),
            ..display(DisplayKind::Part, name, value)
        },
        "line" => display(DisplayKind::Line, name, ""),
        "hint" => display(DisplayKind::Hint, name, ""),
        "row" | "good" => display(DisplayKind::Fact, name, value),
        "care" | "fail" => Display {
            state: state_of(record.kind()),
            ..display(DisplayKind::Fact, name, value)
        },
        "meter" | "scale" => meter(record),
        "condition" => condition(record),
        "entry" => Display {
            state: state_of(record.field(3)),
            meaning: record.field(4).into(),
            ..display(DisplayKind::Entry, value, name)
        },
        "group" => group(record),
        _ => return None,
    })
}

pub fn of(output: &Output, running: bool, opened: u32, choices: &mut Choices) -> Vec<Display> {
    let records = &output.records;
    let mut displays = Vec::new();
    let mut hidden = 0;
    let mut shown = true;
    let mut at = 0;
    while at < records.len() {
        let record = &records[at];
        let first = at <= 1;
        at += 1;
        match record.kind() {
            "map" => {
                let pieces = run_of(&records[at..], "piece");
                displays.push(map(pieces, &choices.view));
                at += pieces.len();
            }
            "hop" => {
                let hops = run_of(&records[at - 1..], "hop");
                displays.push(way(hops));
                at += hops.len() - 1;
            }
            "more" => {
                shown = opened >> hidden & 1 == 1;
                let index = choices.add(Zone::Page, Some(Action::ToggleMore(hidden)));
                displays.push(Display {
                    open: shown,
                    index,
                    ..display(DisplayKind::More, record.field(1), "")
                });
                hidden = (hidden + 1).min(31);
            }
            "raw" if shown => displays.push(display(DisplayKind::Raw, record.field(1), record.field(2))),
            "event" => displays.push(event(record, records.get(at).is_some_and(|next| next.is("event")))),
            "progress" => {
                let newest = output
                    .find("progress")
                    .is_some_and(|newest| std::ptr::eq(newest, record));
                if running && newest {
                    let part = percent(record.field(1));
                    displays.push(Display {
                        part,
                        ..display(DisplayKind::Progress, record.field(2), "")
                    });
                }
            }
            _ => displays.extend(plain(record).map(|display| Display { first, ..display })),
        }
    }
    displays
}

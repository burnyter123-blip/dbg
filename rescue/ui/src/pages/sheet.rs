use super::Action;
use super::places::Shares;
use super::shared::update;
use crate::choices::{Choices, Text};
use crate::jobs::{Output, Record};
use crate::modules::Modules;
use crate::{Display, DisplayKind, InterfaceWindow, Listing, Shell, SkippedFile, Tone, Zone};
use slint::{ComponentHandle, SharedString};

const TOP: f32 = 28.0;
const LEAST_NAME: f32 = 150.0;
const BESIDE_THE_NAMES: f32 = 110.0;

pub struct Sheet<'a> {
    pub window: &'a InterfaceWindow,
    pub modules: &'a Modules,
    pub shares: &'a Shares,
    pub choices: &'a mut Choices,
    pub title: String,
    pub back: bool,
    pub button: Option<(String, bool, Action)>,
    pub top: f32,
    pub least_name: f32,
    rows: Vec<Display>,
}

impl<'a> Sheet<'a> {
    pub fn new(
        window: &'a InterfaceWindow,
        modules: &'a Modules,
        shares: &'a Shares,
        choices: &'a mut Choices,
    ) -> Sheet<'a> {
        Sheet {
            window,
            modules,
            shares,
            choices,
            title: String::new(),
            back: false,
            button: None,
            top: TOP,
            least_name: LEAST_NAME,
            rows: Vec::new(),
        }
    }

    pub fn show(self) {
        let shell = self.window.global::<Shell>();
        shell.set_title(self.title.into());
        shell.set_back(self.back);
        if self.back {
            self.choices.add(Zone::Header, Action::GoBack);
        }
        shell.set_button(self.button.as_ref().map_or("", |(words, _, _)| words).into());
        if let Some((_, main, action)) = self.button {
            shell.set_button_main(main);
            self.choices.add(Zone::Header, action);
        }
        let sheet = self.window.global::<crate::Sheet>();
        sheet.set_top(self.top);
        update(sheet.get_rows(), self.rows, |rows| sheet.set_rows(rows));
    }

    pub fn add(&mut self, display: Display) {
        self.rows.push(display);
    }

    pub fn add_kind(&mut self, kind: DisplayKind) {
        self.add(Display {
            kind,
            ..Default::default()
        });
    }

    pub fn space(&mut self, room: f32) {
        match self.rows.last_mut() {
            Some(above) => above.space += room,
            None => self.top += room,
        }
    }

    pub fn first_step(&mut self, heading: &str, below: impl Into<SharedString>) {
        self.title.clear();
        self.back = false;
        self.heading(heading, below);
    }

    pub fn heading(&mut self, heading: impl Into<SharedString>, below: impl Into<SharedString>) {
        self.add(Display {
            kind: DisplayKind::Heading,
            name: heading.into(),
            value: below.into(),
            ..Default::default()
        });
    }

    fn paragraph(&mut self, kind: DisplayKind, text: impl Into<SharedString>, tone: Tone) {
        self.add(Display {
            kind,
            name: text.into(),
            tone,
            ..Default::default()
        });
    }

    pub fn text(&mut self, text: impl Into<SharedString>, tone: Tone) {
        self.paragraph(DisplayKind::Text, text, tone);
    }

    pub fn small(&mut self, text: impl Into<SharedString>) {
        self.paragraph(DisplayKind::Small, text, Tone::Faint);
    }

    pub fn mono(&mut self, text: impl Into<SharedString>) {
        self.paragraph(DisplayKind::Mono, text, Tone::Mute);
    }

    pub fn file(&mut self, path: impl Into<SharedString>) {
        self.paragraph(DisplayKind::File, path, Tone::Faint);
    }

    pub fn notes(&mut self, output: &Output, kind: &str, tone: Tone) {
        for note in output.all(kind).filter(|note| !note.field(1).is_empty()) {
            self.text(note.field(1), tone);
            self.space(6.0);
        }
    }

    pub fn small_notes(&mut self, output: &Output, above: f32) {
        for note in output.all("note") {
            self.space(above);
            self.small(note.field(1));
        }
    }

    pub fn line(&mut self, name: &str, value: &str, tone: Tone, action: impl Into<Action>) {
        let index = self.choices.add(Zone::Page, action);
        self.add(Display {
            kind: DisplayKind::Choice,
            name: name.into(),
            value: value.into(),
            tone,
            least: self.least_name,
            index,
            ..Default::default()
        });
    }

    pub fn lines<'r, Act: Into<Action>>(
        &mut self,
        records: impl Iterator<Item = (usize, &'r Record)>,
        action: impl Fn(usize) -> Act,
    ) {
        for (number, record) in records {
            self.line(record.field(2), record.field(3), Tone::Mute, action(number));
        }
    }

    pub fn share_lines<Act: Into<Action>>(&mut self, choose: impl Fn(usize) -> Act, open_new: Act) {
        let shares = self.shares;
        for (number, share) in shares.list.output.numbered("share") {
            let (value, tone) = match share.field(4) {
                "lost" => ("does not answer", Tone::Warn),
                _ => (share.field(3), Tone::Mute),
            };
            self.line(share.field(1), value, tone, choose(number));
        }
        self.line("Network share", "on another PC or a NAS", Tone::Mute, open_new);
    }

    pub fn option(&mut self, on: bool, words: &str, more: &str, action: impl Into<Action>) {
        let index = self.choices.add(Zone::Page, action);
        self.add(Display {
            kind: DisplayKind::Option,
            name: words.into(),
            value: more.into(),
            on,
            index,
            ..Default::default()
        });
    }

    pub fn plan_steps(&mut self, output: &Output, kind: &str) {
        self.steps(output, kind, 0);
    }

    pub fn run_steps(&mut self, output: &Output) {
        let count = output.all("step").count();
        self.steps(output, "step", if output.has("ready") { count } else { count.saturating_sub(1) });
    }

    fn steps(&mut self, output: &Output, kind: &str, done: usize) {
        for (number, step) in output.all(kind).enumerate() {
            self.add(Display {
                kind: DisplayKind::Step,
                name: step.field(1).into(),
                value: slint::format!("{}", number + 1),
                on: number < done,
                ..Default::default()
            });
        }
    }

    pub fn field(&mut self, name: &str, text: &Text) {
        let index = self.choices.add_field(text);
        self.add(Display {
            kind: DisplayKind::Field,
            name: name.into(),
            value: text.shown().into(),
            index,
            ..Default::default()
        });
    }

    pub fn status_beside_the_names(&mut self, error: Option<&str>, otherwise: &str) {
        let (status, tone) = error.map_or((otherwise, Tone::Faint), |error| (error, Tone::Bad));
        if !status.is_empty() {
            self.text(status, tone);
            self.move_beside_the_names();
        }
    }

    pub fn move_beside_the_names(&mut self) {
        if let Some(row) = self.rows.last_mut() {
            row.indent = BESIDE_THE_NAMES;
        }
    }

    pub fn button(&mut self, words: &str, main: bool, action: impl Into<Action>) {
        let index = self.choices.add(Zone::Page, action);
        self.add(Display {
            kind: DisplayKind::Button,
            name: words.into(),
            on: main,
            index,
            ..Default::default()
        });
    }

    pub fn buttons<Act: Into<Action>>(&mut self, first_is_main: bool, first: (&str, Act), second: (&str, Act)) {
        self.button(first.0, first_is_main, first.1);
        self.choices.add(Zone::Page, second.1);
        if let Some(row) = self.rows.last_mut() {
            row.value = second.0.into();
        }
    }

    pub fn button_that_waits(&mut self, words: &str) {
        self.add(Display {
            kind: DisplayKind::Button,
            name: words.into(),
            on: true,
            index: -1,
            ..Default::default()
        });
    }

    pub fn fact(&mut self, name: impl Into<SharedString>, value: impl Into<SharedString>, tone: Tone) {
        self.add(Display {
            kind: DisplayKind::Fact,
            name: name.into(),
            value: value.into(),
            tone,
            ..Default::default()
        });
    }

    pub fn bar(&mut self, part: f64) {
        self.add(Display {
            kind: DisplayKind::Bar,
            part: part as f32,
            ..Default::default()
        });
    }

    pub fn left_out(&mut self, skipped: Vec<SkippedFile>) {
        if skipped.is_empty() {
            return;
        }
        self.space(20.0);
        self.text("Left out", Tone::Warn);
        self.space(4.0);
        self.add_kind(DisplayKind::LeftOut);
        let listing = self.window.global::<Listing>();
        update(listing.get_skipped(), skipped, |files| listing.set_skipped(files));
    }
}

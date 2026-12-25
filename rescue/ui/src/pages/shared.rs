use super::places::Shares;
use super::{Action, Page};
use crate::choices::Choices;
use crate::jobs::Job;
use crate::modules::Modules;
use crate::platform::keys::Key;
use crate::{InterfaceWindow, Shell, State, Zone};
use slint::{ComponentHandle, Model, VecModel};

struct Dialog {
    question: String,
    details: String,
    yes: Option<(&'static str, Action)>,
    zone_before: Zone,
}

pub struct Shared {
    pub modules: Modules,
    pub choices: Choices,
    pub shares: Shares,
    pub now: Page,
    dialog: Option<Dialog>,
}

pub trait ModulePage {
    type Action;
    const KIND: &'static str;
    fn new(window: &InterfaceWindow) -> Self;
    fn open(&mut self, shared: &mut Shared);
    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow);
    fn act(&mut self, shared: &mut Shared, action: Self::Action);
    fn go_back(&mut self, shared: &mut Shared) -> bool;
    fn take_key(&mut self, shared: &mut Shared, key: Key) -> bool;
    fn jobs_ended(&mut self, shared: &mut Shared);
    fn disks_changed(&mut self, shared: &mut Shared);
    fn jobs(&mut self) -> Vec<&mut Job>;
}

impl Shared {
    pub fn new(modules: Modules) -> Shared {
        Shared {
            modules,
            choices: Choices::new(),
            shares: Shares::default(),
            now: Page::Start,
            dialog: None,
        }
    }

    pub fn module_of(&self, kind: &str) -> Option<usize> {
        self.modules.list.iter().position(|module| module.kind == kind)
    }

    pub fn is_on(&self, page: Page) -> bool {
        self.now == page && self.dialog.is_none()
    }

    pub fn asks(&self) -> bool {
        self.dialog.is_some()
    }

    pub fn ask(&mut self, question: &str, details: &str, yes: Option<(&'static str, Action)>) {
        let zone_before = self.choices.zone;
        self.dialog = Some(Dialog {
            question: question.to_string(),
            details: details.to_string(),
            yes,
            zone_before,
        });
        self.choices.zone = Zone::Dialog;
        self.choices.focus[Zone::Dialog as usize] = 0;
    }

    pub fn close_dialog(&mut self) {
        if let Some(dialog) = self.dialog.take() {
            self.choices.zone = dialog.zone_before;
        }
    }

    pub fn describe_dialog(&mut self, shell: &Shell) {
        shell.set_asks(self.dialog.is_some());
        let Some(dialog) = &self.dialog else {
            return;
        };
        shell.set_question(dialog.question.as_str().into());
        shell.set_details(dialog.details.as_str().into());
        shell.set_yes(dialog.yes.map_or("", |(words, _)| words).into());
        self.choices.add(Zone::Dialog, Some(Action::CloseDialog));
        if let Some((_, action)) = dialog.yes {
            self.choices.add(Zone::Dialog, Some(action));
        }
    }

    pub fn describe_header(
        &mut self,
        window: &InterfaceWindow,
        title: &str,
        back: Option<Action>,
        button: Option<(&str, bool, Action)>,
    ) {
        describe_header(&mut self.choices, window, title, back, button);
    }
}

pub fn describe_header(
    choices: &mut Choices,
    window: &InterfaceWindow,
    title: &str,
    back: Option<Action>,
    button: Option<(&str, bool, Action)>,
) {
    let shell = window.global::<Shell>();
    shell.set_title(title.into());
    shell.set_back(back.is_some());
    if back.is_some() {
        choices.add(Zone::Header, back);
    }
    shell.set_button(button.map_or("", |(words, _, _)| words).into());
    if let Some((_, main, action)) = button {
        shell.set_button_main(main);
        choices.add(Zone::Header, Some(action));
    }
}

pub fn state_of(word: &str) -> State {
    match word {
        "good" => State::Good,
        "care" => State::Care,
        "fail" => State::Fail,
        "unknown" => State::Unknown,
        _ => State::None,
    }
}

pub fn update<Row: Clone + PartialEq + 'static>(list: &VecModel<Row>, rows: Vec<Row>) {
    while list.row_count() > rows.len() {
        list.remove(list.row_count() - 1);
    }
    for (number, row) in rows.into_iter().enumerate() {
        if number == list.row_count() {
            list.push(row);
        } else if list.row_data(number).as_ref() != Some(&row) {
            list.set_row_data(number, row);
        }
    }
}

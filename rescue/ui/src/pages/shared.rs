use super::places::Shares;
use super::sheet::Sheet;
use super::{Action, Page};
use crate::choices::Choices;
use crate::jobs::Job;
use crate::modules::{Module, Modules, Run};
use crate::{Shell, State, Zone};
use slint::{Model, ModelRc, VecModel};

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
    fn open(&mut self, shared: &mut Shared, shows_run: bool);
    fn describe(&self, sheet: &mut Sheet, module: &Module);
    fn describe_run(&self, sheet: &mut Sheet, run: &Run);
    fn jobs(&mut self) -> Vec<&mut Job>;

    fn shown_run<'a>(&self, module: &'a Module) -> Option<&'a Run> {
        module.unseen_run()
    }

    fn go_back(&mut self, _shared: &mut Shared) -> bool {
        false
    }

    fn jobs_ended(&mut self, _shared: &mut Shared, _appears: bool) {}

    fn disks_changed(&mut self, _shared: &mut Shared) {}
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

    pub fn start(&mut self, arguments: &[&str]) {
        self.close_dialog();
        if let Page::Module(number) = self.now {
            self.modules.start(number, arguments);
        }
    }

    pub fn see_the_end(&mut self) {
        if let Page::Module(number) = self.now {
            let module = &mut self.modules.list[number];
            module.seen_run = module.run;
        }
    }

    pub fn stop(&mut self) {
        self.close_dialog();
        if let Page::Module(number) = self.now {
            self.modules.stop(number);
        }
    }

    pub fn run_appears(&mut self, kind: &str) -> bool {
        let Some(number) = self.modules.of_kind(kind) else {
            return false;
        };
        let module = &mut self.modules.list[number];
        let shown = module.unseen_run().is_some();
        let appears = !std::mem::replace(&mut module.shows_run, shown) && shown;
        if appears && self.is_on(number) {
            self.choices.to_top();
        }
        appears
    }

    pub fn is_on(&self, number: usize) -> bool {
        self.now == Page::Module(number) && !self.asks()
    }

    pub fn asks(&self) -> bool {
        self.dialog.is_some()
    }

    pub fn ask(&mut self, question: &str, details: &str, yes: Option<(&'static str, Action)>) {
        self.dialog = Some(Dialog {
            question: question.to_string(),
            details: details.to_string(),
            yes,
            zone_before: self.choices.zone,
        });
        self.choices.zone = Zone::Dialog;
        self.choices.focus[Zone::Dialog as usize] = 0;
    }

    pub fn ask_to_stop(&mut self, question: &str, details: &str) {
        self.ask(question, details, Some(("Stop", Action::Stop)));
    }

    pub fn close_dialog(&mut self) {
        if let Some(dialog) = self.dialog.take() {
            self.choices.zone = dialog.zone_before;
        }
    }

    pub fn close_late_stop_question(&mut self) {
        let asks_to_stop = matches!(&self.dialog, Some(dialog) if matches!(dialog.yes, Some((_, Action::Stop))));
        if asks_to_stop && !matches!(self.now, Page::Module(number) if self.modules.list[number].now.can_stop()) {
            self.close_dialog();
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
        self.choices.add(Zone::Dialog, Action::CloseDialog);
        if let Some((_, action)) = dialog.yes {
            self.choices.add(Zone::Dialog, action);
        }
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

pub fn update<Row: Clone + PartialEq + 'static>(list: ModelRc<Row>, rows: Vec<Row>, set: impl FnOnce(ModelRc<Row>)) {
    let Some(list) = list.as_any().downcast_ref::<VecModel<Row>>() else {
        set(ModelRc::new(VecModel::from(rows)));
        return;
    };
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

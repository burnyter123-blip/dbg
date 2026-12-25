use super::shared::{Shared, describe_header, update};
use super::{Action, Page, Pages, displays, score};
use crate::modules::Module;
use crate::{Check, Display, InterfaceWindow};
use slint::{ComponentHandle, ModelRc, VecModel};
use std::rc::Rc;

pub struct Lists {
    displays: Rc<VecModel<Display>>,
}

impl Lists {
    pub fn new(window: &InterfaceWindow) -> Lists {
        let lists = Lists {
            displays: Rc::default(),
        };
        window
            .global::<Check>()
            .set_displays(ModelRc::from(lists.displays.clone()));
        lists
    }
}

fn state_of(module: &Module) -> String {
    match module.now.started {
        Some(started) if module.now.running => format!("{}, {} s", module.busy, started.elapsed().as_secs()),
        _ if !module.last.output.is_empty() => String::new(),
        _ if module.last.failed => "It ended without a result. Try it again.".to_string(),
        _ => module.about.clone(),
    }
}

pub fn describe(pages: &mut Pages, window: &InterfaceWindow, number: usize) {
    let Pages {
        shared: Shared { modules, choices, .. },
        arrival,
        lists,
        opened,
        ..
    } = pages;
    let check = window.global::<Check>();
    let module = &modules.list[number];
    let has_result = !module.last.output.is_empty();
    let tells = module.now.running && module.now.output.find("progress").is_some();
    let run = if has_result && !tells {
        &module.last
    } else {
        &module.now
    };
    let quick = module.starts_by("auto");
    let is_score = module.kind == "score";

    let state = if has_result && quick {
        String::new()
    } else {
        state_of(module)
    };
    check.set_state(state.into());
    check.set_is_score(is_score);
    if is_score {
        score::describe(modules, choices, arrival, &lists.score, window, &run.output);
    } else {
        update(
            &lists.check.displays,
            displays::of(&run.output, run.running, *opened, choices),
        );
    }

    let main = module.starts_by("ask") && !has_result && !module.now.running;
    let button = match (module.button.as_str(), module.now.running) {
        ("", _) => None,
        (button, false) => Some((button, main, Action::RunCheck(number))),
        (_, true) if quick => None,
        (_, true) => Some(("Stop", main, Action::StopCheck(number))),
    };
    let back = (module.kind == "check" || is_score).then_some(Action::Open(Page::Start));
    describe_header(choices, window, &module.title, back, button);
}

use super::sheet::Sheet;
use super::{Action, displays, score};
use crate::modules::Module;
use crate::{DisplayKind, Tone};

const TOP: f32 = 24.0;

fn state_of(module: &Module) -> String {
    match module.now.started {
        Some(started) if module.now.running => format!("{}, {} s", module.busy, started.elapsed().as_secs()),
        _ if !module.last.output.is_empty() => String::new(),
        _ if module.last.failed => "It ended without a result. Try it again.".to_string(),
        _ => module.about.clone(),
    }
}

pub fn describe(sheet: &mut Sheet, module: &Module, opened: u32, arrival: &mut score::Arrival) {
    let has_result = !module.last.output.is_empty();
    let tells = module.now.running && module.now.output.has("progress");
    let run = if has_result && !tells { &module.last } else { &module.now };
    let quick = module.starts_by("auto");

    sheet.top = TOP;
    let state = state_of(module);
    if !state.is_empty() && !(has_result && quick) {
        sheet.text(state, Tone::Faint);
        sheet.space(10.0);
    }
    if module.kind != "score" {
        displays::describe(sheet, &run.output, run.running, opened);
    } else if let Some(result) = run.output.find("score") {
        score::describe(sheet, DisplayKind::Score, &run.output, result, false, arrival);
    }
    sheet.space(4.0);

    let main = module.starts_by("ask") && !has_result && !module.now.running;
    sheet.title = module.title.clone();
    sheet.back = module.kind != "page";
    sheet.button = match (module.button.as_str(), module.now.running) {
        ("", _) => None,
        (button, false) => Some((button.to_string(), main, Action::RunCheck)),
        (_, true) if quick => None,
        (_, true) => Some(("Stop".to_string(), main, Action::Stop)),
    };
}

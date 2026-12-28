use super::sheet::Sheet;
use super::{Action, Page, score};
use crate::choices::Choices;
use crate::jobs::Record;
use crate::modules::Module;
use crate::{DisplayKind, Tone, Zone};

const TOP: f32 = 36.0;
const TOP_ON_A_LOW_SCREEN: f32 = 18.0;

fn runs_first(module: &Module) -> bool {
    module.last.output.is_empty() && (module.now.running || (module.run == 0 && module.starts_by("auto")))
}

fn summary_of(module: &Module) -> Option<&Record> {
    let records = &module.last.output.records;
    records.iter().rfind(|record| record.kind().starts_with("summary-"))
}

fn result_of(module: &Module) -> (&str, Tone) {
    let summary = summary_of(module);
    match summary.map(|summary| (summary.kind(), summary.field(1))) {
        Some(("summary-fail", words)) => (words, Tone::Bad),
        Some(("summary-care", words)) => (words, Tone::Warn),
        Some((_, words)) => (words, Tone::Mute),
        None if runs_first(module) => (&module.busy, Tone::Faint),
        None if module.last.failed => ("No result", Tone::Faint),
        None => (&module.idle, Tone::Faint),
    }
}

pub fn describe(sheet: &mut Sheet, arrival: &mut score::Arrival, before_checks: &mut usize) {
    let list = &sheet.modules.list;
    let scored = sheet.modules.named("score").and_then(|number| {
        let output = &list[number].last.output;
        Some((number, output, output.find("score")?))
    });
    let wait = list.iter().any(|module| module.starts_by("auto") && runs_first(module));

    let told = scored.filter(|(_, _, result)| !wait || result.field(1).parse().is_ok_and(|number: i32| number < 90));
    let (heading, below) = match told {
        Some((_, _, result)) => (result.field(3), result.field(4)),
        None => ("Checking this PC", "The results appear here by themselves."),
    };
    sheet.top = if sheet.choices.view.low { TOP_ON_A_LOW_SCREEN } else { TOP };
    sheet.heading(heading, below);
    if let Some((number, output, result)) = scored {
        keep_choice(sheet.choices, before_checks, output.all("segment").count() + 1);
        sheet.choices.add(Zone::Page, Action::Open(Page::Module(number)));
        score::describe(sheet, DisplayKind::Summary, output, result, wait, arrival);
    } else {
        keep_choice(sheet.choices, before_checks, 0);
    }
    for (number, module) in list.iter().enumerate().filter(|(_, module)| module.kind == "check") {
        let (value, tone) = result_of(module);
        sheet.line(&module.words, value, tone, Action::Open(Page::Module(number)));
    }
}

fn keep_choice(choices: &mut Choices, before_checks: &mut usize, now: usize) {
    let focus = &mut choices.focus[Zone::Page as usize];
    if choices.zone == Zone::Page && *focus >= *before_checks {
        *focus = *focus + now - *before_checks;
    }
    *before_checks = now;
}

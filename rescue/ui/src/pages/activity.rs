use super::Pages;
use super::shared::update;
use crate::{Activity, InterfaceWindow};
use slint::{ComponentHandle, ModelRc, SharedString, VecModel};
use std::rc::Rc;

const ROWS: f32 = 22.0;
const MARGINS: f32 = 40.0;

pub fn list(window: &InterfaceWindow) -> Rc<VecModel<SharedString>> {
    let lines = Rc::<VecModel<SharedString>>::default();
    window.global::<Activity>().set_lines(ModelRc::from(lines.clone()));
    lines
}

pub fn describe(pages: &mut Pages) {
    let view = &mut pages.shared.choices.view;
    let most = pages.log.lines.len() as f32 * ROWS + MARGINS - (view.bottom - view.top);
    if view.scroll >= pages.log_end {
        view.scroll = most.max(0.0);
    }
    pages.log_end = most;
    update(
        &pages.lists.activity,
        pages.log.lines.iter().map(SharedString::from).collect(),
    );
}

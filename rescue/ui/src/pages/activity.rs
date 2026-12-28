use super::Pages;
use super::shared::update;
use crate::{Activity, InterfaceWindow};
use slint::{ComponentHandle, SharedString};

const ROWS: f32 = 22.0;
const MARGINS: f32 = 40.0;

pub fn describe(pages: &mut Pages, window: &InterfaceWindow) {
    let view = &mut pages.shared.choices.view;
    let most = pages.log.lines.len() as f32 * ROWS + MARGINS - (view.bottom - view.top);
    if view.scroll >= pages.log_end {
        view.scroll = most.max(0.0);
    }
    pages.log_end = most;
    let activity = window.global::<Activity>();
    let lines = pages.log.lines.iter().map(SharedString::from).collect();
    update(activity.get_lines(), lines, |lines| activity.set_lines(lines));
}

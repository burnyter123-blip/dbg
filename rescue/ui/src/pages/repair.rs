use super::shared::{ModulePage, Shared};
use crate::InterfaceWindow;
use crate::jobs::Job;
use crate::platform::keys::Key;
use slint::ComponentHandle;

#[derive(Clone, Copy)]
pub enum Action {}

pub struct Repair {}

impl ModulePage for Repair {
    type Action = Action;
    const KIND: &'static str = "repair";

    fn new(_window: &InterfaceWindow) -> Repair {
        Repair {}
    }

    fn open(&mut self, _shared: &mut Shared) {}

    fn describe(&mut self, shared: &mut Shared, window: &InterfaceWindow) {
        let layout = window.global::<crate::Repair>();
        if let Some(module) = shared.module_of(Self::KIND).map(|number| &shared.modules.list[number]) {
            layout.set_title(module.title.as_str().into());
            layout.set_about(module.about.as_str().into());
        }
        shared.describe_header(window, "", None, None);
    }

    fn act(&mut self, _shared: &mut Shared, action: Action) {
        match action {}
    }

    fn go_back(&mut self, _shared: &mut Shared) -> bool {
        false
    }

    fn take_key(&mut self, _shared: &mut Shared, _key: Key) -> bool {
        false
    }

    fn jobs_ended(&mut self, _shared: &mut Shared) {}

    fn disks_changed(&mut self, _shared: &mut Shared) {}

    fn jobs(&mut self) -> Vec<&mut Job> {
        Vec::new()
    }
}

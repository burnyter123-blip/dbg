use super::Action;
use super::shared::update;
use crate::choices::{Choices, Text, wipe};
use crate::jobs::{Job, Output, Record};
use crate::{FileEntry, InterfaceWindow, Line, Listing, ShareForm, Step, Tick, Tone, Zone};
use slint::{ComponentHandle, ModelRc, VecModel};
use std::cmp::Ordering;
use std::rc::Rc;

const ADDRESS_ROOM: usize = 256;
const NAME_ROOM: usize = 128;
const PASSWORD_ROOM: usize = 128;

pub fn size_words(bytes: f64, thousand: f64) -> String {
    const UNITS: [&str; 5] = ["bytes", "KB", "MB", "GB", "TB"];
    let (mut size, mut unit) = (bytes, 0);
    while size >= thousand - 0.5 && unit < UNITS.len() - 1 {
        size /= thousand;
        unit += 1;
    }
    if unit > 0 && size < 10.0 {
        format!("{size:.1} {}", UNITS[unit])
    } else {
        format!("{size:.0} {}", UNITS[unit])
    }
}

pub fn line(choices: &mut Choices, name: &str, value: &str, tone: Tone, action: Action) -> Line {
    Line {
        name: name.into(),
        value: value.into(),
        tone,
        index: choices.add(Zone::Page, Some(action)),
    }
}

pub fn steps(output: &Output, kind: &str, planned: bool) -> Vec<Step> {
    let records: Vec<&Record> = output.records.iter().filter(|record| record.is(kind)).collect();
    let ready = output.find("ready").is_some();
    let step = |(number, record): (usize, &&Record)| {
        let is_running_now = !planned && number + 1 == records.len() && !ready;
        Step {
            number: slint::format!("{}", number + 1),
            done: !planned && !is_running_now,
            text: record.field(1).into(),
        }
    };
    records.iter().enumerate().map(step).collect()
}

pub struct Entry {
    pub name: String,
    pub is_folder: bool,
    pub bytes: f64,
    pub note: String,
}

#[derive(Default)]
pub struct Ticks {
    pub paths: Vec<String>,
}

impl Ticks {
    fn covering(&self, path: &str) -> Option<usize> {
        let covers = |ticked: &String| {
            path.strip_prefix(ticked.as_str())
                .is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
        };
        self.paths.iter().position(covers)
    }

    pub fn of(&self, path: &str) -> Tick {
        match self.covering(path) {
            None => Tick::Off,
            Some(tick) if self.paths[tick] == path => Tick::On,
            Some(_) => Tick::OnAbove,
        }
    }

    pub fn toggle(&mut self, path: String) {
        match self.covering(&path) {
            Some(tick) if self.paths[tick] == path => {
                self.paths.swap_remove(tick);
            }
            Some(_) => {}
            None => {
                let inside = format!("{path}/");
                for tick in (0..self.paths.len()).rev() {
                    if self.paths[tick].starts_with(&inside) {
                        self.paths.swap_remove(tick);
                    }
                }
                self.paths.push(path);
            }
        }
    }
}

pub struct Deleted {
    pub device: String,
    pub kind: String,
}

pub struct Folder {
    pub top: String,
    pub path: String,
    pub listing: Job,
    pub entries: Vec<Entry>,
    pub deleted: Option<Deleted>,
    left: String,
    in_sight: Rc<VecModel<FileEntry>>,
}

impl Folder {
    pub fn new(window: &InterfaceWindow) -> Folder {
        let in_sight = Rc::<VecModel<FileEntry>>::default();
        window.global::<Listing>().set_in_sight(ModelRc::from(in_sight.clone()));
        Folder {
            top: String::new(),
            path: String::new(),
            listing: Job::default(),
            entries: Vec::new(),
            deleted: None,
            left: String::new(),
            in_sight,
        }
    }

    fn list(&mut self, choices: &mut Choices) {
        self.entries.clear();
        self.listing = match &self.deleted {
            None => Job::start(&["rescue-copy", "--list", &self.path]),
            Some(Deleted { device, kind }) => {
                let folder = self.path.trim_start_matches('/');
                Job::start(&["rescue-recover", "list", device, kind, folder])
            }
        };
        choices.view.scroll = 0.0;
        choices.focus[Zone::Page as usize] = 0;
    }

    pub fn open(&mut self, choices: &mut Choices, top: &str) {
        self.top = top.to_string();
        self.path = top.to_string();
        self.left.clear();
        self.list(choices);
    }

    pub fn enter(&mut self, choices: &mut Choices, name: &str) {
        self.path = format!("{}/{name}", self.path);
        self.list(choices);
    }

    pub fn leave(&mut self, choices: &mut Choices) -> bool {
        if self.path == self.top {
            return false;
        }
        let (parent, name) = self.path.rsplit_once('/').unwrap_or(("", &self.path));
        self.left = name.to_string();
        self.path = parent.to_string();
        self.list(choices);
        true
    }

    pub fn path_of(&self, entry: &Entry) -> String {
        format!("{}/{}", self.path, entry.name)
    }

    pub fn path_below_top(&self) -> &str {
        &self.path[self.top.len()..]
    }

    pub fn jobs_ended(&mut self, choices: &mut Choices) {
        if self.listing.running || self.listing.output.is_empty() || !self.entries.is_empty() {
            return;
        }
        let listed = self
            .listing
            .output
            .records
            .iter()
            .filter(|record| record.is("folder") || record.is("file"));
        self.entries = listed
            .map(|record| Entry {
                name: record.field(1).to_string(),
                is_folder: record.is("folder"),
                bytes: record.field(2).parse().unwrap_or(0.0),
                note: record.field(3).to_string(),
            })
            .collect();
        self.entries.sort_by(folders_first_then_by_name);
        if let Some(left) = self.entries.iter().position(|entry| entry.name == self.left) {
            choices.focus[Zone::Page as usize] = left;
        }
        self.left.clear();
    }

    fn size_of(&self, entry: &Entry) -> String {
        match (entry.is_folder, entry.note.as_str()) {
            (true, "") => String::new(),
            (true, "1") => "1 file".to_string(),
            (true, count) => format!("{count} files"),
            (false, "partly") => format!("{}, partly overwritten", size_words(entry.bytes, 1000.0)),
            (false, _) => size_words(entry.bytes, 1000.0),
        }
    }

    pub fn describe(
        &self,
        choices: &mut Choices,
        window: &InterfaceWindow,
        tick_of: impl Fn(&Entry) -> Tick,
        action_of: impl Fn(usize) -> Action,
    ) {
        let listing = window.global::<Listing>();
        listing.set_in_sight(ModelRc::from(self.in_sight.clone()));
        let failed = self.listing.output.find("error").is_some();
        let instead = if self.listing.running {
            "Reading the folder"
        } else if failed {
            "This folder cannot be read. Go back and try another one."
        } else if self.entries.is_empty() && self.deleted.is_some() {
            "There are no files of this kind."
        } else if self.entries.is_empty() {
            "This folder is empty."
        } else {
            ""
        };
        listing.set_instead(instead.into());
        listing.set_failed(failed);
        let count = if instead.is_empty() { self.entries.len() } else { 0 };
        let first_index = choices.add_list(Zone::Page, (0..count).map(action_of));
        let in_sight = choices.rows_in_sight(Zone::Page, first_index as usize, count);
        listing.set_count(count as i32);
        listing.set_first_index(first_index);
        listing.set_first_in_sight(in_sight.start as i32);
        let entry = |entry: &Entry| FileEntry {
            name: printable(&entry.name).into(),
            is_folder: entry.is_folder,
            size: self.size_of(entry).into(),
            tick: tick_of(entry),
        };
        update(&self.in_sight, self.entries[in_sight].iter().map(entry).collect());
    }
}

pub fn printable(name: &str) -> String {
    name.chars()
        .map(|letter| if letter.is_control() { '?' } else { letter })
        .collect()
}

fn folders_first_then_by_name(one: &Entry, other: &Entry) -> Ordering {
    let name = |entry: &Entry| entry.name.to_ascii_lowercase().into_bytes();
    other
        .is_folder
        .cmp(&one.is_folder)
        .then_with(|| name(one).cmp(&name(other)))
}

pub struct Shares {
    pub list: Job,
    opening: Job,
    address: Text,
    user: Text,
    password: Text,
}

impl Default for Shares {
    fn default() -> Shares {
        Shares {
            list: Job::default(),
            opening: Job::default(),
            address: Text::with_room(ADDRESS_ROOM),
            user: Text::with_room(NAME_ROOM),
            password: Text::for_secret(PASSWORD_ROOM),
        }
    }
}

impl Shares {
    pub fn jobs(&mut self) -> Vec<&mut Job> {
        vec![&mut self.list, &mut self.opening]
    }

    pub fn look(&mut self) {
        self.list = Job::start(&["rescue-share", "list"]);
    }

    pub fn lines(&self, choices: &mut Choices, choose: impl Fn(usize) -> Action, open_new: Action) -> Vec<Line> {
        let mut lines = Vec::new();
        for (number, share) in self
            .list
            .output
            .records
            .iter()
            .enumerate()
            .filter(|(_, share)| share.is("share"))
        {
            let (value, tone) = match share.field(4) {
                "lost" => ("does not answer", Tone::Warn),
                _ => (share.field(3), Tone::Mute),
            };
            lines.push(line(choices, share.field(1), value, tone, choose(number)));
        }
        lines.push(line(
            choices,
            "Network share",
            "open a folder of another PC or a NAS",
            Tone::Mute,
            open_new,
        ));
        lines
    }

    pub fn begin_form(&mut self, choices: &mut Choices) {
        self.opening = Job::default();
        choices.to_top();
    }

    pub fn describe_form(&self, choices: &mut Choices, window: &InterfaceWindow) {
        let form = window.global::<ShareForm>();
        let error = self.opening.output.find("error");
        form.set_first_index(choices.add_field(Zone::Page, &self.address));
        choices.add_field(Zone::Page, &self.user);
        choices.add_field(Zone::Page, &self.password);
        choices.add(Zone::Page, Some(Action::OpenShare));
        form.set_address(self.address.get().into());
        form.set_user(self.user.get().into());
        form.set_password(self.password.hidden().into());
        form.set_failed(error.is_some());
        let status = match error {
            Some(error) => error.field(1),
            None if self.opening.running => "Opening the share",
            None => "",
        };
        form.set_status(status.into());
    }

    pub fn open(&mut self) {
        if self.opening.running {
            return;
        }
        let (address, user) = (self.address.get(), self.user.get());
        let mut command = vec!["rescue-share", "open", address.as_str()];
        if !user.is_empty() {
            command.push(&user);
        }
        let line = self.password.line();
        self.opening = Job::start_with(&command, Some(&line));
        wipe(line);
    }

    pub fn has_opened(&mut self) -> bool {
        if self.opening.running || self.opening.output.is_empty() {
            return false;
        }
        self.password.wipe();
        let opened = self.opening.output.find("share").is_some();
        if opened {
            self.opening = Job::default();
        }
        opened
    }
}

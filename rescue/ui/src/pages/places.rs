use super::shared::update;
use super::sheet::Sheet;
use super::Action;
use crate::choices::{Choices, Text, wipe};
use crate::jobs::{Job, Record};
use crate::{DisplayKind, FileEntry, Listing, Tick, Zone};
use slint::ComponentHandle;
use std::cmp::Ordering;

const ADDRESS_ROOM: usize = 256;
const NAME_ROOM: usize = 128;
const PASSWORD_ROOM: usize = 128;
const SECONDS_TOLD_IN_MINUTES: f64 = 5400.0;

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

pub fn time_left_words(seconds: f64) -> String {
    if seconds < 60.0 {
        ", less than a minute left".to_string()
    } else if seconds < SECONDS_TOLD_IN_MINUTES {
        format!(", about {:.0} minutes left", seconds / 60.0 + 0.5)
    } else {
        format!(", about {:.1} hours left", seconds / 3600.0)
    }
}

pub fn files_words(count: &str) -> String {
    match count {
        "1" => "1 file".to_string(),
        count => format!("{count} files"),
    }
}

pub struct Entry {
    pub name: String,
    pub is_folder: bool,
    bytes: f64,
    note: String,
}

impl Entry {
    fn new(record: &Record) -> Entry {
        Entry {
            name: record.field(1).to_string(),
            is_folder: record.is("folder"),
            bytes: record.number(2),
            note: record.field(3).to_string(),
        }
    }

    fn size(&self) -> String {
        match (self.is_folder, self.note.as_str()) {
            (true, "") => String::new(),
            (true, count) => files_words(count),
            (false, "partly") => format!("{}, partly overwritten", size_words(self.bytes, 1000.0)),
            (false, _) => size_words(self.bytes, 1000.0),
        }
    }
}

pub struct Deleted {
    pub device: String,
    pub kind: String,
}

#[derive(Default)]
pub struct Folder {
    pub path: String,
    pub listing: Job,
    pub entries: Vec<Entry>,
    pub ticked: Vec<String>,
    pub deleted: Option<Deleted>,
    top: String,
    left: String,
}

impl Folder {
    pub const TOP: f32 = 20.0;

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
        self.ticked.clear();
        self.list(choices);
    }

    pub fn enter(&mut self, choices: &mut Choices, number: usize) {
        self.path = self.path_of(&self.entries[number]);
        self.list(choices);
    }

    pub fn tick_or_enter(&mut self, choices: &mut Choices, number: usize) {
        let entry = &self.entries[number];
        if !entry.is_folder || choices.ticks {
            self.toggle(self.path_of(entry));
        } else {
            self.enter(choices, number);
        }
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

    fn covering(&self, path: &str) -> Option<usize> {
        let covers = |ticked: &String| {
            path.strip_prefix(ticked.as_str())
                .is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
        };
        self.ticked.iter().position(covers)
    }

    fn tick_of(&self, path: &str) -> Tick {
        match self.covering(path) {
            None => Tick::Off,
            Some(tick) if self.ticked[tick] == path => Tick::On,
            Some(_) => Tick::OnAbove,
        }
    }

    fn toggle(&mut self, path: String) {
        match self.covering(&path) {
            Some(tick) if self.ticked[tick] == path => {
                self.ticked.swap_remove(tick);
            }
            Some(_) => {}
            None => {
                let inside = format!("{path}/");
                self.ticked.retain(|ticked| !ticked.starts_with(&inside));
                self.ticked.push(path);
            }
        }
    }

    pub fn jobs_ended(&mut self, choices: &mut Choices) {
        if self.listing.running || self.listing.output.is_empty() || !self.entries.is_empty() {
            return;
        }
        let records = self.listing.output.records.iter();
        let listed = records.filter(|record| record.is("folder") || record.is("file"));
        self.entries = listed.map(Entry::new).collect();
        self.entries.sort_by(folders_first_then_by_name);
        if let Some(left) = self.entries.iter().position(|entry| entry.name == self.left) {
            choices.focus[Zone::Page as usize] = left;
        }
        self.left.clear();
    }

    pub fn describe<Act: Into<Action>>(&self, sheet: &mut Sheet, with_ticks: bool, action: impl Fn(usize) -> Act) {
        let listing = sheet.window.global::<Listing>();
        let failed = self.listing.output.has("error");
        let instead = if self.listing.running {
            "Reading the folder"
        } else if failed {
            "This folder cannot be read."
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
        sheet.choices.add_list((0..count).map(|number| action(number).into()));
        let in_sight = sheet.choices.rows_in_sight();
        listing.set_count(count as i32);
        listing.set_first_in_sight(in_sight.start as i32);
        let entry = |entry: &Entry| FileEntry {
            name: printable(&entry.name).into(),
            is_folder: entry.is_folder,
            size: entry.size().into(),
            tick: if with_ticks { self.tick_of(&self.path_of(entry)) } else { Tick::None },
        };
        let entries = self.entries[in_sight].iter().map(entry).collect();
        update(listing.get_in_sight(), entries, |entries| listing.set_in_sight(entries));
        sheet.add_kind(DisplayKind::Folder);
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

    pub fn begin_form(&mut self, choices: &mut Choices) {
        self.opening = Job::default();
        choices.to_top();
    }

    pub fn describe_form(&self, sheet: &mut Sheet) {
        let below = "Write the address as //server/share. The share stays open until the PC restarts.";
        sheet.heading("Network share", below);
        for (name, text) in [("Address", &self.address), ("Name", &self.user), ("Password", &self.password)] {
            sheet.field(name, text);
            sheet.space(10.0);
        }
        let waiting = if self.opening.running { "Opening the share" } else { "" };
        sheet.status_beside_the_names(self.opening.output.text("error"), waiting);
        sheet.space(8.0);
        sheet.button("Open", true, Action::OpenShare);
        sheet.move_beside_the_names();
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
        let opened = self.opening.output.has("share");
        if opened {
            self.opening = Job::default();
        }
        opened
    }
}

use crate::pages::Action;
use crate::platform::keys::Key;
use crate::{ListPlace, Place, Zone};
use std::cell::RefCell;
use std::rc::Rc;

const ZONES: [Zone; 4] = [Zone::Side, Zone::Header, Zone::Page, Zone::Dialog];
pub const STEP: f32 = 60.0;
const ROWS_BEFORE_THE_FIRST_LAYOUT: usize = 64;

#[derive(Clone, Copy, Default)]
struct Rectangle {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
}

impl Rectangle {
    fn middle(&self) -> (f32, f32) {
        (
            self.x + (self.width / 2.0).floor(),
            self.y + (self.height / 2.0).floor(),
        )
    }

    fn holds(&self, x: f32, y: f32) -> bool {
        x >= self.x && x < self.x + self.width && y >= self.y && y < self.y + self.height
    }
}

#[derive(Clone, Copy)]
struct List {
    first: usize,
    left: f32,
    top_unscrolled: f32,
    width: f32,
    row: f32,
}

#[derive(Default)]
pub struct Places {
    pub scroll_shown: f32,
    zones: [Vec<Rectangle>; 4],
    lists: [Option<List>; 4],
}

impl Places {
    pub fn put(&mut self, place: &Place) {
        let Ok(index) = usize::try_from(place.index) else {
            return;
        };
        let zone = &mut self.zones[place.zone as usize];
        if zone.len() <= index {
            zone.resize(index + 1, Rectangle::default());
        }
        zone[index] = Rectangle {
            x: place.x,
            y: place.y,
            width: place.width,
            height: place.height,
        };
    }
}

impl Places {
    pub fn put_list(&mut self, place: &ListPlace) {
        let Ok(first) = usize::try_from(place.first) else {
            return;
        };
        let scroll = if place.zone == Zone::Page {
            self.scroll_shown
        } else {
            0.0
        };
        self.lists[place.zone as usize] = Some(List {
            first,
            left: place.x,
            top_unscrolled: place.y + scroll,
            width: place.width,
            row: place.row,
        });
    }

    fn list_starting_at(&self, zone: Zone, first: usize) -> Option<List> {
        self.lists[zone as usize].filter(|list| list.first == first)
    }
}

#[derive(Clone, Default)]
pub struct Text {
    letters: Rc<RefCell<String>>,
    room: usize,
}

pub fn wipe(secret: String) {
    let mut bytes = secret.into_bytes();
    unsafe { libc::explicit_bzero(bytes.as_mut_ptr().cast(), bytes.capacity()) };
}

const HIDDEN_LETTER: &str = "\u{2022}";
const MOST_HIDDEN_LETTERS: usize = 80;

impl Text {
    pub fn with_room(room: usize) -> Text {
        Text {
            letters: Rc::default(),
            room,
        }
    }

    pub fn for_secret(room: usize) -> Text {
        Text {
            letters: Rc::new(RefCell::new(String::with_capacity(room))),
            room,
        }
    }

    pub fn wipe(&self) {
        let mut letters = self.letters.borrow_mut();
        let bytes = unsafe { letters.as_mut_vec() };
        bytes.clear();
        unsafe { libc::explicit_bzero(bytes.as_mut_ptr().cast(), bytes.capacity()) };
    }

    pub fn get(&self) -> String {
        self.letters.borrow().clone()
    }

    pub fn line(&self) -> String {
        let letters = self.letters.borrow();
        let mut line = String::with_capacity(letters.len() + 1);
        line.push_str(&letters);
        line.push('\n');
        line
    }

    pub fn set(&self, letters: &str) {
        self.wipe();
        self.letters.borrow_mut().push_str(letters);
    }

    pub fn hidden(&self) -> String {
        HIDDEN_LETTER.repeat(self.letters.borrow().chars().count().min(MOST_HIDDEN_LETTERS))
    }

    fn edit(&self, key: Key, typed: &str) {
        let mut letters = self.letters.borrow_mut();
        if key == Key::Erase {
            letters.pop();
        } else if letters.len() + typed.len() < self.room {
            letters.push_str(typed);
        }
    }
}

enum Item {
    Act(Option<Action>),
    Field(Text),
}

#[derive(Default)]
pub struct View {
    pub top: f32,
    pub bottom: f32,
    pub scroll: f32,
    pub length: f32,
    pub columns: f32,
    pub pixels: f32,
}

pub enum Outcome {
    Nothing,
    Changed,
    Act(Action),
    Back,
}

pub struct Choices {
    pub zone: Zone,
    pub focus: [usize; 4],
    pub view: View,
    pub places: Rc<RefCell<Places>>,
    pub clicked_at: Option<f32>,
    items: [Vec<Item>; 4],
    lists: [Option<(usize, usize)>; 4],
    follow: bool,
}

impl Choices {
    pub fn new() -> Choices {
        Choices {
            zone: Zone::Page,
            focus: [0; 4],
            view: View::default(),
            places: Rc::default(),
            clicked_at: None,
            items: Default::default(),
            lists: [None; 4],
            follow: false,
        }
    }

    pub fn chosen(&self) -> usize {
        self.focus[self.zone as usize]
    }

    pub fn count(&self, zone: Zone) -> usize {
        self.items[zone as usize].len()
    }

    pub fn begin(&mut self) {
        for items in &mut self.items {
            items.clear();
        }
        self.lists = [None; 4];
    }

    pub fn add(&mut self, zone: Zone, action: Option<Action>) -> i32 {
        self.items[zone as usize].push(Item::Act(action));
        self.count(zone) as i32 - 1
    }

    pub fn add_field(&mut self, zone: Zone, text: &Text) -> i32 {
        self.items[zone as usize].push(Item::Field(text.clone()));
        self.count(zone) as i32 - 1
    }

    pub fn add_list(&mut self, zone: Zone, actions: impl Iterator<Item = Action>) -> i32 {
        let first = self.count(zone);
        self.items[zone as usize].extend(actions.map(|action| Item::Act(Some(action))));
        self.lists[zone as usize] = Some((first, self.count(zone) - first));
        first as i32
    }

    pub fn rows_in_sight(&self, zone: Zone, first: usize, count: usize) -> std::ops::Range<usize> {
        let Some(list) = self.places.borrow().list_starting_at(zone, first) else {
            return 0..count.min(ROWS_BEFORE_THE_FIRST_LAYOUT);
        };
        let top = self.view.top + self.view.scroll - list.top_unscrolled;
        let bottom = self.view.bottom + self.view.scroll - list.top_unscrolled;
        let from = ((top / list.row).floor().max(0.0) as usize).min(count);
        let to = ((bottom / list.row).ceil().max(0.0) as usize).min(count);
        from..to
    }

    pub fn to_top(&mut self) {
        self.view.scroll = 0.0;
        self.zone = Zone::Page;
        self.focus[Zone::Page as usize] = 0;
    }

    pub fn end(&mut self) -> bool {
        let before = self.view.scroll;
        let mut again = false;
        for zone in ZONES {
            let (count, focus) = (self.count(zone), &mut self.focus[zone as usize]);
            if *focus >= count && *focus > 0 {
                *focus = count.saturating_sub(1);
                again = true;
            }
        }
        if let (true, Zone::Page, Some(place)) = (self.follow, self.zone, self.place(self.zone, self.chosen())) {
            let margin = 12.0;
            let above = self.view.top + margin - place.y;
            let below = place.y + place.height + margin - self.view.bottom;
            self.view.scroll += if below > 0.0 { below } else { -above.max(0.0) };
        }
        self.follow = false;
        self.keep_scroll_in_page();
        again || before != self.view.scroll
    }

    fn place(&self, zone: Zone, index: usize) -> Option<Rectangle> {
        if index >= self.count(zone) {
            return None;
        }
        let places = self.places.borrow();
        let listed = self.lists[zone as usize].filter(|(first, count)| (*first..first + count).contains(&index));
        if let Some(list) = listed.and_then(|(first, _)| places.list_starting_at(zone, first)) {
            let scroll = if zone == Zone::Page { places.scroll_shown } else { 0.0 };
            let top = list.top_unscrolled - scroll + (index - list.first) as f32 * list.row;
            return Some(Rectangle {
                x: list.left,
                y: top,
                width: list.width,
                height: list.row,
            });
        }
        places.zones[zone as usize].get(index).copied()
    }

    fn chosen_field(&self) -> Option<&Text> {
        match self.items[self.zone as usize].get(self.chosen()) {
            Some(Item::Field(text)) => Some(text),
            _ => None,
        }
    }

    fn go_to_next_field(&mut self, forward: bool) -> bool {
        let next = if forward {
            Some(self.chosen() + 1)
        } else {
            self.chosen().checked_sub(1)
        };
        match next.filter(|next| *next < self.count(self.zone) && self.chosen_field().is_some()) {
            Some(next) => {
                self.focus[self.zone as usize] = next;
                self.follow = true;
                true
            }
            None => false,
        }
    }

    fn keep_scroll_in_page(&mut self) {
        let most = self.view.length - (self.view.bottom - self.view.top);
        self.view.scroll = self.view.scroll.min(most).max(0.0);
    }

    pub fn scroll_by(&mut self, rows: f32) {
        self.view.scroll += rows;
        self.keep_scroll_in_page();
    }

    fn choose(&mut self, zone: Zone, index: usize) {
        self.zone = zone;
        self.focus[zone as usize] = index;
        self.follow = true;
    }

    fn neighbour(&self, key: Key) -> Option<(usize, Rectangle)> {
        let from = self.place(self.zone, self.chosen())?;
        let mut best = None;
        let mut least = 1e9;
        for index in 0..self.count(self.zone) {
            let Some(place) = self.place(self.zone, index) else {
                continue;
            };
            let right = place.middle().0 - from.middle().0;
            let down = place.middle().1 - from.middle().1;
            let same_line = down.abs() < ((place.height + from.height) / 2.0).floor();
            let there = match key {
                Key::Up => down < 0.0 && !same_line,
                Key::Down => down > 0.0 && !same_line,
                Key::Left => same_line && right < 0.0,
                _ => same_line && right > 0.0,
            };
            let vertical = key == Key::Up || key == Key::Down;
            let distance = if vertical {
                down.abs() + (place.x - from.x).abs() / 1000.0
            } else {
                right.abs()
            };
            if index != self.chosen() && there && distance < least {
                best = Some((index, place));
                least = distance;
            }
        }
        best
    }

    fn enter_zone(&mut self, next: Zone) -> bool {
        if self.count(next) == 0 {
            return false;
        }
        self.zone = next;
        if next == Zone::Header {
            self.focus[Zone::Header as usize] = self.count(next) - 1;
        }
        true
    }

    fn leave_zone(&mut self, key: Key) {
        if key == Key::Left && self.zone != Zone::Dialog {
            self.enter_zone(Zone::Side);
        } else if key == Key::Right && self.zone == Zone::Side {
            if !self.enter_zone(Zone::Page) {
                self.enter_zone(Zone::Header);
            }
        } else if key == Key::Up && self.zone == Zone::Page && self.view.scroll == 0.0 {
            self.enter_zone(Zone::Header);
        }
    }

    fn go(&mut self, key: Key) {
        let vertical = key == Key::Up || key == Key::Down;
        let before = self.view.scroll;
        if let Some((index, place)) = self.neighbour(key) {
            let far = self.zone == Zone::Page
                && (place.y > self.view.bottom + STEP || place.y + place.height < self.view.top - STEP);
            if !far {
                self.choose(self.zone, index);
                return;
            }
        }
        if vertical && (self.zone == Zone::Page || self.zone == Zone::Header) {
            if self.zone == Zone::Header && key == Key::Down && self.count(Zone::Page) > 0 {
                self.enter_zone(Zone::Page);
                self.follow = true;
                return;
            }
            self.scroll_by(if key == Key::Up { -STEP } else { STEP });
        }
        if self.view.scroll == before {
            self.leave_zone(key);
        }
    }

    fn next_zone(&mut self, step: usize) {
        if self.zone == Zone::Dialog {
            self.focus[Zone::Dialog as usize] = (self.chosen() + 1) % self.count(Zone::Dialog).max(1);
            return;
        }
        let around = [Zone::Side, Zone::Header, Zone::Page];
        let mut next = self.zone as usize;
        loop {
            next = (next + step) % around.len();
            if self.count(around[next]) > 0 || next == self.zone as usize {
                break;
            }
        }
        self.enter_zone(around[next]);
        self.follow = true;
    }

    pub fn press_key(&mut self, key: Key, typed: &str) -> Outcome {
        self.clicked_at = None;
        if let (Some(field), Key::Text | Key::Space | Key::Erase) = (self.chosen_field(), key) {
            field.edit(key, typed);
            return Outcome::Changed;
        }
        match key {
            Key::Up | Key::Down | Key::Left | Key::Right => self.go(key),
            Key::PageUp | Key::PageDown => {
                let rows = self.view.bottom - self.view.top - STEP;
                self.scroll_by(if key == Key::PageUp { -rows } else { rows });
            }
            Key::First | Key::Last => {
                let last = self.count(self.zone).saturating_sub(1);
                self.focus[self.zone as usize] = if key == Key::First { 0 } else { last };
                self.scroll_by(if key == Key::First { -f32::MAX } else { f32::MAX });
                self.follow = true;
            }
            Key::Next | Key::Previous if self.go_to_next_field(key == Key::Next) => {}
            Key::Next => self.next_zone(2),
            Key::Previous => self.next_zone(1),
            Key::Back | Key::Erase => return Outcome::Back,
            Key::Enter | Key::Space => match self.items[self.zone as usize].get(self.chosen()) {
                Some(Item::Act(Some(action))) => return Outcome::Act(*action),
                Some(_) => self.go(Key::Down),
                None => {}
            },
            Key::Text => return Outcome::Nothing,
        }
        Outcome::Changed
    }

    fn at(&self, x: f32, y: f32) -> Option<(Zone, usize)> {
        let asked = self.count(Zone::Dialog) > 0;
        for zone in ZONES.into_iter().rev() {
            let seen = zone != Zone::Page || (y >= self.view.top && y < self.view.bottom);
            if !seen || (asked && zone != Zone::Dialog) {
                continue;
            }
            for index in (0..self.count(zone)).rev() {
                if self.place(zone, index).is_some_and(|place| place.holds(x, y)) {
                    return Some((zone, index));
                }
            }
        }
        None
    }

    pub fn point(&mut self, x: f32, y: f32) -> bool {
        match self.at(x, y) {
            Some(found) if found != (self.zone, self.chosen()) => {
                self.choose(found.0, found.1);
                self.follow = false;
                true
            }
            _ => false,
        }
    }

    pub fn click(&mut self, x: f32, y: f32) -> Outcome {
        let Some((zone, index)) = self.at(x, y) else {
            return Outcome::Nothing;
        };
        self.choose(zone, index);
        self.follow = false;
        match (&self.items[zone as usize][index], self.place(zone, index)) {
            (Item::Act(Some(action)), Some(place)) => {
                self.clicked_at = Some(x - place.x);
                Outcome::Act(*action)
            }
            _ => Outcome::Changed,
        }
    }
}

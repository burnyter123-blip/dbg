use crate::pages::Action;
use crate::platform::keys::Key;
use crate::{Place, Zone};
use std::cell::RefCell;
use std::rc::Rc;

const ZONES: [Zone; 4] = [Zone::Side, Zone::Header, Zone::Page, Zone::Dialog];
pub const STEP: f32 = 60.0;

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

#[derive(Default)]
pub struct Places {
    zones: [Vec<Rectangle>; 4],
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
    actions: [Vec<Option<Action>>; 4],
    follow: bool,
}

impl Choices {
    pub fn new() -> Choices {
        Choices {
            zone: Zone::Page,
            focus: [0; 4],
            view: View::default(),
            places: Rc::default(),
            actions: Default::default(),
            follow: false,
        }
    }

    pub fn chosen(&self) -> usize {
        self.focus[self.zone as usize]
    }

    pub fn count(&self, zone: Zone) -> usize {
        self.actions[zone as usize].len()
    }

    pub fn begin(&mut self) {
        for actions in &mut self.actions {
            actions.clear();
        }
    }

    pub fn add(&mut self, zone: Zone, action: Option<Action>) -> i32 {
        self.actions[zone as usize].push(action);
        self.count(zone) as i32 - 1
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
        self.places.borrow().zones[zone as usize].get(index).copied()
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
                down.abs() + right.abs() / 1000.0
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

    pub fn press_key(&mut self, key: Key) -> Outcome {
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
            Key::Next => self.next_zone(2),
            Key::Previous => self.next_zone(1),
            Key::Back | Key::Erase => return Outcome::Back,
            Key::Enter | Key::Space => match self.actions[self.zone as usize].get(self.chosen()) {
                Some(Some(action)) => return Outcome::Act(*action),
                Some(None) => self.go(Key::Down),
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
        match self.actions[zone as usize][index] {
            Some(action) => Outcome::Act(action),
            None => Outcome::Changed,
        }
    }
}

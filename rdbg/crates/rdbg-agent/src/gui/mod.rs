//! The status window shown on Windows. Its parts are ordinary Windows controls,
//! so that the keyboard and screen readers work; [`paint`] gives them the look.

mod paint;

use crate::Args;
use paint::{Align, Canvas, Color, Painter, Rect, Theme};
use rdbg_agent::serial::SerialTarget;
use rdbg_agent::{Kind, UiEvent, UiSink, platform};
use std::cell::{Cell, OnceCell, RefCell};
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};
use std::time::Instant;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::DataExchange::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Memory::*;
use windows::Win32::System::Ole::CF_UNICODETEXT;
use windows::Win32::System::SystemInformation::GetLocalTime;
use windows::Win32::UI::Controls::*;
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForWindow};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::{DefSubclassProc, SetWindowSubclass};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, Result, w};

/// What Windows makes of the Enter key.
const ENTER: usize = IDOK.0 as usize;
const ADMIN: usize = 10;
const QUIT: usize = 11;
const LOG: usize = 12;
/// Texts: the status, the line below it, and the values of the card.
const STATUS: usize = 20;
const DETAIL: usize = 21;
const COMPUTER: usize = 22;
const CODE: usize = 23;
const RIGHTS: usize = 24;
const WATCHED: usize = 25;

/// STATIC controls that their parent draws.
const SS_OWNERDRAW: u32 = 13;

const WM_EVENTS: u32 = WM_APP;
const TIMER: usize = 1;
/// Lines the log keeps.
const LOG_LINES: usize = 2000;

const MARGIN: f32 = 16.0;
const ROW: f32 = 44.0;
/// The height of a line of the log at least.
const ENTRY: f32 = 34.0;
const SIZE: (f32, f32) = (540.0, 640.0);
const SMALLEST: (f32, f32) = (460.0, 420.0);

mod glyph {
    pub const CHECK: char = '\u{E73E}';
    pub const CROSS: char = '\u{E711}';
    pub const USB: char = '\u{E88E}';
    pub const EYE: char = '\u{E890}';
    pub const COMPUTER: char = '\u{E977}';
    pub const KEY: char = '\u{E8D7}';
    pub const SHIELD: char = '\u{EA18}';
    pub const INFO: char = '\u{E946}';
    pub const ERROR: char = '\u{EA39}';
    pub const COMMAND: char = '\u{E756}';
    pub const FILE: char = '\u{E8A5}';
    pub const EDIT: char = '\u{E70F}';
    pub const DELETE: char = '\u{E74D}';
}

enum Status {
    Searching,
    Connecting,
    Connected { hub: String, code: String },
    Disconnected(String),
}

struct Entry {
    kind: Kind,
    text: String,
    time: String,
}

/// Where everything is, in units.
struct Layout {
    width: f32,
    badge: Rect,
    status: Rect,
    detail: Rect,
    watched: Rect,
    card: Rect,
    admin: Rect,
    heading: Rect,
    log: Rect,
    hint: Rect,
    quit: Rect,
}

struct Controls {
    admin: HWND,
    quit: HWND,
    log: HWND,
    texts: [(usize, HWND); 6],
}

struct App {
    window: HWND,
    painter: Painter,
    controls: OnceCell<Controls>,
    args: Args,
    elevated: bool,
    computer: String,
    status: RefCell<Status>,
    watched: Cell<bool>,
    entries: RefCell<VecDeque<Entry>>,
    /// The button under the pointer.
    hovered: Cell<HWND>,
    log_brush: Cell<HBRUSH>,
    started: Instant,
    animated: Cell<bool>,
    events: Arc<Mutex<VecDeque<UiEvent>>>,
}

fn mix(over: Color, behind: Color) -> Color {
    let part = |above: f32, below: f32| above * over.a + below * (1.0 - over.a);
    Color { r: part(over.r, behind.r), g: part(over.g, behind.g), b: part(over.b, behind.b), a: 1.0 }
}

fn has(state: ODS_FLAGS, flag: ODS_FLAGS) -> bool {
    state.0 & flag.0 != 0
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

fn send(window: HWND, message: u32, w: usize, l: isize) -> isize {
    unsafe { SendMessageW(window, message, Some(WPARAM(w)), Some(LPARAM(l))) }.0
}

fn client(window: HWND) -> RECT {
    let mut area = RECT::default();
    let _ = unsafe { GetClientRect(window, &mut area) };
    area
}

fn window_text(window: HWND) -> String {
    let mut text = [0u16; 512];
    let length = unsafe { GetWindowTextW(window, &mut text) };
    String::from_utf16_lossy(&text[..length as usize])
}

fn relaunch_args(args: &Args) -> String {
    match &args.serial {
        SerialTarget::Path(path) => format!("--serial \"{path}\""),
        SerialTarget::Detect => "--serial".to_string(),
    }
}

impl App {
    fn layout(&self) -> Layout {
        let (area, scale) = (client(self.window), self.painter.scale.get());
        let (width, height) = (area.right as f32 / scale, area.bottom as f32 / scale);
        let inner = width - 2.0 * MARGIN;
        let badge = Rect::new(MARGIN, 14.0, 48.0, 48.0);
        let beside = badge.x + badge.w + 14.0;
        let mut y = 78.0;
        let mut block = |height: f32, shown: bool| {
            let area = Rect::new(MARGIN, y, inner, if shown { height } else { 0.0 });
            if shown {
                y += height + 8.0;
            }
            area
        };
        let watched = block(48.0, self.watched.get());
        let card = block(3.0 * ROW, true);
        let heading = Rect::new(MARGIN, y + 6.0, inner, 24.0);
        let quit = Rect::new(width - MARGIN - 96.0, height - MARGIN - 32.0, 96.0, 32.0);
        let top = heading.y + heading.h + 6.0;
        Layout {
            width,
            badge,
            status: Rect::new(beside, 14.0, width - MARGIN - beside, 28.0),
            detail: Rect::new(beside, 42.0, width - MARGIN - beside, 20.0),
            watched,
            card,
            admin: Rect::new(card.x + card.w - 12.0 - 206.0, card.y + 2.0 * ROW + 6.0, 206.0, 32.0),
            heading,
            log: Rect::new(MARGIN, top, inner, (quit.y - 12.0 - top).max(0.0)),
            hint: Rect::new(MARGIN, quit.y, quit.x - MARGIN - 8.0, 32.0),
            quit,
        }
    }

    /// The value of a row of the card, right of its name.
    fn value_area(&self, layout: &Layout, row: usize) -> Rect {
        let x = layout.card.x + 172.0;
        let right = if row == 2 && !self.elevated { layout.admin.x - 8.0 } else { layout.card.x + layout.card.w - 16.0 };
        Rect::new(x, layout.card.y + row as f32 * ROW, right - x, ROW)
    }

    fn status_text(&self) -> String {
        match &*self.status.borrow() {
            Status::Searching => "Waiting for the dongle".into(),
            Status::Connecting => "Waiting for the app".into(),
            Status::Connected { hub, .. } => format!("Connected to {hub}"),
            Status::Disconnected(_) => "Not connected".into(),
        }
    }

    fn detail_text(&self) -> String {
        match &*self.status.borrow() {
            Status::Searching => "Plug it in, and keep it plugged in while you work.".into(),
            Status::Connecting => "The dongle is ready. Connect to it in the app.".into(),
            Status::Connected { .. } => "This PC can now be controlled from there.".into(),
            Status::Disconnected(why) => why.clone(),
        }
    }

    fn watched_text(&self) -> String {
        match &*self.status.borrow() {
            Status::Connected { hub, .. } => format!("{hub} is watching this screen"),
            _ => "This screen is being watched".into(),
        }
    }

    fn code_text(&self) -> String {
        match &*self.status.borrow() {
            Status::Connected { code, .. } => code.clone(),
            _ => "Shown once connected".into(),
        }
    }

    fn rights_text(&self) -> &'static str {
        if self.elevated { "Yes" } else { "No" }
    }

    fn text_of(&self, id: usize) -> String {
        match id {
            STATUS => self.status_text(),
            DETAIL => self.detail_text(),
            COMPUTER => format!("This PC: {}", self.computer),
            CODE => format!("Session code: {}", self.code_text()),
            RIGHTS => format!("Administrator: {}", self.rights_text()),
            _ => self.watched_text(),
        }
    }

    /// Everything but the buttons and the log.
    fn draw_page(&self, canvas: &Canvas) {
        let (layout, theme, fonts) = (self.layout(), canvas.theme, canvas.fonts());
        self.draw_badge(canvas, layout.badge);
        canvas.text(&self.status_text(), &fonts.subtitle, layout.status, theme.text, Align::Left);
        canvas.text(&self.detail_text(), &fonts.body, layout.detail, theme.text_secondary, Align::Left);

        if self.watched.get() {
            let bar = layout.watched;
            canvas.fill(bar, 4.0, theme.caution_fill);
            canvas.stroke(bar, 4.0, theme.card_stroke, 1.0);
            canvas.icon(glyph::EYE, Rect::new(bar.x + 12.0, bar.y, 24.0, bar.h), theme.caution);
            let text = Rect::new(bar.x + 48.0, bar.y, bar.w - 64.0, bar.h);
            canvas.text(&self.watched_text(), &fonts.body_strong, text, theme.text, Align::Left);
        }

        self.draw_card(canvas, layout.card);
        let rows = [
            (glyph::COMPUTER, "This PC", self.computer.clone()),
            (glyph::KEY, "Session code", self.code_text()),
            (glyph::SHIELD, "Administrator", self.rights_text().to_string()),
        ];
        let connected = matches!(*self.status.borrow(), Status::Connected { .. });
        for (index, (icon, name, value)) in rows.iter().enumerate() {
            let y = layout.card.y + index as f32 * ROW;
            if index > 0 {
                canvas.line(layout.card.x + 1.0, y, layout.card.w - 2.0, theme.card_stroke);
            }
            canvas.icon(*icon, Rect::new(layout.card.x + 12.0, y, 24.0, ROW), theme.text);
            let label = Rect::new(layout.card.x + 48.0, y, 120.0, ROW);
            canvas.text(name, &fonts.body, label, theme.text, Align::Left);
            let color = if index == 1 && connected { theme.text } else { theme.text_secondary };
            let font = if index == 1 && connected { &fonts.body_strong } else { &fonts.body };
            canvas.text(value, font, self.value_area(&layout, index), color, Align::Left);
        }

        canvas.text("Activity", &fonts.body_strong, layout.heading, theme.text, Align::Left);
        canvas.fill(layout.log, 8.0, self.log_color());
        canvas.stroke(layout.log, 8.0, theme.card_stroke, 1.0);
        if self.entries.borrow().is_empty() {
            let text = "Everything that is done on this PC appears here.";
            canvas.text(text, &fonts.body, layout.log.inset(16.0), theme.text_secondary, Align::Center);
        }
        canvas.text("Closing this window ends the connection.", &fonts.caption, layout.hint, theme.text_secondary, Align::Left);
    }

    fn draw_card(&self, canvas: &Canvas, area: Rect) {
        canvas.fill(area, 8.0, canvas.theme.card);
        canvas.stroke(area, 8.0, canvas.theme.card_stroke, 1.0);
    }

    fn draw_badge(&self, canvas: &Canvas, area: Rect) {
        let theme = canvas.theme;
        match &*self.status.borrow() {
            Status::Connected { .. } => {
                canvas.circle(area, theme.accent);
                canvas.icon_large(glyph::CHECK, area, theme.on_accent);
            }
            Status::Disconnected(_) => {
                canvas.circle(area, theme.control);
                canvas.icon_large(glyph::CROSS, area, theme.critical);
            }
            Status::Searching | Status::Connecting => {
                canvas.stroke(area, area.w / 2.0, theme.control_stroke, 3.0);
                // A quarter of a ring stands still where nothing should move.
                let turns = if self.animated.get() { self.started.elapsed().as_secs_f32() } else { 0.0 };
                let length = 0.25 + if self.animated.get() { 0.15 * (turns * 2.0).sin() } else { 0.0 };
                canvas.arc(area, turns * 0.7 % 1.0, length, theme.accent, 3.0);
                canvas.icon_large(glyph::USB, area, theme.text);
            }
        }
    }

    /// The log is opaque: Windows draws parts of it.
    fn log_color(&self) -> Color {
        let theme = self.painter.theme.get();
        mix(theme.card, theme.solid)
    }

    fn draw_button(&self, canvas: &Canvas, id: usize, window: HWND, state: ODS_FLAGS) {
        let (layout, theme, fonts) = (self.layout(), canvas.theme, canvas.fonts());
        let (area, text) = match id {
            ADMIN => (layout.admin, "Restart as administrator"),
            _ => (layout.quit, "Quit"),
        };
        let pressed = has(state, ODS_SELECTED);
        let hovered = self.hovered.get() == window;
        let (fill, color) = if pressed {
            (theme.control_pressed, theme.text_secondary)
        } else if hovered {
            (theme.control_hover, theme.text)
        } else {
            (theme.control, theme.text)
        };
        canvas.fill(area, 4.0, fill);
        let edge = if theme.high_contrast && hovered { theme.accent } else { theme.control_stroke };
        canvas.stroke(area, 4.0, edge, 1.0);
        if !pressed && !theme.high_contrast {
            let below = Rect::new(area.x + 3.0, area.y + area.h - 1.0, area.w - 6.0, 1.0);
            canvas.fill(below, 0.0, theme.control_stroke_bottom);
        }
        if id == ADMIN {
            canvas.icon(glyph::SHIELD, Rect::new(area.x + 10.0, area.y, 20.0, area.h), color);
            canvas.text(text, &fonts.body, Rect::new(area.x + 36.0, area.y, area.w - 44.0, area.h), color, Align::Left);
        } else {
            canvas.text(text, &fonts.body, area, color, Align::Center);
        }
        if has(state, ODS_FOCUS) && !has(state, ODS_NOFOCUSRECT) {
            canvas.stroke(area, 4.0, theme.text, 2.0);
        }
    }

    fn entry_text_area(&self, width: f32) -> Rect {
        Rect::new(40.0, 7.0, width - 40.0 - 76.0, 0.0)
    }

    fn entry_height(&self, index: usize) -> u32 {
        let entries = self.entries.borrow();
        let Some(entry) = entries.get(index) else { return 1 };
        let Some(controls) = self.controls.get() else { return 1 };
        let scale = self.painter.scale.get();
        let width = self.entry_text_area(client(controls.log).right as f32 / scale).w;
        let (_, height) = self.painter.measure(&entry.text, self.entry_font(entry.kind), width, true);
        // More is not possible in a list of Windows.
        (((height + 14.0).max(ENTRY) * scale).ceil() as u32).min(255)
    }

    fn entry_font(&self, kind: Kind) -> &windows::Win32::Graphics::DirectWrite::IDWriteTextFormat {
        match kind {
            Kind::Command => &self.painter.fonts.log,
            _ => &self.painter.fonts.body,
        }
    }

    fn draw_entry(&self, item: &DRAWITEMSTRUCT) {
        let entries = self.entries.borrow();
        let Some(entry) = entries.get(item.itemID as usize) else { return };
        let scale = self.painter.scale.get();
        let unit = |pixels: i32| pixels as f32 / scale;
        let row = Rect::new(0.0, unit(item.rcItem.top), unit(item.rcItem.right), unit(item.rcItem.bottom - item.rcItem.top));
        let _ = self.painter.paint(item.hDC, item.rcItem, (0, 0), |canvas| {
            let theme = canvas.theme;
            canvas.fill(row, 0.0, self.log_color());
            let inside = Rect::new(row.x + 4.0, row.y + 1.0, row.w - 8.0, row.h - 2.0);
            let selected = has(item.itemState, ODS_SELECTED);
            if selected {
                canvas.fill(inside, 4.0, theme.subtle);
                canvas.fill(Rect::new(inside.x, row.y + row.h / 2.0 - 8.0, 3.0, 16.0), 1.5, theme.accent);
            }
            if has(item.itemState, ODS_FOCUS) && !has(item.itemState, ODS_NOFOCUSRECT) {
                canvas.stroke(inside, 4.0, theme.text, 1.0);
            }
            let (icon, color) = match entry.kind {
                Kind::Note => (glyph::INFO, theme.text_secondary),
                Kind::Problem | Kind::Failed => (glyph::ERROR, theme.critical),
                Kind::Command => (glyph::COMMAND, theme.text),
                Kind::Done => (glyph::CHECK, theme.success),
                Kind::Read => (glyph::FILE, theme.text),
                Kind::Write => (glyph::EDIT, theme.text),
                Kind::Delete => (glyph::DELETE, theme.critical),
            };
            canvas.icon(icon, Rect::new(12.0, row.y, 20.0, ENTRY), color);
            let mut text = self.entry_text_area(row.w);
            let font = self.entry_font(entry.kind);
            let (_, height) = self.painter.measure(&entry.text, font, text.w, true);
            (text.y, text.h) = (row.y + ((row.h - height) / 2.0).max(text.y), row.h);
            let quiet = matches!(entry.kind, Kind::Note | Kind::Done);
            let color = if quiet { theme.text_secondary } else { theme.text };
            canvas.paragraph(&entry.text, font, text, color);
            let time = Rect::new(row.w - 72.0, row.y, 60.0, ENTRY);
            canvas.text(&entry.time, &canvas.fonts().caption, time, theme.text_secondary, Align::Right);
        });
    }

    fn pixels(&self, units: f32) -> i32 {
        (units * self.painter.scale.get()).round() as i32
    }

    fn place(&self, window: HWND, area: Rect, shown: bool) {
        let (x, y) = (self.pixels(area.x), self.pixels(area.y));
        let (right, bottom) = (self.pixels(area.x + area.w), self.pixels(area.y + area.h));
        let show = if shown { SWP_SHOWWINDOW } else { SWP_HIDEWINDOW };
        let flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOCOPYBITS | show;
        let _ = unsafe { SetWindowPos(window, None, x, y, right - x, bottom - y, flags) };
    }

    fn arrange(&self) {
        let Some(controls) = self.controls.get() else { return };
        let layout = self.layout();
        self.place(controls.admin, layout.admin, !self.elevated);
        self.place(controls.quit, layout.quit, true);
        for (id, window) in controls.texts {
            let area = match id {
                STATUS => layout.status,
                DETAIL => layout.detail,
                COMPUTER => self.value_area(&layout, 0),
                CODE => self.value_area(&layout, 1),
                RIGHTS => self.value_area(&layout, 2),
                _ => Rect::new(layout.watched.x + 48.0, layout.watched.y + 4.0, layout.watched.w - 64.0, 40.0),
            };
            // Leaves the lines of the card to the page.
            self.place(window, Rect::new(area.x, area.y + 2.0, area.w, area.h - 4.0), id != WATCHED || self.watched.get());
        }
        let (width, at_end) = (client(controls.log).right, self.log_at_end());
        self.place(controls.log, Rect::new(layout.log.x + 2.0, layout.log.y + 6.0, layout.log.w - 4.0, layout.log.h - 12.0), !self.entries.borrow().is_empty());
        if client(controls.log).right != width {
            self.measure_entries();
        }
        if at_end {
            self.show_last_entry();
        }
        self.redraw();
    }

    /// Lines break elsewhere when the width or the scale changes.
    fn measure_entries(&self) {
        let Some(controls) = self.controls.get() else { return };
        let at_end = self.log_at_end();
        send(controls.log, WM_SETREDRAW, 0, 0);
        let count = self.entries.borrow().len();
        for index in 0..count {
            send(controls.log, LB_SETITEMHEIGHT, index, self.entry_height(index) as isize);
        }
        if at_end {
            self.show_last_entry();
        }
        send(controls.log, WM_SETREDRAW, 1, 0);
    }

    fn show_last_entry(&self) {
        let (Some(controls), count) = (self.controls.get(), self.entries.borrow().len()) else { return };
        if count > 0 {
            send(controls.log, LB_SETTOPINDEX, count - 1, 0);
        }
    }

    fn log_at_end(&self) -> bool {
        let Some(controls) = self.controls.get() else { return true };
        let count = self.entries.borrow().len();
        let mut last = RECT::default();
        count == 0
            || send(controls.log, LB_GETITEMRECT, count - 1, &raw mut last as isize) != -1
                && last.bottom <= client(controls.log).bottom + 2
    }

    fn redraw(&self) {
        let _ = unsafe { RedrawWindow(Some(self.window), None, None, RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN) };
    }

    fn log(&self, kind: Kind, line: &str) {
        let Some(controls) = self.controls.get() else { return };
        let line = line.trim();
        let text = match (kind, line.strip_prefix("exit ")) {
            (Kind::Done, _) => "Finished".to_string(),
            (Kind::Failed, Some(code)) => format!("Failed with exit code {code}"),
            _ => line.strip_prefix("> ").unwrap_or(line).to_string(),
        };
        let now = unsafe { GetLocalTime() };
        let time = format!("{:02}:{:02}:{:02}", now.wHour, now.wMinute, now.wSecond);
        let at_end = self.log_at_end();
        if self.entries.borrow().len() >= LOG_LINES {
            self.entries.borrow_mut().pop_front();
            send(controls.log, LB_DELETESTRING, 0, 0);
        }
        let spoken = wide(&text);
        self.entries.borrow_mut().push_back(Entry { kind, text, time });
        send(controls.log, LB_ADDSTRING, 0, spoken.as_ptr() as isize);
        if self.entries.borrow().len() == 1 {
            self.arrange();
        }
        if at_end {
            self.show_last_entry();
        }
    }

    fn event(&self, event: UiEvent) {
        match event {
            UiEvent::Searching => {
                self.status.replace(Status::Searching);
            }
            UiEvent::Connecting(_) => {
                self.status.replace(Status::Connecting);
            }
            UiEvent::Connected { hub, addr, fingerprint } => {
                self.log(Kind::Note, &format!("Connected to {hub} ({addr})"));
                self.status.replace(Status::Connected { hub, code: fingerprint });
            }
            UiEvent::Watched(watched) => {
                self.watched.set(watched);
                self.log(Kind::Note, if watched { "The screen is being watched" } else { "The screen is no longer watched" });
                self.arrange();
            }
            UiEvent::Disconnected(why) => {
                self.log(Kind::Note, &format!("Disconnected: {why}"));
                self.status.replace(Status::Disconnected(why));
            }
            UiEvent::Log(kind, line) => return self.log(kind, &line),
        }
        self.status_changed();
    }

    fn status_changed(&self) {
        let title = wide(&format!("rdbg - {}", self.status_text()));
        let _ = unsafe { SetWindowTextW(self.window, PCWSTR(title.as_ptr())) };
        if let Some(controls) = self.controls.get() {
            for (id, window) in controls.texts {
                let text = self.text_of(id);
                if window_text(window) != text {
                    let _ = unsafe { SetWindowTextW(window, PCWSTR(wide(&text).as_ptr())) };
                }
            }
        }
        let moving = matches!(*self.status.borrow(), Status::Searching | Status::Connecting);
        unsafe {
            if moving && self.animated.get() {
                SetTimer(Some(self.window), TIMER, 33, None);
            } else {
                let _ = KillTimer(Some(self.window), TIMER);
            }
        }
        let layout = self.layout();
        let end = layout.card.y + layout.card.h;
        self.invalidate(Rect::new(0.0, 0.0, layout.width, end));
    }

    fn invalidate(&self, area: Rect) {
        let area = RECT {
            left: self.pixels(area.x) - 1,
            top: self.pixels(area.y) - 1,
            right: self.pixels(area.x + area.w) + 1,
            bottom: self.pixels(area.y + area.h) + 1,
        };
        let _ = unsafe { RedrawWindow(Some(self.window), Some(&area), None, RDW_INVALIDATE | RDW_ALLCHILDREN) };
    }

    /// Takes over the colours and the scale of Windows.
    fn dress(&self) {
        let theme = Theme::current();
        self.painter.theme.set(theme);
        self.painter.mica.set(paint::dress(self.window, &theme));
        self.animated.set(paint::animations());
        let brush = unsafe { CreateSolidBrush(paint::gdi_color(self.log_color(), theme.solid)) };
        let old = self.log_brush.replace(brush);
        if let Some(controls) = self.controls.get() {
            let bars = if theme.dark && !theme.high_contrast { w!("DarkMode_Explorer") } else { w!("Explorer") };
            let _ = unsafe { SetWindowTheme(controls.log, bars, None) };
        }
        let _ = unsafe { DeleteObject(old.into()) };
    }

    fn create_controls(&self) -> Result<()> {
        let child = |class, text: &str, style: u32, id: usize, extended| unsafe {
            CreateWindowExW(
                extended,
                class,
                PCWSTR(wide(text).as_ptr()),
                WS_CHILD | WINDOW_STYLE(style),
                0,
                0,
                0,
                0,
                Some(self.window),
                Some(HMENU(id as *mut _)),
                None,
                None,
            )
        };
        let plain = WINDOW_EX_STYLE(0);
        let button = |text, id| -> Result<HWND> {
            let window = child(w!("BUTTON"), text, WS_TABSTOP.0 | BS_OWNERDRAW as u32, id, plain)?;
            let _ = unsafe { SetWindowSubclass(window, Some(control_proc), id, self as *const Self as usize) };
            Ok(window)
        };
        let mut texts = [(0, HWND::default()); 6];
        for (slot, id) in texts.iter_mut().zip([STATUS, DETAIL, WATCHED, COMPUTER, CODE, RIGHTS]) {
            *slot = (id, child(w!("STATIC"), &self.text_of(id), SS_OWNERDRAW, id, plain)?);
        }
        let admin = button("Restart as administrator", ADMIN)?;
        let list = LBS_OWNERDRAWVARIABLE | LBS_HASSTRINGS | LBS_NOINTEGRALHEIGHT | LBS_EXTENDEDSEL;
        let log = child(w!("LISTBOX"), "Activity", (WS_TABSTOP | WS_VSCROLL).0 | list as u32, LOG, WS_EX_LAYERED)?;
        // Windows draws in it without opacity. Layered, it is opaque even in
        // front of Mica.
        unsafe {
            let _ = SetLayeredWindowAttributes(log, COLORREF(0), 255, LWA_ALPHA);
            let _ = SetWindowSubclass(log, Some(control_proc), LOG, self as *const Self as usize);
        }
        let quit = button("Quit", QUIT)?;
        let _ = self.controls.set(Controls { admin, quit, log, texts });
        Ok(())
    }

    fn command(&self, id: usize) {
        let Some(controls) = self.controls.get() else { return };
        match id {
            // Enter arrives here from wherever the focus is.
            ENTER => match unsafe { GetFocus() } {
                focus if focus == controls.quit => self.command(QUIT),
                focus if focus == controls.admin => self.command(ADMIN),
                _ => {}
            },
            ADMIN => {
                if platform::relaunch_elevated(&relaunch_args(&self.args)) {
                    unsafe { PostQuitMessage(0) };
                }
            }
            QUIT => unsafe { PostQuitMessage(0) },
            _ => {}
        }
    }

    fn copy_entries(&self, log: HWND) {
        let entries = self.entries.borrow();
        let lines: Vec<String> = entries
            .iter()
            .enumerate()
            .filter(|(index, _)| send(log, LB_GETSEL, *index, 0) > 0)
            .map(|(_, entry)| format!("{}  {}", entry.time, entry.text))
            .collect();
        if lines.is_empty() {
            return;
        }
        let text = wide(&lines.join("\r\n"));
        unsafe {
            if OpenClipboard(Some(self.window)).is_err() {
                return;
            }
            let _ = EmptyClipboard();
            if let Ok(memory) = GlobalAlloc(GMEM_MOVEABLE, text.len() * 2) {
                let to = GlobalLock(memory).cast::<u16>();
                if !to.is_null() {
                    to.copy_from_nonoverlapping(text.as_ptr(), text.len());
                    let _ = GlobalUnlock(memory);
                    let _ = SetClipboardData(CF_UNICODETEXT.0 as u32, Some(HANDLE(memory.0)));
                }
            }
            let _ = CloseClipboard();
        }
    }

    fn message(&self, message: u32, w: WPARAM, l: LPARAM) -> Option<LRESULT> {
        match message {
            WM_EVENTS => {
                let events: Vec<UiEvent> = self.events.lock().unwrap().drain(..).collect();
                for event in events {
                    self.event(event);
                }
            }
            WM_PAINT => {
                let mut paint = PAINTSTRUCT::default();
                let dc = unsafe { BeginPaint(self.window, &mut paint) };
                let _ = self.painter.paint(dc, paint.rcPaint, (0, 0), |canvas| self.draw_page(canvas));
                let _ = unsafe { EndPaint(self.window, &paint) };
            }
            WM_ERASEBKGND => return Some(LRESULT(1)),
            WM_DRAWITEM => {
                let item = unsafe { &*(l.0 as *const DRAWITEMSTRUCT) };
                if item.CtlID as usize == LOG {
                    self.draw_entry(item);
                    return Some(LRESULT(1));
                }
                let mut corner = [POINT::default()];
                unsafe { MapWindowPoints(Some(item.hwndItem), Some(self.window), &mut corner) };
                let origin = (corner[0].x, corner[0].y);
                let _ = self.painter.paint(item.hDC, client(item.hwndItem), origin, |canvas| {
                    self.draw_page(canvas);
                    if item.CtlType == ODT_BUTTON {
                        self.draw_button(canvas, item.CtlID as usize, item.hwndItem, item.itemState);
                    }
                });
                return Some(LRESULT(1));
            }
            WM_MEASUREITEM => {
                let item = unsafe { &mut *(l.0 as *mut MEASUREITEMSTRUCT) };
                item.itemHeight = self.entry_height(item.itemID as usize);
                return Some(LRESULT(1));
            }
            WM_CTLCOLORLISTBOX => return Some(LRESULT(self.log_brush.get().0 as isize)),
            WM_COMMAND => {
                let (id, code) = (w.0 & 0xffff, (w.0 >> 16) as u32);
                if code == BN_CLICKED {
                    self.command(id);
                }
            }
            WM_TIMER => self.invalidate(self.layout().badge),
            WM_SIZE => self.arrange(),
            WM_GETMINMAXINFO => {
                let limits = unsafe { &mut *(l.0 as *mut MINMAXINFO) };
                let size = outer_size(SMALLEST, unsafe { GetDpiForWindow(self.window) });
                limits.ptMinTrackSize = POINT { x: size.0, y: size.1 };
            }
            WM_DPICHANGED => {
                self.painter.scale.set((w.0 & 0xffff) as f32 / 96.0);
                self.dress();
                let to = unsafe { &*(l.0 as *const RECT) };
                let flags = SWP_NOZORDER | SWP_NOACTIVATE;
                let _ = unsafe {
                    SetWindowPos(self.window, None, to.left, to.top, to.right - to.left, to.bottom - to.top, flags)
                };
                self.arrange();
                self.measure_entries();
            }
            WM_SETTINGCHANGE | WM_SYSCOLORCHANGE | WM_DWMCOLORIZATIONCOLORCHANGED => {
                self.dress();
                self.status_changed();
                self.redraw();
            }
            WM_DESTROY => unsafe { PostQuitMessage(0) },
            _ => return None,
        }
        Some(LRESULT(0))
    }
}

/// The size of the window around a page of this size.
fn outer_size(units: (f32, f32), dpi: u32) -> (i32, i32) {
    let pixels = |units: f32| (units * dpi as f32 / 96.0) as i32;
    let mut area = RECT { left: 0, top: 0, right: pixels(units.0), bottom: pixels(units.1) };
    let _ = unsafe { AdjustWindowRectExForDpi(&mut area, WS_OVERLAPPEDWINDOW, false, WINDOW_EX_STYLE(0), dpi) };
    (area.right - area.left, area.bottom - area.top)
}

extern "system" fn window_proc(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    let app = unsafe { GetWindowLongPtrW(window, GWLP_USERDATA) } as *const App;
    unsafe { app.as_ref() }
        .and_then(|app| app.message(message, w, l))
        .unwrap_or_else(|| unsafe { DefWindowProcW(window, message, w, l) })
}

/// What the buttons and the log do beyond the ordinary.
extern "system" fn control_proc(window: HWND, message: u32, w: WPARAM, l: LPARAM, id: usize, app: usize) -> LRESULT {
    let app = unsafe { &*(app as *const App) };
    let repaint = || {
        let _ = unsafe { InvalidateRect(Some(window), None, false) };
    };
    match message {
        WM_MOUSEMOVE if app.hovered.get() != window && matches!(id, ADMIN | QUIT) => {
            app.hovered.set(window);
            let mut leave = TRACKMOUSEEVENT {
                cbSize: size_of::<TRACKMOUSEEVENT>() as u32,
                dwFlags: TME_LEAVE,
                hwndTrack: window,
                dwHoverTime: 0,
            };
            let _ = unsafe { TrackMouseEvent(&mut leave) };
            repaint();
        }
        WM_MOUSELEAVE if app.hovered.get() == window => {
            app.hovered.set(HWND::default());
            repaint();
        }
        WM_ERASEBKGND if matches!(id, ADMIN | QUIT) => return LRESULT(1),
        WM_KEYDOWN if id == LOG && unsafe { GetKeyState(VK_CONTROL.0 as i32) } < 0 => match VIRTUAL_KEY(w.0 as u16) {
            VK_C => app.copy_entries(window),
            VK_A => {
                send(window, LB_SETSEL, 1, -1);
            }
            _ => {}
        },
        _ => {}
    }
    unsafe { DefSubclassProc(window, message, w, l) }
}

fn open(args: Args, elevated: bool) -> Result<&'static App> {
    let painter = Painter::new()?;
    unsafe {
        let instance = GetModuleHandleW(None)?;
        let icon = |size| {
            LoadImageW(Some(instance.into()), PCWSTR(1 as _), IMAGE_ICON, size, size, LR_DEFAULTCOLOR)
                .map(|icon| HICON(icon.0))
                .unwrap_or_default()
        };
        let class = WNDCLASSEXW {
            cbSize: size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(window_proc),
            hInstance: instance.into(),
            hIcon: icon(GetSystemMetrics(SM_CXICON)),
            hIconSm: icon(GetSystemMetrics(SM_CXSMICON)),
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            lpszClassName: w!("rdbg"),
            ..Default::default()
        };
        RegisterClassExW(&class);
        let window = CreateWindowExW(
            WINDOW_EX_STYLE(0),
            w!("rdbg"),
            w!("rdbg"),
            WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            100,
            100,
            None,
            None,
            Some(instance.into()),
            None,
        )?;
        let dpi = GetDpiForWindow(window);
        painter.scale.set(dpi as f32 / 96.0);
        // Lives as long as the program.
        let app: &'static App = Box::leak(Box::new(App {
            window,
            painter,
            controls: OnceCell::new(),
            args,
            elevated,
            computer: rdbg_proto::hostname(),
            status: RefCell::new(Status::Searching),
            watched: Cell::new(false),
            entries: RefCell::default(),
            hovered: Cell::default(),
            log_brush: Cell::default(),
            started: Instant::now(),
            animated: Cell::new(false),
            events: Arc::default(),
        }));
        app.create_controls()?;
        app.dress();
        SetWindowLongPtrW(window, GWLP_USERDATA, app as *const App as isize);

        // In the middle of the screen, and never larger than it.
        let mut screen = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let _ = GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &mut screen);
        let (room, size) = (screen.rcWork, outer_size(SIZE, dpi));
        let (width, height) = (size.0.min(room.right - room.left), size.1.min(room.bottom - room.top));
        let (x, y) = ((room.left + room.right - width) / 2, (room.top + room.bottom - height) / 2);
        let _ = SetWindowPos(window, None, x, y, width, height, SWP_NOZORDER | SWP_FRAMECHANGED);
        app.arrange();
        app.status_changed();
        let _ = ShowWindow(window, SW_SHOWNORMAL);
        let _ = SetForegroundWindow(window);
        Ok(app)
    }
}

pub fn run(args: Args) {
    let elevated = platform::is_elevated();
    // The person at the PC answers the prompt. Without the rights the agent
    // still starts, and its window says so.
    let refused = args.admin && !elevated;
    if refused && platform::relaunch_elevated(&relaunch_args(&args)) {
        return;
    }
    let serial = args.serial.clone();
    let app = match open(args, elevated) {
        Ok(app) => app,
        Err(error) => {
            let text = wide(&format!("The window of rdbg cannot be shown: {error}"));
            unsafe { MessageBoxW(None, PCWSTR(text.as_ptr()), w!("rdbg"), MB_ICONERROR) };
            return;
        }
    };
    if refused {
        app.log(Kind::Problem, "Administrator rights were not given; continuing without them");
    }

    // Events travel from the connection's thread to the window through a queue;
    // the message wakes the window.
    let sink: UiSink = {
        let (events, window) = (app.events.clone(), app.window.0 as usize);
        Arc::new(move |event| {
            events.lock().unwrap().push_back(event);
            let _ = unsafe { PostMessageW(Some(HWND(window as *mut _)), WM_EVENTS, WPARAM(0), LPARAM(0)) };
        })
    };
    std::thread::spawn(move || {
        let runtime = tokio::runtime::Runtime::new().expect("tokio runtime");
        runtime.block_on(rdbg_agent::serial::run(serial, sink));
        // The device was unplugged; the job object ends everything the agent
        // started.
        std::process::exit(0);
    });

    let mut message = MSG::default();
    unsafe {
        while GetMessageW(&mut message, None, 0, 0).0 > 0 {
            if !IsDialogMessageW(app.window, &message).as_bool() {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    }
    // Ends the connection's thread; the job object ends everything it started.
    std::process::exit(0);
}

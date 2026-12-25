use crate::agent_log::AgentLog;
use crate::choices::{Outcome, STEP};
use crate::modules::Modules;
use crate::pages::Pages;
use crate::pages::shared::Shared;
use crate::platform::console::Console;
use crate::platform::events::{Netlink, Signals, tell_systemd, wait};
use crate::platform::framebuffer::Framebuffer;
use crate::platform::keys::{self, Key};
use crate::platform::picture::Picture;
use crate::platform::pointer::{Arrow, Pointer};
use crate::platform::{Window, scale_of};
use crate::{Arcs, Choices, Displays, InterfaceWindow, Loading, Shell, jobs, loading};
use slint::ComponentHandle;
use std::path::Path;
use std::process::ExitCode;
use std::rc::Rc;
use std::time::{Duration, Instant};

const STARTED: &str = "/run/interface-started";
const MOVE: Duration = Duration::from_millis(450);
const ALIVE: Duration = Duration::from_secs(4);
const WATCHDOG_EVERY: Duration = Duration::from_secs(2);
const SETTLE: Duration = Duration::from_secs(1);
struct Interface {
    window: Window,
    layout: InterfaceWindow,
    picture: Picture,
    framebuffer: Framebuffer,
    console: Rc<Console>,
    signals: Signals,
    devices: Netlink,
    network: Netlink,
    pointer: Pointer,
    arrow: Arrow,
    pages: Pages,
    scale: usize,
    seen: bool,
    stopping: bool,
    disks_at: Option<Instant>,
    network_at: Option<Instant>,
}

pub fn run() -> ExitCode {
    let signals = Signals::take(&[libc::SIGUSR1, libc::SIGUSR2, libc::SIGTERM, libc::SIGCHLD]);
    let (Some(modules), Some(framebuffer), Some(console)) = (Modules::list(), Framebuffer::open(), Console::open())
    else {
        return ExitCode::from(3);
    };
    let Some(drawn_on) = console.is_drawn_on() else {
        return ExitCode::from(3);
    };
    let takes_over = drawn_on && !Path::new(STARTED).exists();
    let _ = std::fs::File::create(STARTED);
    console.send_raw_keys();
    console.draw_on(true);
    console.switch_by_signals(libc::SIGUSR1, libc::SIGUSR2);
    let console = Rc::new(console);

    let (width, height) = (framebuffer.width, framebuffer.height);
    let scale = scale_of(height);
    let window = Window::open();
    window.resize(width, height, scale);
    let layout = InterfaceWindow::new().unwrap();
    layout.show().unwrap();
    loading::set_logo(&layout, scale);
    layout.global::<Loading>().set_percent(100.0);
    layout.global::<Loading>().set_status("Starting".into());
    layout.global::<Shell>().set_logo(loading::header_logo(scale));
    layout.global::<Displays>().set_stripes(crate::pages::stripes());
    layout.global::<Arcs>().on_arc(crate::pages::arc);

    let mut log = AgentLog::open();
    log.read();
    let mut pages = Pages::new(Shared::new(modules), log, console.clone(), &layout);
    pages.shared.choices.view.top = layout.get_view_top();
    pages.shared.choices.view.bottom = layout.get_view_top() + layout.get_view_height();
    pages.shared.choices.view.columns = layout.get_columns();
    pages.shared.choices.view.pixels = scale as f32;
    let places = pages.shared.choices.places.clone();
    layout
        .global::<Choices>()
        .on_placed(move |place| places.borrow_mut().put(&place));
    let places = pages.shared.choices.places.clone();
    layout
        .global::<Choices>()
        .on_listed(move |place| places.borrow_mut().put_list(&place));
    pages.shared.modules.follow();

    let mut pointer = Pointer::new(width, height, scale);
    pointer.find_devices();
    let mut interface = Interface {
        window,
        layout,
        picture: Picture::new(width, height),
        framebuffer,
        seen: console.is_shown(),
        console,
        signals,
        devices: Netlink::open(Netlink::DEVICES, Netlink::UDEV),
        network: Netlink::open(Netlink::NETWORK, Netlink::LINKS_ADDRESSES_ROUTES),
        pointer,
        arrow: Arrow::default(),
        pages,
        scale,
        stopping: false,
        disks_at: None,
        network_at: None,
    };
    if takes_over && interface.seen {
        interface.take_over();
    }
    interface.draw();
    interface.run();
    ExitCode::SUCCESS
}

impl Interface {
    fn take_over(&mut self) {
        self.layout.set_arrival(0.0);
        self.lay_out();
        self.framebuffer.trust(&self.picture);
        let begin = Instant::now();
        let mut part = 0.0;
        while part < 1.0 {
            part = (begin.elapsed().as_secs_f32() / MOVE.as_secs_f32()).min(1.0);
            self.layout.set_arrival(part);
            self.window.draw(&mut self.picture);
            self.framebuffer.show(&self.picture);
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    fn lay_out(&mut self) {
        self.arrow.remove(&mut self.picture);
        for _ in 0..3 {
            self.pages.describe(&self.layout);
            self.window.draw(&mut self.picture);
            self.pages.shared.choices.view.length = self.layout.get_page_length();
            if !self.pages.shared.choices.end() {
                break;
            }
        }
    }

    fn draw(&mut self) {
        if self.seen {
            self.lay_out();
            self.arrow.draw(&mut self.picture, &self.pointer);
            self.framebuffer.show(&self.picture);
        }
    }

    fn take_signals(&mut self) -> bool {
        let mut changed = false;
        while let Some(signal) = self.signals.next() {
            match signal {
                libc::SIGUSR1 => {
                    self.seen = false;
                    self.console.release();
                }
                libc::SIGUSR2 => {
                    self.seen = true;
                    self.console.acquire();
                    self.framebuffer.forget();
                    changed = true;
                }
                libc::SIGTERM => self.stopping = true,
                _ => jobs::reap(),
            }
        }
        changed
    }

    fn follow(&mut self, outcome: Outcome) {
        match outcome {
            Outcome::Act(action) => self.pages.act(action),
            Outcome::Back => self.pages.go_back(),
            Outcome::Changed | Outcome::Nothing => {}
        }
        self.pages.shared.choices.clicked_at = None;
    }

    fn take_keys(&mut self) -> bool {
        let mut typed = [0; 256];
        let length = self.console.read(&mut typed);
        let (mut at, mut changed) = (0, false);
        while at < length {
            let (key, size): (Option<Key>, usize) = keys::parse(&typed[at..length]);
            if let Some(key) = key {
                self.pointer.visible = false;
                let typed = String::from_utf8_lossy(&typed[at..at + size]);
                let outcome = match self.pages.take_key(key) {
                    true => Outcome::Changed,
                    false => self.pages.shared.choices.press_key(key, &typed),
                };
                self.follow(outcome);
                changed = true;
            }
            at += size;
            if changed && at < length {
                self.lay_out();
            }
        }
        changed
    }

    fn take_pointer(&mut self) -> bool {
        let (wheel, pressed) = (
            std::mem::take(&mut self.pointer.wheel),
            std::mem::take(&mut self.pointer.pressed),
        );
        if !self.seen {
            return false;
        }
        let mut changed = wheel != 0;
        self.pages.shared.choices.scroll_by(-wheel as f32 * STEP);
        let (x, y) = (
            (self.pointer.x / self.scale as f64) as f32,
            (self.pointer.y / self.scale as f64) as f32,
        );
        changed |= self.pages.shared.choices.point(x, y);
        if pressed {
            let outcome = self.pages.shared.choices.click(x, y);
            changed |= !matches!(outcome, Outcome::Nothing);
            self.follow(outcome);
        }
        changed
    }

    fn take_device_events(&mut self) {
        let mut room = [0; 8192];
        while let Some(event) = self.devices.next(&mut room) {
            let tells = |words: &str| event.windows(words.len()).any(|part| part == words.as_bytes());
            if tells("SUBSYSTEM=input") {
                self.pointer.find_devices();
            } else if tells("SUBSYSTEM=block") && !tells("/block/loop") && !tells("/block/dm-") {
                self.disks_at = Some(Instant::now() + SETTLE);
            }
        }
        while self.network.next(&mut room).is_some() {
            self.network_at = Some(Instant::now() + SETTLE);
        }
    }

    fn do_what_is_due(&mut self) -> bool {
        let now = Instant::now();
        let disks = self.disks_at.take_if(|at| now >= *at).is_some();
        let network = self.network_at.take_if(|at| now >= *at).is_some();
        if disks {
            self.pages.disks_changed();
        }
        if network {
            self.pages.network_changed();
        }
        disks || network
    }

    fn sleep(&mut self) {
        let fixed = [
            self.signals.descriptor(),
            self.console.descriptor(),
            self.pages.log.descriptor(),
        ];
        let kernel = [self.devices.descriptor(), self.network.descriptor()];
        let sources = fixed
            .into_iter()
            .chain(kernel)
            .chain(self.pointer.descriptors())
            .chain(self.pages.descriptors());
        let time = if self.seen && self.pages.moves() {
            Duration::from_millis(15)
        } else if self.disks_at.is_some() || self.network_at.is_some() {
            Duration::from_millis(300)
        } else if self.pages.shows_time() {
            Duration::from_secs(1)
        } else {
            ALIVE
        };
        wait(sources, time);
    }

    fn run(&mut self) {
        let mut told: Option<Instant> = None;
        while !self.stopping {
            self.sleep();
            let mut changed = self.take_signals();
            let moved = self.pointer.read();
            if moved && self.take_pointer() {
                changed = true;
                self.lay_out();
            }
            changed |= self.take_keys();
            changed |= self.pages.log.read();
            self.take_device_events();
            changed |= self.pages.read_jobs();
            self.pages.shared.modules.follow();
            changed |= self.do_what_is_due();
            if changed || self.pages.shows_time() || self.pages.moves() {
                self.draw();
            } else if moved && self.seen {
                self.arrow.remove(&mut self.picture);
                self.arrow.draw(&mut self.picture, &self.pointer);
                self.framebuffer.show(&self.picture);
            }
            if told.is_none_or(|told| told.elapsed() > WATCHDOG_EVERY) {
                told = Some(Instant::now());
                tell_systemd("WATCHDOG=1");
            }
        }
    }
}

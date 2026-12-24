//! Pictures of the screen, single or live, and the place of the pointer.

#[cfg(unix)]
mod helper;
#[cfg(unix)]
mod root;
#[cfg(unix)]
mod wayland;
#[cfg(windows)]
mod windows;
#[cfg(unix)]
mod x11;

use crate::{Kind, UiEvent, UiSink};
use rdbg_proto::{AgentMsg, Area, Picture, Request, Response, ScreenInfo, ScreenUpdate, Size};
use rdbg_screen::{Encoder, Pace, Pixels, encode_jpeg, fit, scale};
use std::sync::mpsc as std_mpsc;
use std::time::{Duration, Instant};
use tokio::sync::mpsc;

/// Readable text at a size the Bluetooth link can carry in a few seconds.
const SCREENSHOT_QUALITY: u8 = 55;
/// How often to look at a screen on which nothing moves.
const IDLE_INTERVAL: Duration = Duration::from_millis(200);
/// Without a confirmation for this long, look whether there is other work.
const LONGEST_WAIT: Duration = Duration::from_millis(500);
const HIDDEN: &str = "the PC shows a confirmation prompt or the lock screen, which programs \
    cannot see; the person at the PC has to answer it";

enum Grab {
    New(Pixels),
    /// The same as last time.
    #[cfg_attr(windows, expect(dead_code))]
    Same,
    #[cfg_attr(unix, expect(dead_code))]
    Hidden,
}

/// A way to see the screens of this desktop.
trait Capture {
    /// Get everything that a picture needs, even if the person at the PC has to
    /// be asked for it.
    fn prepare(&mut self) -> Result<(), String> {
        Ok(())
    }
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String>;
    /// `fresh` asks for the pixels even if they are the same as last time.
    fn grab(&mut self, screen: &ScreenInfo, area: Area, fresh: bool) -> Result<Grab, String>;
    fn pointer(&mut self, screen: &ScreenInfo) -> Option<(u32, u32)>;
    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String>;
}

/// Look at the desktop, without a question to the person at the PC.
fn open() -> Result<Box<dyn Capture>, String> {
    #[cfg(windows)]
    {
        Ok(Box::new(windows::Desktop::open()))
    }
    #[cfg(unix)]
    if root::is_needed() {
        Ok(Box::new(root::Desktop::open()?))
    } else if wayland::is_running() {
        Ok(Box::new(wayland::Desktop::default()))
    } else {
        Ok(Box::new(x11::Desktop::open()?))
    }
}

enum Command {
    Request(u64, Request),
    Confirmed { view: u32, seq: u32 },
}

/// Handles the screen requests of one connection on a thread of its own.
pub struct Screen(std_mpsc::Sender<Command>);

impl Screen {
    pub fn new(tx: mpsc::Sender<AgentMsg>, ui: UiSink) -> Screen {
        let (commands, received) = std_mpsc::channel();
        std::thread::spawn(move || {
            Worker {
                commands: received,
                tx,
                ui,
                capture: None,
                view: None,
                screenshot: Vec::new(),
            }
            .run();
        });
        Screen(commands)
    }

    pub fn request(&self, id: u64, request: Request) {
        let _ = self.0.send(Command::Request(id, request));
    }

    pub fn confirmed(&self, view: u32, seq: u32) {
        let _ = self.0.send(Command::Confirmed { view, seq });
    }
}

struct View {
    number: u32,
    picture: Picture,
    encoder: Encoder,
    pace: Pace,
    seq: u32,
    pointer: Option<(u32, u32)>,
    hidden: bool,
    looked: Option<Instant>,
    changed: Instant,
}

struct Worker {
    commands: std_mpsc::Receiver<Command>,
    tx: mpsc::Sender<AgentMsg>,
    ui: UiSink,
    /// Kept until the connection ends: on Wayland the person at the PC would be
    /// asked again each time.
    capture: Option<Box<dyn Capture>>,
    view: Option<View>,
    screenshot: Vec<u8>,
}

/// The connection is gone.
struct Closed;

impl Worker {
    fn run(mut self) {
        #[cfg(windows)]
        windows::use_real_pixels();
        while self.step().is_ok() {}
        self.end_view();
    }

    fn step(&mut self) -> Result<(), Closed> {
        let command = match &self.view {
            Some(view) => self.commands.recv_timeout(view.wait(Instant::now())),
            None => self.commands.recv().map_err(|_| std_mpsc::RecvTimeoutError::Disconnected),
        };
        match command {
            Ok(Command::Request(id, request)) => {
                let body = self.handle(request);
                self.send(AgentMsg::Resp { id, body })
            }
            Ok(Command::Confirmed { view: number, seq }) => {
                if let Some(view) = &mut self.view
                    && view.number == number
                {
                    view.pace.confirmed(seq, Instant::now());
                }
                Ok(())
            }
            Err(std_mpsc::RecvTimeoutError::Timeout) => self.look(),
            Err(std_mpsc::RecvTimeoutError::Disconnected) => Err(Closed),
        }
    }

    fn send(&self, message: AgentMsg) -> Result<(), Closed> {
        self.tx.blocking_send(message).map_err(|_| Closed)
    }

    fn handle(&mut self, request: Request) -> Result<Response, String> {
        match request {
            Request::ScreenList => self.capture(false)?.screens().map(Response::Screens),
            Request::Screenshot { screen, area, limit } => {
                let capture = self.capture(true)?;
                let screen = find(capture.as_mut(), screen)?;
                let area = visible(&screen, area)?;
                let size = fit(area, limit);
                let pixels = match capture.grab(&screen, area, true)? {
                    Grab::New(pixels) => pixels,
                    Grab::Hidden => return Err(HIDDEN.to_string()),
                    Grab::Same => unreachable!("asked for fresh pixels"),
                };
                let rgb = scale(&pixels, whole(area), size);
                self.screenshot = encode_jpeg(
                    &rgb,
                    size.width as usize,
                    size.height as usize,
                    SCREENSHOT_QUALITY,
                )?;
                (self.ui)(UiEvent::Log(Kind::Read, format!("screenshot of {}", screen.name)));
                Ok(Response::Screenshot {
                    picture: Picture { screen, area, size },
                    length: self.screenshot.len() as u32,
                })
            }
            Request::ScreenshotRead { offset, len } => {
                let rest = self.screenshot.get(offset as usize..).ok_or("bad offset")?;
                let data = rest[..rest.len().min(len as usize)].to_vec();
                let eof = data.len() == rest.len();
                if eof {
                    self.screenshot = Vec::new();
                }
                Ok(Response::Data { data, eof })
            }
            Request::ScreenStart { view, screen, area, limit, frames_per_second } => {
                let capture = self.capture(true)?;
                let screen = find(capture.as_mut(), screen)?;
                let area = visible(&screen, area)?;
                let size = fit(area, limit);
                let picture = Picture { screen, area, size };
                let now = Instant::now();
                // What was learned about the link still holds.
                let pace = match self.view.take() {
                    Some(old) => old.pace.restarted(frames_per_second),
                    None => {
                        (self.ui)(UiEvent::Watched(true));
                        Pace::new(frames_per_second)
                    }
                };
                self.view = Some(View {
                    number: view,
                    picture: picture.clone(),
                    encoder: Encoder::new(size, now),
                    pace,
                    seq: 0,
                    pointer: None,
                    hidden: false,
                    looked: None,
                    changed: now,
                });
                Ok(Response::ScreenStarted(picture))
            }
            Request::ScreenStop => {
                self.end_view();
                Ok(Response::Ok)
            }
            Request::PointerMove { screen, x, y } => {
                let capture = self.capture(true)?;
                let screen = find(capture.as_mut(), screen)?;
                if x >= screen.size.width || y >= screen.size.height {
                    return Err(format!("{x}, {y} is outside of the screen"));
                }
                capture.move_pointer(&screen, x, y)
            }
            other => Err(format!("not a screen request: {other:?}")),
        }
    }

    fn capture(&mut self, may_ask: bool) -> Result<&mut Box<dyn Capture>, String> {
        if self.capture.is_none() {
            self.capture = Some(open()?);
        }
        let capture = self.capture.as_mut().expect("just opened");
        if may_ask {
            capture.prepare()?;
        }
        Ok(capture)
    }

    fn end_view(&mut self) {
        if self.view.take().is_some() {
            (self.ui)(UiEvent::Watched(false));
        }
    }

    /// Send what has changed on the watched screen.
    fn look(&mut self) -> Result<(), Closed> {
        let (Some(view), Some(capture)) = (&mut self.view, &mut self.capture) else {
            return Ok(());
        };
        if view.pace.wait(Instant::now()).is_none() {
            // The link is still busy; a confirmation may also be lost.
            return Ok(());
        }
        match view.look(capture.as_mut()) {
            Ok(Some(update)) => self.send(AgentMsg::Screen(update)),
            Ok(None) => Ok(()),
            Err(reason) => {
                let view = view.number;
                self.end_view();
                self.capture = None;
                self.send(AgentMsg::ScreenEnded { view, reason })
            }
        }
    }
}

impl View {
    fn wait(&self, now: Instant) -> Duration {
        let Some(wait) = self.pace.wait(now) else {
            return LONGEST_WAIT;
        };
        let is_quiet = self.encoder.is_finished() && now - self.changed > Duration::from_secs(1);
        match self.looked {
            Some(looked) if is_quiet => {
                wait.max((looked + IDLE_INTERVAL).saturating_duration_since(now))
            }
            // Nothing was sent last time, so the pace does not hold it back.
            Some(looked) => {
                wait.max((looked + self.pace.interval()).saturating_duration_since(now))
            }
            None => wait,
        }
    }

    fn look(&mut self, capture: &mut dyn Capture) -> Result<Option<ScreenUpdate>, String> {
        let now = Instant::now();
        let Picture { screen, area, size } = &self.picture;
        let grab = capture.grab(screen, *area, self.looked.is_none())?;
        self.looked = Some(now);
        let hidden = matches!(grab, Grab::Hidden);
        if let Grab::New(pixels) = grab
            && self.encoder.update(scale(&pixels, whole(*area), *size), now)
        {
            self.changed = now;
        }
        let pointer = if hidden { None } else { capture.pointer(screen) };
        let parts = if hidden { Vec::new() } else { self.encoder.encode(self.pace.budget(), now) };
        if parts.is_empty() && pointer == self.pointer && hidden == self.hidden && self.seq > 0 {
            return Ok(None);
        }
        if pointer != self.pointer {
            self.changed = now;
        }
        self.pointer = pointer;
        self.hidden = hidden;
        self.seq += 1;
        let bytes = parts.iter().map(|part| part.data.len() + part.tiles.len() * 2 + 8).sum();
        self.pace.sent(self.seq, bytes, now);
        Ok(Some(ScreenUpdate { view: self.number, seq: self.seq, pointer, hidden, parts }))
    }
}

/// Captured pixels hold only the area, so it starts at 0, 0 there.
fn whole(area: Area) -> Area {
    Area { x: 0, y: 0, ..area }
}

fn find(capture: &mut dyn Capture, index: u32) -> Result<ScreenInfo, String> {
    let screens = capture.screens()?;
    let count = screens.len();
    screens
        .into_iter()
        .find(|screen| screen.index == index)
        .ok_or_else(|| format!("there is no screen {index}; this PC has {count}"))
}

fn visible(screen: &ScreenInfo, area: Option<Area>) -> Result<Area, String> {
    let Size { width, height } = screen.size;
    let Some(area) = area else {
        return Ok(Area { x: 0, y: 0, width, height });
    };
    let fits = |start: u32, length: u32, most: u32| {
        length > 0 && start.checked_add(length).is_some_and(|end| end <= most)
    };
    if !fits(area.x, area.width, width) || !fits(area.y, area.height, height) {
        return Err(format!("the area does not fit on the screen of {width} x {height}"));
    }
    Ok(area)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Like a Wayland desktop, whose screen is unknown until somebody chose it.
    struct Undecided(u32);

    impl Capture for Undecided {
        fn prepare(&mut self) -> Result<(), String> {
            self.0 = 64;
            Ok(())
        }

        fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
            let size = Size { width: self.0, height: self.0 };
            Ok(vec![ScreenInfo { index: 0, name: String::new(), x: 0, y: 0, size, primary: true }])
        }

        fn grab(&mut self, _: &ScreenInfo, _: Area, _: bool) -> Result<Grab, String> {
            Ok(Grab::Same)
        }

        fn pointer(&mut self, _: &ScreenInfo) -> Option<(u32, u32)> {
            None
        }

        fn move_pointer(&mut self, _: &ScreenInfo, _: u32, _: u32) -> Result<Response, String> {
            Ok(Response::Ok)
        }
    }

    #[test]
    fn asks_for_the_screen_after_it_was_listed() {
        let mut worker = Worker {
            commands: std_mpsc::channel().1,
            tx: mpsc::channel(1).0,
            ui: std::sync::Arc::new(|_| {}),
            capture: Some(Box::new(Undecided(0))),
            view: None,
            screenshot: Vec::new(),
        };
        let listed = worker.handle(Request::ScreenList);
        assert!(matches!(&listed, Ok(Response::Screens(screens)) if screens[0].size.width == 0), "{listed:?}");
        let started = worker.handle(Request::ScreenStart {
            view: 1,
            screen: 0,
            area: None,
            limit: Size { width: 32, height: 32 },
            frames_per_second: 15,
        });
        assert!(
            matches!(&started, Ok(Response::ScreenStarted(picture)) if picture.size.width == 32),
            "{started:?}"
        );
    }
}

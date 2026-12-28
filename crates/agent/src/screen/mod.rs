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

const SCREENSHOT_QUALITY: u8 = 55;
const IDLE_INTERVAL: Duration = Duration::from_millis(200);
const LONGEST_WAIT: Duration = Duration::from_millis(500);
const HIDDEN: &str = "the PC shows a confirmation prompt or the lock screen, which programs \
    cannot see; the person at the PC has to answer it";

enum Grab {
    New(Pixels),
    #[cfg_attr(windows, expect(dead_code))]
    Same,
    #[cfg_attr(unix, expect(dead_code))]
    Hidden,
}

trait Capture {
    fn prepare(&mut self) -> Result<(), String> {
        Ok(())
    }
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String>;
    fn grab(&mut self, screen: &ScreenInfo, area: Area, fresh: bool) -> Result<Grab, String>;
    fn pointer(&mut self, _screen: &ScreenInfo) -> Option<(u32, u32)> {
        None
    }
    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String>;
}

fn open() -> Result<Box<dyn Capture>, String> {
    #[cfg(windows)]
    {
        Ok(Box::new(windows::Desktop::default()))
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
    capture: Option<Box<dyn Capture>>,
    view: Option<View>,
    screenshot: Vec<u8>,
}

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
                let picture = self.picture(screen, area, limit)?;
                let pixels = match self.capture(true)?.grab(&picture.screen, picture.area, true)? {
                    Grab::New(pixels) => pixels,
                    Grab::Hidden => return Err(HIDDEN.to_string()),
                    Grab::Same => unreachable!("asked for fresh pixels"),
                };
                let (width, height) = (picture.size.width as usize, picture.size.height as usize);
                self.screenshot =
                    encode_jpeg(&scale(&pixels, picture.size), width, height, SCREENSHOT_QUALITY)?;
                (self.ui)(UiEvent::Log(Kind::Read, format!("screenshot of {}", picture.screen.name)));
                Ok(Response::Screenshot { picture, length: self.screenshot.len() as u32 })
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
                let picture = self.picture(screen, area, limit)?;
                let now = Instant::now();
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
                    encoder: Encoder::new(picture.size, now),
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
                let screen = self.find(screen)?;
                if x >= screen.size.width || y >= screen.size.height {
                    return Err(format!("{x}, {y} is outside of the screen"));
                }
                self.capture(true)?.move_pointer(&screen, x, y)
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

    fn find(&mut self, index: u32) -> Result<ScreenInfo, String> {
        let screens = self.capture(true)?.screens()?;
        let count = screens.len();
        screens
            .into_iter()
            .find(|screen| screen.index == index)
            .ok_or_else(|| format!("there is no screen {index}; this PC has {count}"))
    }

    fn picture(&mut self, screen: u32, area: Option<Area>, limit: Size) -> Result<Picture, String> {
        let screen = self.find(screen)?;
        let area = visible(&screen, area)?;
        Ok(Picture { screen, area, size: fit(area, limit) })
    }

    fn end_view(&mut self) {
        if self.view.take().is_some() {
            (self.ui)(UiEvent::Watched(false));
        }
    }

    fn look(&mut self) -> Result<(), Closed> {
        let (Some(view), Some(capture)) = (&mut self.view, &mut self.capture) else {
            return Ok(());
        };
        if view.pace.wait(Instant::now()).is_none() {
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
            && self.encoder.update(scale(&pixels, *size), now)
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

fn in_order(mut screens: Vec<ScreenInfo>) -> Vec<ScreenInfo> {
    screens.sort_by_key(|screen| (!screen.primary, screen.x, screen.y));
    for (index, screen) in screens.iter_mut().enumerate() {
        screen.index = index as u32;
    }
    screens
}

fn on_screen(screen: &ScreenInfo, x: i32, y: i32) -> Option<(u32, u32)> {
    let x = u32::try_from(x - screen.x).ok()?;
    let y = u32::try_from(y - screen.y).ok()?;
    (x < screen.size.width && y < screen.size.height).then_some((x, y))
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

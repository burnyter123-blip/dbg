//! Screens of a Wayland desktop, through the helper program `rdbg-wayland`.
//!
//! The desktop asks the person at the PC which screen to share. This static
//! program cannot load the library that then delivers the pictures, so the
//! helper does both. It ends when its standard input is closed.

use super::{Capture, Grab};
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use rdbg_screen::Pixels;
use std::io::{BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

/// 8K, with four bytes per pixel.
const LARGEST_MESSAGE: usize = 7680 * 4320 * 4 + 8;

pub fn is_running() -> bool {
    std::env::var_os("WAYLAND_DISPLAY").is_some_and(|name| !name.is_empty())
}

struct Helper {
    process: Child,
    requests: Option<ChildStdin>,
    messages: BufReader<ChildStdout>,
    /// The chosen screen on the desktop, and the whole desktop.
    place: Option<(Place, Place)>,
    newest: Pixels,
}

#[derive(Clone, Copy)]
struct Place {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

impl Place {
    fn from(value: &serde_json::Value) -> Option<Place> {
        let number = |key: &str| value[key].as_f64();
        Some(Place {
            x: number("x")?,
            y: number("y")?,
            width: number("width")?,
            height: number("height")?,
        })
    }
}

impl Drop for Helper {
    fn drop(&mut self) {
        drop(self.requests.take());
        let _ = self.process.wait();
    }
}

fn helper_path() -> Result<PathBuf, String> {
    let agent = std::env::current_exe().map_err(|e| format!("cannot find my own program: {e}"))?;
    // On the USB drive programs need a name that ends in .com, see rdbg.sh.
    ["rdbg-wayland.com", "rdbg-wayland"]
        .map(|name| agent.with_file_name(name))
        .into_iter()
        .find(|path| path.exists())
        .ok_or_else(|| {
            "this desktop uses Wayland, and the program rdbg-wayland for that is not next to rdbg"
                .to_string()
        })
}

impl Helper {
    fn start() -> Result<Helper, String> {
        let path = helper_path()?;
        let mut process = Command::new(&path)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .map_err(|e| format!("cannot start {}: {e}", path.display()))?;
        let mut helper = Helper {
            requests: process.stdin.take(),
            messages: BufReader::new(process.stdout.take().expect("piped")),
            process,
            place: None,
            newest: Pixels { width: 0, height: 0, bytes: Vec::new() },
        };
        let (kind, started) = helper.receive()?;
        if kind != b'S' {
            return Err("unexpected answer from rdbg-wayland".to_string());
        }
        let started: serde_json::Value =
            serde_json::from_slice(&started).map_err(|e| format!("bad answer from rdbg-wayland: {e}"))?;
        helper.place = Place::from(&started).zip(Place::from(&started["desktop"]));
        if !helper.refresh()? {
            return Err("the desktop does not deliver a picture".to_string());
        }
        Ok(helper)
    }

    fn receive(&mut self) -> Result<(u8, Vec<u8>), String> {
        let gone = |_| "rdbg-wayland has ended unexpectedly".to_string();
        let mut header = [0u8; 5];
        self.messages.read_exact(&mut header).map_err(gone)?;
        let length = u32::from_le_bytes([header[1], header[2], header[3], header[4]]) as usize;
        if length > LARGEST_MESSAGE {
            return Err("bad answer from rdbg-wayland".to_string());
        }
        let mut payload = vec![0; length];
        self.messages.read_exact(&mut payload).map_err(gone)?;
        if header[0] == b'E' {
            return Err(String::from_utf8_lossy(&payload).into_owned());
        }
        Ok((header[0], payload))
    }

    /// Get the newest picture. Returns whether it is another one.
    fn refresh(&mut self) -> Result<bool, String> {
        let requests = self.requests.as_mut().expect("open while in use");
        // If the helper has ended, its last message says why.
        let _ = requests.write_all(b"f").and_then(|()| requests.flush());
        let (kind, mut payload) = self.receive()?;
        if kind == b'N' {
            return Ok(false);
        }
        if kind != b'F' || payload.len() < 8 {
            return Err("unexpected answer from rdbg-wayland".to_string());
        }
        let number = |at: usize| {
            u32::from_le_bytes([payload[at], payload[at + 1], payload[at + 2], payload[at + 3]]) as usize
        };
        let (width, height) = (number(0), number(4));
        if width.checked_mul(height).and_then(|n| n.checked_mul(4)) != Some(payload.len() - 8) {
            return Err("bad picture from rdbg-wayland".to_string());
        }
        payload.drain(..8);
        self.newest = Pixels { width, height, bytes: payload };
        Ok(true)
    }
}

pub struct Desktop(Option<Helper>);

impl Desktop {
    /// Asks the person at the PC if `may_ask`, and waits for the answer.
    pub fn open(may_ask: bool) -> Result<Desktop, String> {
        Ok(Desktop(if may_ask { Some(Helper::start()?) } else { None }))
    }

    fn helper(&mut self) -> Result<&mut Helper, String> {
        if self.0.is_none() {
            self.0 = Some(Helper::start()?);
        }
        Ok(self.0.as_mut().expect("just started"))
    }
}

impl Capture for Desktop {
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        let size = self.0.as_ref().map_or(Size { width: 0, height: 0 }, |helper| Size {
            width: helper.newest.width as u32,
            height: helper.newest.height as u32,
        });
        let name = "Chosen at the PC".to_string();
        Ok(vec![ScreenInfo { index: 0, name, x: 0, y: 0, size, primary: true }])
    }

    fn grab(&mut self, screen: &ScreenInfo, area: Area, fresh: bool) -> Result<Grab, String> {
        let helper = self.helper()?;
        let is_new = helper.refresh()?;
        let newest = &helper.newest;
        if (newest.width, newest.height) != (screen.size.width as usize, screen.size.height as usize) {
            return Err("the size of the screen has changed".to_string());
        }
        if !is_new && !fresh {
            return Ok(Grab::Same);
        }
        let (width, height) = (area.width as usize, area.height as usize);
        let mut bytes = Vec::with_capacity(width * height * 4);
        for row in 0..height {
            let start = ((area.y as usize + row) * newest.width + area.x as usize) * 4;
            bytes.extend_from_slice(&newest.bytes[start..start + width * 4]);
        }
        Ok(Grab::New(Pixels { width, height, bytes }))
    }

    /// The desktop draws it into the picture.
    fn pointer(&mut self, _screen: &ScreenInfo) -> Option<(u32, u32)> {
        None
    }

    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String> {
        let (place, desktop) = self
            .helper()?
            .place
            .ok_or("this desktop does not say where the shared screen is")?;
        let position = |pixel: u32, pixels: u32, start: f64, length: f64, from: f64, whole: f64| {
            let point = start + (f64::from(pixel) + 0.5) / f64::from(pixels) * length;
            ((point - from) / whole * 32767.0).round().clamp(0.0, 32767.0) as u16
        };
        Ok(Response::PointerByDevice {
            x: position(x, screen.size.width, place.x, place.width, desktop.x, desktop.width),
            y: position(y, screen.size.height, place.y, place.height, desktop.y, desktop.height),
        })
    }
}

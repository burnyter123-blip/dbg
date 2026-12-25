//! The program `rdbg-wayland`. This static program cannot load the libraries
//! of the PC that a picture of the screen needs, so the helper does. It ends
//! when its standard input is closed.

use rdbg_proto::Response;
use rdbg_screen::Pixels;
use serde_json::Value;
use std::io::{BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};

/// 8K, with four bytes per pixel.
const LARGEST_MESSAGE: usize = 7680 * 4320 * 4 + 8;

pub struct Helper {
    process: Child,
    requests: Option<ChildStdin>,
    messages: BufReader<ChildStdout>,
}

impl Drop for Helper {
    fn drop(&mut self) {
        drop(self.requests.take());
        let _ = self.process.wait();
    }
}

fn path() -> Result<PathBuf, String> {
    let agent = std::env::current_exe().map_err(|e| format!("cannot find my own program: {e}"))?;
    // On the USB drive programs need a name that ends in .com, see rdbg.sh.
    ["rdbg-wayland.com", "rdbg-wayland"]
        .map(|name| agent.with_file_name(name))
        .into_iter()
        .find(|path| path.exists())
        .ok_or_else(|| {
            "the program rdbg-wayland, which sees the screen of this PC, is not next to rdbg"
                .to_string()
        })
}

impl Helper {
    pub fn start(options: &[&str]) -> Result<Helper, String> {
        let path = path()?;
        let mut process = Command::new(&path)
            .args(options)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .map_err(|e| format!("cannot start {}: {e}", path.display()))?;
        Ok(Helper {
            requests: process.stdin.take(),
            messages: BufReader::new(process.stdout.take().expect("piped")),
            process,
        })
    }

    pub fn send(&mut self, request: &[u8]) {
        let requests = self.requests.as_mut().expect("open while in use");
        // If the helper has ended, its last message says why.
        let _ = requests.write_all(request).and_then(|()| requests.flush());
    }

    pub fn receive(&mut self) -> Result<(u8, Vec<u8>), String> {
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

    pub fn receive_json(&mut self, expected: u8) -> Result<Value, String> {
        let (kind, payload) = self.receive()?;
        if kind != expected {
            return Err("unexpected answer from rdbg-wayland".to_string());
        }
        serde_json::from_slice(&payload).map_err(|e| format!("bad answer from rdbg-wayland: {e}"))
    }
}

/// The payload of an `F` message.
pub fn read_frame(mut payload: Vec<u8>) -> Result<Pixels, String> {
    let bad = || "bad picture from rdbg-wayland".to_string();
    let header: [u8; 8] = payload.get(..8).ok_or_else(bad)?.try_into().expect("8 bytes");
    let [width, height] = [0, 4]
        .map(|at| u32::from_le_bytes(header[at..at + 4].try_into().expect("4 bytes")) as usize);
    if width.checked_mul(height).and_then(|n| n.checked_mul(4)) != Some(payload.len() - 8) {
        return Err(bad());
    }
    payload.drain(..8);
    Ok(Pixels { width, height, bytes: payload })
}

/// An area of the desktop, in the units of the compositor.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Place {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Place {
    pub fn from(value: &Value) -> Option<Place> {
        let number = |key: &str| value[key].as_f64();
        Some(Place {
            x: number("x")?,
            y: number("y")?,
            width: number("width")?,
            height: number("height")?,
        })
    }

    /// Lets the dongle move the pointer to a point of this place, given from 0
    /// to 1: desktops do not let programs do it.
    pub fn point_at(&self, desktop: &Place, (across, below): (f64, f64)) -> Response {
        let position = |point: f64, start: f64, length: f64, from: f64, whole: f64| {
            ((start + point * length - from) / whole * 32767.0).round().clamp(0.0, 32767.0) as u16
        };
        Response::PointerByDevice {
            x: position(across, self.x, self.width, desktop.x, desktop.width),
            y: position(below, self.y, self.height, desktop.y, desktop.height),
        }
    }
}

/// The middle of a pixel, from 0 to 1.
pub fn middle_of(pixel: u32, pixels: u32) -> f64 {
    (f64::from(pixel) + 0.5) / f64::from(pixels)
}

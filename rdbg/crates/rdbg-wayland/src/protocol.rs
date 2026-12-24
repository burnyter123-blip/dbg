//! Messages on stdout: `u8 kind | u32 LE length | payload`.
//!
//! - `S` sharing started, JSON
//! - `F` frame: `u32 LE width | u32 LE height | BGRx pixels`
//! - `N` nothing new since the last frame
//! - `E` error text for the technician; the program ends
//!
//! Every byte `f` on stdin is answered with one `F` or `N`, the first one
//! always with `F`: it waits for the desktop to send a picture.
//!
//! With `--root` the first message is `L`, a JSON list of the screens
//! with the main one first, and the
//! requests are:
//!
//! - `l` list the screens again
//! - `g` `u32 LE screen | x | y | width | height`, answered with an `F` of that
//!   part of the screen

use std::io::{Result, Write};

use serde_json::json;

use crate::desktop::Place;
use crate::portal::Sharing;

/// A part of a screen, in pixels.
#[derive(Clone, Copy)]
pub struct Area {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

pub struct RootScreen {
    pub name: String,
    pub size: (u32, u32),
    pub place: Option<Place>,
}

#[derive(Default)]
pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

fn write_header(output: &mut impl Write, kind: u8, length: usize) -> Result<()> {
    let length = u32::try_from(length).map_err(std::io::Error::other)?;
    output.write_all(&[kind])?;
    output.write_all(&length.to_le_bytes())
}

fn describe(place: Place) -> serde_json::Value {
    json!({ "x": place.x, "y": place.y, "width": place.width, "height": place.height })
}

pub fn write_screens(output: &mut impl Write, screens: &[RootScreen], desktop: Option<Place>) -> Result<()> {
    let describe_screen = |screen: &RootScreen| {
        json!({
            "name": screen.name,
            "width": screen.size.0,
            "height": screen.size.1,
            "place": screen.place.map(describe),
        })
    };
    let payload = json!({
        "screens": screens.iter().map(describe_screen).collect::<Vec<_>>(),
        "desktop": desktop.map(describe),
    })
    .to_string();
    write_header(output, b'L', payload.len())?;
    output.write_all(payload.as_bytes())?;
    output.flush()
}

pub fn write_started(
    output: &mut impl Write,
    sharing: &Sharing,
    frame_size: (u32, u32),
    desktop: Option<Place>,
) -> Result<()> {
    let (width, height) = sharing.size.unwrap_or((frame_size.0 as i32, frame_size.1 as i32));
    let payload = json!({
        "x": sharing.position.map(|(x, _)| x),
        "y": sharing.position.map(|(_, y)| y),
        "width": width,
        "height": height,
        "desktop": desktop.map(describe),
    })
    .to_string();
    write_header(output, b'S', payload.len())?;
    output.write_all(payload.as_bytes())?;
    output.flush()
}

pub fn write_frame(output: &mut impl Write, frame: &Frame) -> Result<()> {
    write_header(output, b'F', 8 + frame.pixels.len())?;
    output.write_all(&frame.width.to_le_bytes())?;
    output.write_all(&frame.height.to_le_bytes())?;
    output.write_all(&frame.pixels)?;
    output.flush()
}

pub fn write_nothing_new(output: &mut impl Write) -> Result<()> {
    write_header(output, b'N', 0)?;
    output.flush()
}

pub fn write_error(output: &mut impl Write, text: &str) -> Result<()> {
    write_header(output, b'E', text.len())?;
    output.write_all(text.as_bytes())?;
    output.flush()
}

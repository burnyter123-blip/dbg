use std::io::{Result, Write};

use serde_json::Value;

#[derive(Clone, Copy)]
pub struct Area {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

#[derive(Default)]
pub struct Frame {
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

fn write(output: &mut impl Write, kind: u8, parts: &[&[u8]]) -> Result<()> {
    let length = parts.iter().map(|part| part.len()).sum::<usize>();
    let length = u32::try_from(length).map_err(std::io::Error::other)?;
    output.write_all(&[kind])?;
    output.write_all(&length.to_le_bytes())?;
    for part in parts {
        output.write_all(part)?;
    }
    output.flush()
}

pub fn write_screens(output: &mut impl Write, screens: &Value) -> Result<()> {
    write(output, b'L', &[screens.to_string().as_bytes()])
}

pub fn write_started(output: &mut impl Write, sharing: &Value) -> Result<()> {
    write(output, b'S', &[sharing.to_string().as_bytes()])
}

pub fn write_frame(output: &mut impl Write, frame: &Frame) -> Result<()> {
    write(output, b'F', &[&frame.width.to_le_bytes(), &frame.height.to_le_bytes(), &frame.pixels])
}

pub fn write_nothing_new(output: &mut impl Write) -> Result<()> {
    write(output, b'N', &[])
}

pub fn write_error(output: &mut impl Write, text: &str) -> Result<()> {
    write(output, b'E', &[text.as_bytes()])
}

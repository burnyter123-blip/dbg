//! Puts the layers of a monitor together without a graphics card, for the
//! simple drivers of virtual machines and of PCs without a proper one. Their
//! images are plain rows of pixels.

use std::os::fd::AsRawFd;
use std::ptr::null_mut;

use anyhow::{Context, Result, bail};

use crate::card::{Image, Layer};
use crate::geometry::{Corners, Transform};
use crate::protocol::{Area, Frame};

const LINEAR: u64 = 0;

const fn code(name: &[u8; 4]) -> u32 {
    u32::from_le_bytes(*name)
}

struct Memory {
    address: *mut libc::c_void,
    length: usize,
}

impl Drop for Memory {
    fn drop(&mut self) {
        // SAFETY: mapped by `Pixels::open`.
        unsafe { libc::munmap(self.address, self.length) };
    }
}

struct Pixels {
    memory: Memory,
    offset: usize,
    pitch: usize,
    size: (u32, u32),
    has_alpha: bool,
}

impl Pixels {
    fn open(image: &Image) -> Result<Self> {
        let has_alpha = match image.format {
            format if format == code(b"XR24") => false,
            format if format == code(b"AR24") => true,
            _ => bail!("the graphics card cannot be used, and its pictures are of an unknown kind"),
        };
        let ([plane], None | Some(LINEAR)) = (image.planes.as_slice(), image.modifier) else {
            bail!("the graphics card cannot be used, and only it can read its pictures");
        };
        let (offset, pitch) = (plane.offset as usize, plane.pitch as usize);
        let length = offset + pitch * image.size.1 as usize;
        // SAFETY: a new read-only mapping. The kernel checks the length against
        // the size of the image.
        let address = unsafe {
            libc::mmap(null_mut(), length, libc::PROT_READ, libc::MAP_SHARED, plane.memory.as_raw_fd(), 0)
        };
        if address == libc::MAP_FAILED {
            return Err(std::io::Error::last_os_error()).context("reading the picture of the screen");
        }
        Ok(Self { memory: Memory { address, length }, offset, pitch, size: image.size, has_alpha })
    }

    fn at(&self, x: f64, y: f64) -> Option<[u8; 4]> {
        if x < 0.0 || y < 0.0 || x >= f64::from(self.size.0) || y >= f64::from(self.size.1) {
            return None;
        }
        let start = self.offset + y as usize * self.pitch + x as usize * 4;
        assert!(start + 4 <= self.memory.length);
        // SAFETY: inside of the mapping. The desktop may write there at the same
        // time, which only makes the colour a mix.
        Some(unsafe { self.memory.address.cast::<u8>().add(start).cast::<[u8; 4]>().read_volatile() })
    }
}

fn blend(below: &mut [u8], above: [u8; 4]) {
    let rest = 255 - u32::from(above[3]);
    for (below, above) in below.iter_mut().zip(above) {
        *below = (u32::from(above) + (u32::from(*below) * rest + 127) / 255).min(255) as u8;
    }
}

pub fn draw(layers: &[Layer], transform: Transform, panel: (u32, u32), area: Area, frame: &mut Frame) -> Result<()> {
    frame.width = area.width;
    frame.height = area.height;
    frame.pixels.clear();
    frame.pixels.resize(area.width as usize * area.height as usize * 4, 0);
    for layer in layers {
        let pixels = Pixels::open(&layer.image)?;
        let corners = Corners::new(layer.place, layer.rotation, transform, panel);
        for (index, target) in frame.pixels.as_chunks_mut::<4>().0.iter_mut().enumerate() {
            let column = area.x + index as u32 % area.width;
            let row = area.y + index as u32 / area.width;
            let (x, y) = corners.image_position((f64::from(column) + 0.5, f64::from(row) + 0.5));
            if !(0.0..1.0).contains(&x) || !(0.0..1.0).contains(&y) {
                continue;
            }
            let source = layer.source;
            if let Some(mut colour) = pixels.at(source.x + x * source.width, source.y + y * source.height) {
                if !pixels.has_alpha {
                    colour[3] = 255;
                }
                blend(target, colour);
            }
        }
    }
    Ok(())
}

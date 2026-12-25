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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::card::ImagePlane;
    use crate::geometry::{PlaneRotation, Rectangle};
    use std::io::Write;
    use std::os::fd::{FromRawFd, OwnedFd};

    fn layer(size: (u32, u32), place: (i32, i32), format: &[u8; 4], pixels: &[[u8; 4]]) -> Layer {
        // SAFETY: a new file descriptor that nothing else owns.
        let memory = unsafe { OwnedFd::from_raw_fd(libc::memfd_create(c"image".as_ptr(), 0)) };
        std::fs::File::from(memory.try_clone().unwrap()).write_all(pixels.as_flattened()).unwrap();
        let rectangle = |x: i32, y: i32| Rectangle {
            x: x.into(),
            y: y.into(),
            width: size.0.into(),
            height: size.1.into(),
        };
        Layer {
            image: Image {
                format: code(format),
                modifier: Some(LINEAR),
                size,
                planes: vec![ImagePlane { memory, offset: 0, pitch: size.0 * 4 }],
            },
            source: rectangle(0, 0),
            place: rectangle(place.0, place.1),
            rotation: PlaneRotation::NONE,
        }
    }

    fn blues(layers: &[Layer], transform: u32, panel: (u32, u32), area: Area) -> Vec<u8> {
        let mut frame = Frame::default();
        draw(layers, Transform(transform), panel, area, &mut frame).unwrap();
        assert_eq!((frame.width, frame.height), (area.width, area.height));
        frame.pixels.chunks(4).map(|pixel| pixel[0]).collect()
    }

    #[test]
    fn draws_the_cursor_above_the_desktop() {
        let desktop = layer((3, 2), (0, 0), b"XR24", &[1, 2, 3, 4, 5, 6].map(|blue| [blue * 10, 0, 0, 0]));
        // Half of it is outside of the screen.
        let cursor = layer((2, 1), (-1, 1), b"AR24", &[[90, 0, 0, 255], [100, 0, 0, 128]]);
        let whole = Area { x: 0, y: 0, width: 3, height: 2 };
        assert_eq!(blues(&[desktop, cursor], 0, (3, 2), whole), [10, 20, 30, 120, 50, 60]);
    }

    #[test]
    fn turns_and_cuts_the_picture() {
        // Upright, the desktop is 2 wide and 3 high.
        let desktop = || layer((3, 2), (0, 0), b"XR24", &[1, 2, 3, 4, 5, 6].map(|blue| [blue, 0, 0, 0]));
        let whole = Area { x: 0, y: 0, width: 2, height: 3 };
        assert_eq!(blues(&[desktop()], 1, (3, 2), whole), [4, 1, 5, 2, 6, 3]);
        assert_eq!(blues(&[desktop()], 3, (3, 2), whole), [3, 6, 2, 5, 1, 4]);
        let part = Area { x: 1, y: 1, width: 1, height: 2 };
        assert_eq!(blues(&[desktop()], 1, (3, 2), part), [2, 3]);
    }
}

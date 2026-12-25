//! Puts the updates of a live view together.

use crate::{LEVELS, TILE, jpeg, packed};
use rdbg_proto::{ScreenPart, Size};

/// More than any screen has. The other side's sizes are not trusted.
const MOST_PIXELS: usize = 16 << 20;

pub struct Decoder {
    width: usize,
    height: usize,
    columns: usize,
    tile_count: usize,
    /// Red, green, blue and 255.
    picture: Vec<u8>,
}

impl Decoder {
    pub fn new(size: Size) -> Result<Decoder, String> {
        let (width, height) = (size.width as usize, size.height as usize);
        if width == 0 || height == 0 || width.checked_mul(height).is_none_or(|n| n > MOST_PIXELS) {
            return Err(format!("bad picture size {width} x {height}"));
        }
        let columns = width.div_ceil(TILE);
        Ok(Decoder {
            width,
            height,
            columns,
            tile_count: columns * height.div_ceil(TILE),
            picture: [0, 0, 0, 255].repeat(width * height),
        })
    }

    pub fn picture(&self) -> &[u8] {
        &self.picture
    }

    pub fn apply(&mut self, part: &ScreenPart) -> Result<(), String> {
        let level = LEVELS.get(usize::from(part.level)).ok_or("bad picture level")?;
        let mut tiles = Vec::new();
        let mut next = 0;
        for &(skip, length) in &part.tiles {
            let first = next + usize::from(skip);
            next = first + usize::from(length);
            if next > self.tile_count {
                return Err("bad tile number".to_string());
            }
            tiles.extend(first..next);
        }
        if tiles.is_empty() {
            return Err("a picture part without tiles".to_string());
        }
        let side = TILE / level.scale;
        let (columns, rows) = packed(tiles.len());
        let width = columns * side;
        let image =
            jpeg::decode_bare(&part.data, width, rows * side, level.quality, level.halved_colour)?;
        for (place, tile) in tiles.into_iter().enumerate() {
            let start = (place / columns * side * width + place % columns * side) * 3;
            self.enlarge(tile, level.scale, |x, y| {
                let at = start + (y * width + x) * 3;
                [image[at], image[at + 1], image[at + 2]]
            });
        }
        Ok(())
    }

    /// Fill a tile, with soft steps between the coarse pixels.
    fn enlarge(&mut self, tile: usize, scale: usize, pixel: impl Fn(usize, usize) -> [u8; 3]) {
        let left = tile % self.columns * TILE;
        let top = tile / self.columns * TILE;
        let last = TILE / scale - 1;
        // Neighbouring coarse pixels and the share of the second one.
        let between = |position: usize| {
            let doubled = (position * 2 + 1).saturating_sub(scale);
            let first = (doubled / (2 * scale)).min(last);
            let share = if position * 2 < scale { 0 } else { doubled % (2 * scale) };
            (first, (first + 1).min(last), share as u32)
        };
        let whole = 2 * scale as u32;
        for y in 0..TILE.min(self.height - top) {
            let (above, below, down) = between(y);
            for x in 0..TILE.min(self.width - left) {
                let at = ((top + y) * self.width + left + x) * 4;
                let colour = if scale == 1 {
                    pixel(x, y)
                } else {
                    let (before, after, right) = between(x);
                    let corners =
                        [pixel(before, above), pixel(after, above), pixel(before, below), pixel(after, below)];
                    std::array::from_fn(|channel| {
                        let [a, b, c, d] = corners.map(|corner| u32::from(corner[channel]));
                        let upper = a * (whole - right) + b * right;
                        let lower = c * (whole - right) + d * right;
                        ((upper * (whole - down) + lower * down) / (whole * whole)) as u8
                    })
                };
                self.picture[at..at + 3].copy_from_slice(&colour);
            }
        }
    }
}

//! Chooses which tiles to send, and how sharp.

use crate::{LEVELS, TILE, jpeg, packed};
use rdbg_proto::{ScreenPart, Size};
use std::time::{Duration, Instant};

/// A tile that has not changed for this long is worth sending sharp.
const STILL: Duration = Duration::from_millis(250);
/// The last level costs the most and adds the least.
const STILL_FOR_BEST: Duration = Duration::from_millis(1200);
const SHARP: usize = LEVELS.len() - 2;
const BEST: usize = LEVELS.len() - 1;

#[derive(Clone, Copy)]
struct Tile {
    /// The level the hub has of the current content.
    sent: Option<usize>,
    changed: Instant,
    /// Number of the update that last contained it.
    update: u64,
}

pub struct Encoder {
    size: Size,
    columns: usize,
    picture: Vec<u8>,
    tiles: Vec<Tile>,
    /// Average bytes per tile and level so far.
    cost: [f64; LEVELS.len()],
    updates: u64,
}

impl Encoder {
    pub fn new(size: Size, now: Instant) -> Encoder {
        let columns = (size.width as usize).div_ceil(TILE);
        let rows = (size.height as usize).div_ceil(TILE);
        Encoder {
            size,
            columns,
            picture: vec![0; (size.width * size.height * 3) as usize],
            tiles: vec![Tile { sent: None, changed: now, update: 0 }; columns * rows],
            cost: [6.0, 16.0, 50.0, 140.0, 330.0],
            updates: 0,
        }
    }

    /// Take the newest picture: red, green and blue in the size of [`Self::new`].
    /// Returns whether it differs from the last one.
    pub fn update(&mut self, picture: Vec<u8>, now: Instant) -> bool {
        assert_eq!(picture.len(), self.picture.len());
        let stride = self.size.width as usize * 3;
        let mut differs = false;
        for (row, (new, old)) in picture
            .chunks_exact(stride)
            .zip(self.picture.chunks_exact(stride))
            .enumerate()
        {
            if new == old {
                continue;
            }
            differs = true;
            let first = row / TILE * self.columns;
            let tiles = &mut self.tiles[first..first + self.columns];
            for ((new, old), tile) in new.chunks(TILE * 3).zip(old.chunks(TILE * 3)).zip(tiles) {
                if new != old {
                    tile.sent = None;
                    tile.changed = now;
                }
            }
        }
        self.picture = picture;
        differs
    }

    /// The most useful tiles that fit into about `budget` bytes. Changes come
    /// first, all of them if possible; sharper versions use what is left.
    pub fn encode(&mut self, budget: usize, now: Instant) -> Vec<ScreenPart> {
        self.updates += 1;
        let mut left = budget as f64;
        let mut parts = Vec::new();
        let mut changed = self.select(|tile| tile.sent.is_none());
        if !changed.is_empty() {
            let count = changed.len() as f64;
            let level = (0..=SHARP)
                .rev()
                .find(|&level| self.cost[level] * count <= left)
                .unwrap_or(0);
            // Even the coarsest is too much for one update: take turns.
            let most = ((left * 1.5 / self.cost[level]) as usize).max(16);
            if changed.len() > most {
                changed.sort_by_key(|&index| self.tiles[index].update);
                changed.truncate(most);
                changed.sort_unstable();
            }
            left -= self.push(&mut parts, level, &changed);
        }
        for (level, still) in [(SHARP, STILL), (BEST, STILL_FOR_BEST)] {
            let most = (left / self.cost[level]) as usize;
            if most < 1 {
                break;
            }
            let mut blurred = self.select(|tile| {
                tile.sent.is_some_and(|sent| sent < level) && now.duration_since(tile.changed) >= still
            });
            if blurred.is_empty() {
                continue;
            }
            blurred.truncate(most);
            left -= self.push(&mut parts, level, &blurred);
        }
        parts
    }

    /// Whether the hub has everything in the best quality.
    pub fn is_finished(&self) -> bool {
        self.tiles.iter().all(|tile| tile.sent == Some(BEST))
    }

    fn select(&self, wanted: impl Fn(&Tile) -> bool) -> Vec<usize> {
        (0..self.tiles.len()).filter(|&index| wanted(&self.tiles[index])).collect()
    }

    fn push(&mut self, parts: &mut Vec<ScreenPart>, level: usize, tiles: &[usize]) -> f64 {
        let settings = &LEVELS[level];
        let side = TILE / settings.scale;
        let (columns, rows) = packed(tiles.len());
        let width = columns * side;
        let mut image = vec![0u8; width * rows * side * 3];
        for place in 0..columns * rows {
            // Repeating the last tile fills the image at almost no cost.
            let tile = tiles[place.min(tiles.len() - 1)];
            let left = place % columns * side;
            let top = place / columns * side;
            self.shrink(tile, settings.scale, |x, y, colour| {
                let at = ((top + y) * width + left + x) * 3;
                image[at..at + 3].copy_from_slice(&colour);
            });
        }
        let data = jpeg::encode_bare(
            &image,
            width,
            rows * side,
            settings.quality,
            settings.halved_colour,
        );
        for &tile in tiles {
            self.tiles[tile].sent = Some(level);
            self.tiles[tile].update = self.updates;
        }
        let bytes = data.len() as f64;
        if tiles.len() >= 8 {
            self.cost[level] = self.cost[level] * 0.7 + bytes / tiles.len() as f64 * 0.3;
        }
        parts.push(ScreenPart { level: level as u8, tiles: runs(tiles), data });
        bytes
    }

    /// Average `scale` x `scale` pixels each. Pixels beyond the edge of the
    /// picture repeat the last ones.
    fn shrink(&self, tile: usize, scale: usize, mut put: impl FnMut(usize, usize, [u8; 3])) {
        let (width, height) = (self.size.width as usize, self.size.height as usize);
        let left = tile % self.columns * TILE;
        let top = tile / self.columns * TILE;
        for y in 0..TILE / scale {
            for x in 0..TILE / scale {
                let mut sum = [0usize; 3];
                for row in 0..scale {
                    let line = (top + y * scale + row).min(height - 1) * width;
                    for column in 0..scale {
                        let at = (line + (left + x * scale + column).min(width - 1)) * 3;
                        for (sum, value) in sum.iter_mut().zip(&self.picture[at..at + 3]) {
                            *sum += usize::from(*value);
                        }
                    }
                }
                put(x, y, sum.map(|sum| (sum / (scale * scale)) as u8));
            }
        }
    }
}

fn runs(tiles: &[usize]) -> Vec<(u16, u16)> {
    let mut runs: Vec<(u16, u16)> = Vec::new();
    let mut next = 0;
    for &tile in tiles {
        match runs.last_mut() {
            Some((_, length)) if tile == next => *length += 1,
            _ => runs.push(((tile - next) as u16, 1)),
        }
        next = tile + 1;
    }
    runs
}

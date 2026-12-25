//! Live screen pictures for a slow link.
//!
//! The picture is split into tiles of [`TILE`] pixels. An update holds only
//! tiles that changed. When many change at once they come in a coarse
//! resolution, so that the frame rate stays up; once they stand still they are
//! sent again, sharper. The tiles of one update are packed side by side into
//! one JPEG image, whose headers both sides know and leave out.

mod decoder;
mod encoder;
mod jpeg;
mod pace;
mod picture;

pub use decoder::Decoder;
pub use encoder::Encoder;
pub use jpeg::encode as encode_jpeg;
pub use pace::Pace;
pub use picture::{Pixels, fit, scale};

/// Width and height of a tile in the picture.
pub const TILE: usize = 32;

/// How sharp a tile is sent.
struct Level {
    /// Picture pixels per sent pixel, in each direction.
    scale: usize,
    quality: u8,
    /// Colour in half the resolution. Needs tiles of 16 pixels or more,
    /// because one block of colour covers that much.
    halved_colour: bool,
}

const LEVELS: [Level; 5] = [
    Level { scale: 8, quality: 60, halved_colour: false },
    Level { scale: 4, quality: 50, halved_colour: false },
    Level { scale: 2, quality: 45, halved_colour: true },
    Level { scale: 1, quality: 45, halved_colour: true },
    Level { scale: 1, quality: 78, halved_colour: true },
];

/// Tiles next to each other in the packed image.
const PACK_COLUMNS: usize = 32;

/// Size in tiles of the image that `count` tiles are packed into.
fn packed(count: usize) -> (usize, usize) {
    (count.min(PACK_COLUMNS), count.div_ceil(PACK_COLUMNS))
}

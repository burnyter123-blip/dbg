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

const TILE: usize = 32;

struct Level {
    scale: usize,
    quality: u8,
    halved_colour: bool,
}

const LEVELS: [Level; 5] = [
    Level { scale: 8, quality: 60, halved_colour: false },
    Level { scale: 4, quality: 50, halved_colour: false },
    Level { scale: 2, quality: 45, halved_colour: true },
    Level { scale: 1, quality: 45, halved_colour: true },
    Level { scale: 1, quality: 78, halved_colour: true },
];

const PACK_COLUMNS: usize = 32;

fn packed(count: usize) -> (usize, usize) {
    (count.min(PACK_COLUMNS), count.div_ceil(PACK_COLUMNS))
}

use slint::platform::software_renderer::{PremultipliedRgbaColor, TargetPixel};
use slint::{Image, Rgba8Pixel, SharedPixelBuffer};

const WHITE: u8 = 0xfa;

#[repr(transparent)]
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct Pixel(pub u32);

impl Pixel {
    pub fn red(self) -> u8 {
        (self.0 >> 16) as u8
    }

    pub fn green(self) -> u8 {
        (self.0 >> 8) as u8
    }

    pub fn blue(self) -> u8 {
        self.0 as u8
    }
}

impl TargetPixel for Pixel {
    fn blend(&mut self, color: PremultipliedRgbaColor) {
        let rest = 255 - color.alpha as u32;
        let mix = |below: u8, above: u8| above as u32 + below as u32 * rest / 255;
        self.0 = mix(self.red(), color.red) << 16 | mix(self.green(), color.green) << 8 | mix(self.blue(), color.blue);
    }

    fn from_rgb(red: u8, green: u8, blue: u8) -> Pixel {
        Pixel((red as u32) << 16 | (green as u32) << 8 | blue as u32)
    }
}

pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<Pixel>,
}

impl Picture {
    pub fn new(width: usize, height: usize) -> Picture {
        Picture {
            width,
            height,
            pixels: vec![Pixel(0); width * height],
        }
    }

    pub fn at(&mut self, x: usize, y: usize) -> Option<&mut Pixel> {
        (x < self.width && y < self.height).then(|| &mut self.pixels[y * self.width + x])
    }
}

pub fn white_where(width: u32, height: u32, alphas: impl Iterator<Item = u8>) -> Image {
    let mut buffer = SharedPixelBuffer::<Rgba8Pixel>::new(width, height);
    for (pixel, alpha) in buffer.make_mut_slice().iter_mut().zip(alphas) {
        *pixel = Rgba8Pixel::new(WHITE, WHITE, WHITE, alpha);
    }
    Image::from_rgba8(buffer)
}

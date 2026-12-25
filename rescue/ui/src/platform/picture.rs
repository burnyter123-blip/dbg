use slint::platform::software_renderer::{PremultipliedRgbaColor, TargetPixel};
use slint::{Image, Rgba8Pixel, SharedPixelBuffer};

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
}

pub struct Alpha {
    pub width: u32,
    pub height: u32,
    pub pixels: &'static [u8],
}

impl Alpha {
    pub fn image(&self, red: u8, green: u8, blue: u8) -> Image {
        let mut buffer = SharedPixelBuffer::<Rgba8Pixel>::new(self.width, self.height);
        for (pixel, alpha) in buffer.make_mut_slice().iter_mut().zip(self.pixels) {
            *pixel = Rgba8Pixel {
                r: red,
                g: green,
                b: blue,
                a: *alpha,
            };
        }
        Image::from_rgba8(buffer)
    }
}

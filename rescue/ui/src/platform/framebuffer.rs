use super::picture::{Picture, Pixel};
use std::fs::OpenOptions;
use std::os::fd::AsRawFd;

const FBIOGET_VSCREENINFO: libc::Ioctl = 0x4600;
const FBIOGET_FSCREENINFO: libc::Ioctl = 0x4602;
const FB_VISUAL_TRUECOLOR: u32 = 2;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Channel {
    offset: u32,
    length: u32,
    msb_right: u32,
}

#[repr(C)]
#[derive(Default)]
struct Mode {
    xres: u32,
    yres: u32,
    xres_virtual: u32,
    yres_virtual: u32,
    xoffset: u32,
    yoffset: u32,
    bits_per_pixel: u32,
    grayscale: u32,
    red: Channel,
    green: Channel,
    blue: Channel,
    transp: Channel,
    rest: [u32; 20],
}

#[repr(C)]
#[derive(Default)]
struct Memory {
    id: [u8; 16],
    smem_start: libc::c_ulong,
    smem_len: u32,
    kind: u32,
    type_aux: u32,
    visual: u32,
    xpanstep: u16,
    ypanstep: u16,
    ywrapstep: u16,
    line_length: u32,
    mmio_start: libc::c_ulong,
    mmio_len: u32,
    accel: u32,
    capabilities: u16,
    reserved: [u16; 2],
}

pub struct Framebuffer {
    pub width: usize,
    pub height: usize,
    memory: &'static mut [u8],
    line_length: usize,
    bytes_per_pixel: usize,
    red: Channel,
    green: Channel,
    blue: Channel,
    shown: Vec<Pixel>,
}

impl Framebuffer {
    pub fn open() -> Option<Framebuffer> {
        let device = OpenOptions::new().read(true).write(true).open("/dev/fb0").ok()?;
        let (mut mode, mut memory) = (Mode::default(), Memory::default());
        let asked = unsafe {
            libc::ioctl(device.as_raw_fd(), FBIOGET_VSCREENINFO, &mut mode) == 0
                && libc::ioctl(device.as_raw_fd(), FBIOGET_FSCREENINFO, &mut memory) == 0
        };
        let (width, height) = (mode.xres as usize, mode.yres as usize);
        let (line_length, bytes_per_pixel) = (memory.line_length as usize, mode.bits_per_pixel as usize / 8);
        let channels = [mode.red, mode.green, mode.blue];
        if !asked
            || !(16..=32).contains(&mode.bits_per_pixel)
            || channels.iter().any(|channel| channel.length > 8)
            || memory.visual != FB_VISUAL_TRUECOLOR
            || width < 640
            || (memory.smem_len as usize) < (height - 1) * line_length + width * bytes_per_pixel
        {
            return None;
        }
        let length = memory.smem_len as usize;
        let mapped = unsafe {
            let prot = libc::PROT_READ | libc::PROT_WRITE;
            libc::mmap(
                std::ptr::null_mut(),
                length,
                prot,
                libc::MAP_SHARED,
                device.as_raw_fd(),
                0,
            )
        };
        if mapped == libc::MAP_FAILED {
            return None;
        }
        Some(Framebuffer {
            width,
            height,
            memory: unsafe { std::slice::from_raw_parts_mut(mapped.cast(), length) },
            line_length,
            bytes_per_pixel,
            red: mode.red,
            green: mode.green,
            blue: mode.blue,
            shown: vec![Pixel(u32::MAX); width * height],
        })
    }

    pub fn forget(&mut self) {
        self.shown.fill(Pixel(u32::MAX));
    }

    pub fn trust(&mut self, picture: &Picture) {
        self.shown.copy_from_slice(&picture.pixels);
    }

    pub fn show(&mut self, picture: &Picture) {
        for row in 0..self.height {
            let now = &picture.pixels[row * self.width..][..self.width];
            let before = &mut self.shown[row * self.width..][..self.width];
            let Some(from) = (0..self.width).find(|x| now[*x] != before[*x]) else {
                continue;
            };
            let to = (0..self.width).rfind(|x| now[*x] != before[*x]).unwrap() + 1;
            let line = &mut self.memory[row * self.line_length + from * self.bytes_per_pixel..];
            for (x, place) in (from..to).zip(line.chunks_exact_mut(self.bytes_per_pixel)) {
                let pixel = now[x];
                let value =
                    part(pixel.red(), self.red) | part(pixel.green(), self.green) | part(pixel.blue(), self.blue);
                place.copy_from_slice(&value.to_ne_bytes()[..self.bytes_per_pixel]);
            }
            before[from..to].copy_from_slice(&now[from..to]);
        }
    }
}

fn part(color: u8, channel: Channel) -> u32 {
    (color as u32) >> (8 - channel.length) << channel.offset
}

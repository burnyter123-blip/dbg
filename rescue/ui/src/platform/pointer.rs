use super::picture::{Picture, Pixel};
use std::fs::{File, OpenOptions};
use std::io::{ErrorKind, Read};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::fs::OpenOptionsExt;
use std::time::{Duration, Instant};

const DEVICES: usize = 64;
const EV_KEY: u16 = 1;
const EV_REL: u16 = 2;
const EV_ABS: u16 = 3;
const REL_X: u16 = 0;
const REL_Y: u16 = 1;
const REL_WHEEL: u16 = 8;
const ABS_X: u16 = 0;
const ABS_Y: u16 = 1;
const BTN_LEFT: u16 = 0x110;
const BTN_TOOL_FINGER: u16 = 0x145;
const BTN_TOUCH: u16 = 0x14a;
const KEY_MAX: usize = 0x2ff;
const INPUT_PROP_POINTER: u8 = 0;
const REACH_OF_A_TOUCHPAD: [f64; 2] = [700.0, 450.0];

const fn request(number: u16, size: usize) -> libc::Ioctl {
    (2 << 30 | (size as u32) << 16 | (b'E' as u32) << 8 | number as u32) as libc::Ioctl
}

struct Device {
    file: File,
    touchpad: bool,
    touched: bool,
    axes: [libc::input_absinfo; 2],
    last: [Option<f64>; 2],
    moved: f64,
    since: Instant,
}

impl Device {
    fn open(path: &str) -> Option<Device> {
        let file = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(path)
            .ok()?;
        let has = |kind: u16, code: u16| {
            let mut bits = [0u8; KEY_MAX / 8 + 1];
            unsafe { libc::ioctl(file.as_raw_fd(), request(0x20 + kind, bits.len()), bits.as_mut_ptr()) };
            bits[code as usize / 8] >> (code % 8) & 1 == 1
        };
        let moves = has(EV_REL, REL_X) && has(EV_KEY, BTN_LEFT);
        let places = has(EV_ABS, ABS_X) && (has(EV_KEY, BTN_LEFT) || has(EV_KEY, BTN_TOUCH));
        if !moves && !places {
            return None;
        }
        let mut properties = [0u8; 4];
        let mut axes: [libc::input_absinfo; 2] = unsafe { std::mem::zeroed() };
        unsafe {
            let size = size_of::<libc::input_absinfo>();
            libc::ioctl(
                file.as_raw_fd(),
                request(0x09, properties.len()),
                properties.as_mut_ptr(),
            );
            libc::ioctl(file.as_raw_fd(), request(0x40 + ABS_X, size), &mut axes[0]);
            libc::ioctl(file.as_raw_fd(), request(0x40 + ABS_Y, size), &mut axes[1]);
        }
        let touchpad = places && properties[0] >> INPUT_PROP_POINTER & 1 == 1 && has(EV_KEY, BTN_TOOL_FINGER);
        Some(Device {
            file,
            touchpad,
            touched: false,
            axes,
            last: [None; 2],
            moved: 0.0,
            since: Instant::now(),
        })
    }
}

fn part_of(axis: &libc::input_absinfo, value: i32) -> f64 {
    if axis.maximum > axis.minimum {
        (value - axis.minimum) as f64 / (axis.maximum - axis.minimum) as f64
    } else {
        0.0
    }
}

pub struct Pointer {
    pub x: f64,
    pub y: f64,
    pub visible: bool,
    pub pressed: bool,
    pub wheel: i32,
    placed: bool,
    devices: [Option<Device>; DEVICES],
    width: f64,
    height: f64,
    scale: f64,
}

impl Pointer {
    pub fn new(width: usize, height: usize, scale: usize) -> Pointer {
        Pointer {
            x: 0.0,
            y: 0.0,
            visible: false,
            pressed: false,
            wheel: 0,
            placed: false,
            devices: [const { None }; DEVICES],
            width: width as f64,
            height: height as f64,
            scale: scale as f64,
        }
    }

    pub fn find_devices(&mut self) {
        for (number, device) in self.devices.iter_mut().enumerate() {
            if device.is_none() {
                *device = Device::open(&format!("/dev/input/event{number}"));
            }
        }
    }

    pub fn descriptors(&self) -> impl Iterator<Item = RawFd> {
        self.devices.iter().flatten().map(|device| device.file.as_raw_fd())
    }

    pub fn read(&mut self) -> bool {
        let mut any = false;
        for number in 0..DEVICES {
            let Some(mut device) = self.devices[number].take() else {
                continue;
            };
            let mut events = [0u8; 64 * size_of::<libc::input_event>()];
            let unplugged = loop {
                match device.file.read(&mut events) {
                    Ok(length) if length > 0 => {
                        for event in events[..length].chunks_exact(size_of::<libc::input_event>()) {
                            let event: libc::input_event = unsafe { std::ptr::read_unaligned(event.as_ptr().cast()) };
                            self.take_event(&mut device, event.type_, event.code, event.value);
                        }
                        any = true;
                    }
                    Err(error) if error.kind() == ErrorKind::Interrupted => {}
                    Err(error) => break error.raw_os_error() == Some(libc::ENODEV),
                    Ok(_) => break false,
                }
            };
            if !unplugged {
                self.devices[number] = Some(device);
            }
        }
        any
    }

    fn move_to(&mut self, x: f64, y: f64) {
        self.x = x.clamp(0.0, self.width - 1.0);
        self.y = y.clamp(0.0, self.height - 1.0);
        self.visible = true;
        self.placed = true;
    }

    fn move_by(&mut self, x: f64, y: f64) {
        if !self.placed {
            self.move_to((self.width / 2.0).floor(), (self.height / 2.0).floor());
        }
        let speed = if x.hypot(y) > 6.0 { 1.8 } else { 1.0 };
        self.move_to(self.x + x * speed * self.scale, self.y + y * speed * self.scale);
    }

    fn place(&mut self, device: &mut Device, axis: usize, value: i32) {
        let now = part_of(&device.axes[axis], value);
        let last = device.last[axis].replace(now);
        if !device.touchpad {
            let mut at = [self.x, self.y];
            at[axis] = now * [self.width, self.height][axis];
            self.move_to(at[0], at[1]);
        } else if let (true, Some(last)) = (device.touched, last) {
            let mut by = [0.0; 2];
            by[axis] = (now - last) * REACH_OF_A_TOUCHPAD[axis];
            device.moved += by[axis].abs();
            self.move_by(by[0], by[1]);
        }
    }

    fn touch(&mut self, device: &mut Device, down: bool) {
        if !device.touchpad {
            self.pressed |= down;
            return;
        }
        if !down && device.moved < 8.0 && device.since.elapsed() < Duration::from_millis(250) {
            self.pressed = true;
        }
        device.touched = down;
        device.last = [None; 2];
        device.moved = 0.0;
        device.since = Instant::now();
    }

    fn take_event(&mut self, device: &mut Device, kind: u16, code: u16, value: i32) {
        match (kind, code) {
            (EV_REL, REL_X) => self.move_by(value as f64, 0.0),
            (EV_REL, REL_Y) => self.move_by(0.0, value as f64),
            (EV_REL, REL_WHEEL) => self.wheel += value,
            (EV_ABS, ABS_X | ABS_Y) => self.place(device, code as usize, value),
            (EV_KEY, BTN_LEFT) if value < 2 => self.pressed |= value == 1,
            (EV_KEY, BTN_TOUCH) if value < 2 => self.touch(device, value == 1),
            _ => {}
        }
    }
}

const ARROW: usize = 18;
const PAGE: Pixel = Pixel(0x111111);
const INK: Pixel = Pixel(0xfafafa);

#[derive(Default)]
pub struct Arrow {
    below: Vec<Pixel>,
    at: Option<(usize, usize)>,
}

impl Arrow {
    pub fn remove(&mut self, picture: &mut Picture) {
        let Some((left, top)) = self.at.take() else {
            return;
        };
        let size = self.below.len().isqrt();
        for (number, pixel) in self.below.iter().enumerate() {
            let (x, y) = (left + number % size, top + number / size);
            if let Some(place) = picture.at(x, y) {
                *place = *pixel;
            }
        }
    }

    pub fn draw(&mut self, picture: &mut Picture, pointer: &Pointer) {
        if !pointer.visible {
            return;
        }
        let (left, top, scale) = (pointer.x as usize, pointer.y as usize, pointer.scale);
        let size = ARROW * scale as usize;
        self.at = Some((left, top));
        self.below.clear();
        for number in 0..size * size {
            let (x, y) = (left + number % size, top + number / size);
            self.below.push(picture.at(x, y).map_or(PAGE, |pixel| *pixel));
        }
        for row in 0..size {
            let reach = if (row as f64) < size as f64 * 0.72 {
                row as f64 * 0.72
            } else {
                (size - row) as f64 * 1.15
            };
            for column in 0..=reach as usize {
                let edge =
                    (column as f64) < scale || column as f64 > reach - scale * 1.4 || row >= size - scale as usize;
                if let Some(pixel) = picture.at(left + column, top + row) {
                    *pixel = if edge { PAGE } else { INK };
                }
            }
        }
    }
}

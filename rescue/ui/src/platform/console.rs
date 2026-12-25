use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::fs::OpenOptionsExt;

const KDSETMODE: libc::Ioctl = 0x4b3a;
const KDGETMODE: libc::Ioctl = 0x4b3b;
const KD_TEXT: libc::c_int = 0;
const KD_GRAPHICS: libc::c_int = 1;
const VT_SETMODE: libc::Ioctl = 0x5602;
const VT_GETSTATE: libc::Ioctl = 0x5603;
const VT_RELDISP: libc::Ioctl = 0x5605;
const VT_ACTIVATE: libc::Ioctl = 0x5606;
const VT_PROCESS: libc::c_char = 1;
const VT_ACKACQ: libc::c_int = 2;

#[repr(C)]
#[derive(Default)]
struct Switching {
    mode: libc::c_char,
    waitv: libc::c_char,
    relsig: libc::c_short,
    acqsig: libc::c_short,
    frsig: libc::c_short,
}

#[repr(C)]
#[derive(Default)]
struct State {
    v_active: libc::c_ushort,
    v_signal: libc::c_ushort,
    v_state: libc::c_ushort,
}

pub struct Console {
    file: File,
}

impl Console {
    pub fn open() -> Option<Console> {
        let flags = libc::O_NOCTTY | libc::O_NONBLOCK;
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .custom_flags(flags)
            .open("/dev/tty1")
            .ok()?;
        Some(Console { file })
    }

    pub fn descriptor(&self) -> RawFd {
        self.file.as_raw_fd()
    }

    fn ask(&self, request: libc::Ioctl, argument: libc::c_long) -> bool {
        unsafe { libc::ioctl(self.descriptor(), request, argument) == 0 }
    }

    pub fn is_drawn_on(&self) -> Option<bool> {
        let mut mode: libc::c_int = 0;
        let asked = unsafe { libc::ioctl(self.descriptor(), KDGETMODE, &mut mode) == 0 };
        asked.then_some(mode == KD_GRAPHICS)
    }

    pub fn draw_on(&self, on: bool) {
        self.ask(KDSETMODE, if on { KD_GRAPHICS } else { KD_TEXT } as libc::c_long);
    }

    pub fn activate(&self, number: i32) {
        self.ask(VT_ACTIVATE, number as libc::c_long);
    }

    pub fn switch_by_signals(&self, release: libc::c_int, acquire: libc::c_int) {
        let switching = Switching {
            mode: VT_PROCESS,
            relsig: release as _,
            acqsig: acquire as _,
            ..Default::default()
        };
        unsafe { libc::ioctl(self.descriptor(), VT_SETMODE, &switching) };
    }

    pub fn release(&self) {
        self.ask(VT_RELDISP, 1);
    }

    pub fn acquire(&self) {
        self.ask(VT_RELDISP, VT_ACKACQ as libc::c_long);
    }

    pub fn is_shown(&self) -> bool {
        let mut state = State::default();
        let asked = unsafe { libc::ioctl(self.descriptor(), VT_GETSTATE, &mut state) == 0 };
        !asked || state.v_active == 1
    }

    pub fn settings(&self) -> libc::termios {
        let mut settings = unsafe { std::mem::zeroed() };
        unsafe { libc::tcgetattr(self.descriptor(), &mut settings) };
        settings
    }

    pub fn set(&self, settings: &libc::termios, when: libc::c_int) {
        unsafe { libc::tcsetattr(self.descriptor(), when, settings) };
    }

    pub fn send_raw_keys(&self) {
        let mut settings = self.settings();
        unsafe { libc::cfmakeraw(&mut settings) };
        self.set(&settings, libc::TCSAFLUSH);
    }

    pub fn send_keys_unseen(&self) {
        let mut settings = self.settings();
        settings.c_lflag &= !(libc::ICANON | libc::ECHO);
        self.set(&settings, libc::TCSANOW);
    }

    pub fn read(&self, typed: &mut [u8]) -> usize {
        (&self.file).read(typed).unwrap_or(0)
    }

    pub fn write(&self, text: &[u8]) {
        unsafe { libc::fcntl(self.descriptor(), libc::F_SETFL, 0) };
        let _ = (&self.file).write_all(text);
    }
}

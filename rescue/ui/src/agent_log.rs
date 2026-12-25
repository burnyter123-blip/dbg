use crate::Link;
use std::collections::VecDeque;
use std::ffi::CString;
use std::fs::{File, OpenOptions};
use std::io::Read;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};

const LOG: &str = "/run/rdbg.log";
const LINES: usize = 1000;
const LONGEST: usize = 4095;

pub struct AgentLog {
    pub link: Link,
    pub lines: VecDeque<String>,
    file: Option<File>,
    watch: OwnedFd,
    partial: Vec<u8>,
    count: usize,
    action: Option<usize>,
}

impl AgentLog {
    pub fn open() -> AgentLog {
        let file = OpenOptions::new().read(true).append(true).create(true).open(LOG).ok();
        let path = CString::new(LOG).unwrap();
        let watch = unsafe {
            let watch = libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK);
            libc::inotify_add_watch(watch, path.as_ptr(), libc::IN_MODIFY);
            OwnedFd::from_raw_fd(watch)
        };
        AgentLog {
            link: Link::None,
            lines: VecDeque::new(),
            file,
            watch,
            partial: Vec::new(),
            count: 0,
            action: None,
        }
    }

    pub fn descriptor(&self) -> RawFd {
        self.watch.as_raw_fd()
    }

    pub fn read(&mut self) -> bool {
        let mut events = [0u8; 4096];
        while unsafe { libc::read(self.watch.as_raw_fd(), events.as_mut_ptr().cast(), events.len()) } > 0 {}
        let Some(file) = &mut self.file else {
            return false;
        };
        let mut data = Vec::new();
        if file.read_to_end(&mut data).is_err() || data.is_empty() {
            return false;
        }
        for byte in data {
            if byte == b'\n' || self.partial.len() == LONGEST {
                let line = String::from_utf8_lossy(&self.partial).into_owned();
                self.partial.clear();
                self.add(line);
            }
            if byte >= 32 {
                self.partial.push(byte);
            }
        }
        true
    }

    fn add(&mut self, line: String) {
        if !line.is_empty() && !self.takes_connection(&line) {
            self.action = Some(self.count);
        }
        if self.lines.len() == LINES {
            self.lines.pop_front();
        }
        self.lines.push_back(line);
        self.count += 1;
    }

    fn takes_connection(&mut self, line: &str) -> bool {
        const NONE: [&str; 4] = [
            "rdbg ",
            "Waiting for the USB device",
            "Disconnected: ",
            "The agent has ended",
        ];
        if line.starts_with("Connected to ") {
            self.link = Link::Connected;
        } else if line.starts_with("Found the device") {
            self.link = Link::Waits;
        } else if NONE.iter().any(|start| line.starts_with(start)) || line.contains(" was unplugged") {
            self.link = Link::None;
        } else {
            return false;
        }
        true
    }

    pub fn last_action(&self) -> Option<&str> {
        let age = self.count - self.action? - 1;
        let line = self.lines.len().checked_sub(age + 1)?;
        Some(&self.lines[line])
    }
}

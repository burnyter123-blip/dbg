use std::fs::File;
use std::io::{ErrorKind, Read, Write};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::process::CommandExt;
use std::process::{Command, Stdio};

const FIELDS: usize = 16;
const ONLY_THE_NEWEST_COUNTS: [&str; 5] = ["done", "progress", "counts", "now", "faults"];

#[derive(Clone)]
pub struct Record {
    fields: Vec<String>,
}

impl Record {
    pub fn parse(line: &str) -> Record {
        Record {
            fields: line.splitn(FIELDS, '\t').map(unescape).collect(),
        }
    }

    pub fn kind(&self) -> &str {
        self.field(0)
    }

    pub fn is(&self, kind: &str) -> bool {
        self.kind() == kind
    }

    pub fn field(&self, number: usize) -> &str {
        self.fields.get(number).map_or("", String::as_str)
    }

    pub fn number(&self, field: usize) -> f64 {
        self.field(field).parse().unwrap_or(0.0)
    }
}

fn unescape(field: &str) -> String {
    let mut text = String::with_capacity(field.len());
    let mut letters = field.chars();
    while let Some(letter) = letters.next() {
        if letter != '\\' {
            text.push(letter);
            continue;
        }
        match letters.next() {
            Some('n') => text.push('\n'),
            Some('t') => text.push('\t'),
            Some(other) => text.push(other),
            None => text.push('\\'),
        }
    }
    text
}

#[derive(Default)]
pub struct Output {
    pub records: Vec<Record>,
}

impl Output {
    pub fn add(&mut self, line: &str) {
        let record = Record::parse(line);
        let replaces = ONLY_THE_NEWEST_COUNTS.contains(&record.kind());
        match self.records.iter_mut().rfind(|old| replaces && old.is(record.kind())) {
            Some(old) => *old = record,
            None => self.records.push(record),
        }
    }

    pub fn find(&self, kind: &str) -> Option<&Record> {
        self.records.iter().rfind(|record| record.is(kind))
    }

    pub fn has(&self, kind: &str) -> bool {
        self.find(kind).is_some()
    }

    pub fn text(&self, kind: &str) -> Option<&str> {
        self.find(kind).map(|record| record.field(1))
    }

    pub fn numbered(&self, kind: &str) -> impl Iterator<Item = (usize, &Record)> {
        self.records.iter().enumerate().filter(move |(_, record)| record.is(kind))
    }

    pub fn all(&self, kind: &str) -> impl Iterator<Item = &Record> {
        self.records.iter().filter(move |record| record.is(kind))
    }

    pub fn is_empty(&self) -> bool {
        self.records.is_empty()
    }
}

#[derive(Default)]
pub struct Job {
    pub output: Output,
    pub running: bool,
    process: libc::pid_t,
    pipe: Option<File>,
    partial: Vec<u8>,
    fresh: Option<Output>,
}

impl Job {
    pub fn start(command: &[&str]) -> Job {
        Job::start_with(command, None)
    }

    pub fn start_with(command: &[&str], input: Option<&str>) -> Job {
        let mut job = Job::default();
        let child = Command::new(command[0])
            .args(&command[1..])
            .stdin(if input.is_some() { Stdio::piped() } else { Stdio::null() })
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .process_group(0)
            .spawn();
        let Ok(mut child) = child else {
            return job;
        };
        if let (Some(mut pipe), Some(input)) = (child.stdin.take(), input) {
            let _ = pipe.write_all(input.as_bytes());
        }
        let pipe = File::from(std::os::fd::OwnedFd::from(child.stdout.take().unwrap()));
        unsafe { libc::fcntl(pipe.as_raw_fd(), libc::F_SETFL, libc::O_NONBLOCK) };
        job.process = child.id() as libc::pid_t;
        job.pipe = Some(pipe);
        job.running = true;
        job
    }

    pub fn repeat(&mut self, command: &[&str]) {
        let shown = std::mem::take(&mut self.output);
        *self = Job::start(command);
        if self.running {
            self.output = shown;
            self.fresh = Some(Output::default());
        }
    }

    pub fn stop(&self) {
        if self.running {
            unsafe { libc::kill(-self.process, libc::SIGTERM) };
        }
    }

    pub fn descriptor(&self) -> Option<RawFd> {
        self.pipe.as_ref().map(AsRawFd::as_raw_fd)
    }

    pub fn read(&mut self) -> bool {
        let mut lines = Vec::new();
        let changed = self.read_lines(|line| lines.push(line.to_string()));
        for line in &lines {
            self.fresh.as_mut().unwrap_or(&mut self.output).add(line);
        }
        if !self.running && let Some(fresh) = self.fresh.take() {
            self.output = fresh;
        }
        changed
    }

    pub fn read_lines(&mut self, mut take: impl FnMut(&str)) -> bool {
        let Some(pipe) = &mut self.pipe else {
            return false;
        };
        let mut data = [0; 1 << 16];
        let mut changed = false;
        let mut ended = false;
        while !ended {
            match pipe.read(&mut data) {
                Ok(0) => ended = true,
                Ok(length) => {
                    self.partial.extend_from_slice(&data[..length]);
                    changed = true;
                }
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                Err(_) => break,
            }
        }
        if ended {
            self.pipe = None;
            self.running = false;
        }
        while let Some(end) = self.partial.iter().position(|byte| *byte == b'\n') {
            take(&String::from_utf8_lossy(&self.partial[..end]));
            self.partial.drain(..=end);
        }
        changed || ended
    }
}

impl Drop for Job {
    fn drop(&mut self) {
        self.stop();
    }
}

pub fn reap() {
    while unsafe { libc::waitpid(-1, std::ptr::null_mut(), libc::WNOHANG) } > 0 {}
}

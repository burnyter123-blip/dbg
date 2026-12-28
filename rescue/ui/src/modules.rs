use crate::jobs::{Job, Output, Record};
use std::process::Command;
use std::time::{Duration, Instant};

#[derive(Default)]
pub struct Run {
    pub running: bool,
    pub failed: bool,
    pub started: Option<Instant>,
    pub output: Output,
}

pub struct Module {
    pub name: String,
    pub kind: String,
    pub words: String,
    pub title: String,
    pub icon: String,
    pub start: String,
    pub button: String,
    pub busy: String,
    pub idle: String,
    pub about: String,
    pub now: Run,
    pub last: Run,
    pub run: u32,
    pub seen_run: u32,
    pub shows_run: bool,
    again: bool,
    dropped: bool,
}

impl Run {
    pub fn can_stop(&self) -> bool {
        let told = |record: &&Record| record.is("final") || record.is("unfinal");
        let newest = self.output.records.iter().rfind(told);
        self.running && newest.is_none_or(|record| record.is("unfinal"))
    }
}

impl Module {
    fn new(record: &Record) -> Module {
        let field = |number| record.field(number).to_string();
        Module {
            name: field(1),
            kind: field(2),
            words: field(3),
            title: field(4),
            icon: field(5),
            start: field(6),
            button: field(7),
            busy: field(8),
            idle: field(9),
            about: field(10),
            now: Run::default(),
            last: Run::default(),
            run: 0,
            seen_run: 0,
            shows_run: false,
            again: false,
            dropped: false,
        }
    }

    pub fn is_check(&self) -> bool {
        matches!(self.kind.as_str(), "check" | "page" | "score")
    }

    pub fn shown_run(&self) -> &Run {
        if self.now.running { &self.now } else { &self.last }
    }

    pub fn unseen_run(&self) -> Option<&Run> {
        let has_ended = !self.last.output.is_empty() || self.last.failed;
        (self.now.running || (self.run != self.seen_run && has_ended)).then(|| self.shown_run())
    }

    pub fn starts_by(&self, start: &str) -> bool {
        self.start == start
    }
}

pub struct Modules {
    pub list: Vec<Module>,
    follower: Option<Job>,
    followed_at: Option<Instant>,
    asked: Vec<Job>,
    started_checks: bool,
    pub loading: Option<Tools>,
}

pub struct Tools {
    pub words: String,
    pub percent: f32,
    pub is_waiting: bool,
    pub seconds: u32,
}

impl Modules {
    pub fn list() -> Option<Modules> {
        let output = Command::new("rescue").arg("modules").output().ok()?;
        let lines = String::from_utf8_lossy(&output.stdout);
        let records = lines.lines().map(Record::parse);
        let list: Vec<Module> = records
            .filter(|record| record.is("module"))
            .map(|record| Module::new(&record))
            .collect();
        if list.is_empty() {
            return None;
        }
        Some(Modules {
            list,
            follower: None,
            followed_at: None,
            asked: Vec::new(),
            started_checks: false,
            loading: None,
        })
    }

    pub fn named(&self, name: &str) -> Option<usize> {
        self.list.iter().position(|module| module.name == name)
    }

    pub fn of_kind(&self, kind: &str) -> Option<usize> {
        self.list.iter().position(|module| module.kind == kind)
    }

    fn ask(&mut self, word: &str, module: usize, arguments: &[&str]) {
        let mut command = vec!["rescue-job", word, self.list[module].name.as_str()];
        command.extend_from_slice(arguments);
        let job = Job::start(&command);
        self.asked
            .retain(|answer| answer.running || answer.output.has("error"));
        self.asked.push(job);
    }

    pub fn start(&mut self, module: usize, arguments: &[&str]) {
        self.ask("start", module, arguments);
    }

    pub fn restart(&mut self, module: usize) {
        self.list[module].again = self.list[module].now.running;
        if !self.list[module].now.running {
            self.start(module, &[]);
        }
    }

    pub fn stop(&mut self, module: usize) {
        self.ask("stop", module, &[]);
    }

    pub fn start_error(&mut self) -> Option<String> {
        let refused = self
            .asked
            .iter()
            .position(|answer| !answer.running && answer.output.has("error"))?;
        let answer = self.asked.remove(refused);
        answer.output.text("error").map(str::to_string)
    }

    pub fn follow(&mut self) {
        let running = self.follower.as_ref().is_some_and(|follower| follower.running);
        let just_tried = self.followed_at.is_some_and(|at| at.elapsed() < Duration::from_secs(1));
        if running || just_tried {
            return;
        }
        self.followed_at = Some(Instant::now());
        self.loading = None;
        for module in &mut self.list {
            module.run = 0;
        }
        self.follower = Some(Job::start(&["rescue-job", "follow"]));
    }

    pub fn descriptors(&self) -> impl Iterator<Item = std::os::fd::RawFd> {
        self.follower.iter().chain(&self.asked).filter_map(Job::descriptor)
    }

    pub fn read(&mut self) -> bool {
        let mut changed = false;
        let mut lines = Vec::new();
        if let Some(follower) = &mut self.follower {
            changed |= follower.read_lines(|line| lines.push(line.to_string()));
        }
        for line in &lines {
            self.take_line(line);
        }
        for answer in &mut self.asked {
            changed |= answer.read();
        }
        changed
    }

    fn take_line(&mut self, line: &str) {
        let record = Record::parse(line);
        if record.is("alive") {
            self.start_checks();
            return;
        }
        if record.is("loading") {
            self.loading = Some(record.field(5)).filter(|words| !words.is_empty()).map(|words| Tools {
                words: words.to_string(),
                percent: record.field(3).parse().unwrap_or(0.0),
                is_waiting: record.field(2) == "waiting",
                seconds: record.field(4).parse().unwrap_or(0),
            });
            return;
        }
        let Some(number) = self.named(record.field(1)) else {
            return;
        };
        if record.is("job") {
            self.take_state(number, &record);
        } else if record.is("out") {
            let module = &mut self.list[number];
            if record.field(2).parse() == Ok(module.run) && !module.dropped {
                take_output(module, line);
            }
        }
    }

    fn start_checks(&mut self) {
        if self.started_checks {
            return;
        }
        self.started_checks = true;
        for number in 0..self.list.len() {
            if self.list[number].starts_by("auto") && self.list[number].run == 0 {
                self.start(number, &[]);
            }
        }
    }

    fn take_state(&mut self, number: usize, record: &Record) {
        let module = &mut self.list[number];
        let run = record.field(4).parse().unwrap_or(0);
        if run != module.run {
            let seconds = record.field(3).parse().unwrap_or(0.0);
            module.run = run;
            module.dropped = false;
            module.now = Run {
                running: true,
                failed: false,
                started: Instant::now().checked_sub(Duration::from_secs_f64(seconds)),
                output: Output::default(),
            };
        }
        if record.field(2) != "running" && module.now.running {
            let again = self.end(number, record.field(2));
            if again {
                self.start(number, &[]);
            }
        }
    }

    fn end(&mut self, number: usize, state: &str) -> bool {
        let module = &mut self.list[number];
        let now = std::mem::take(&mut module.now);
        if module.is_check() && state == "stopped" {
            module.dropped = true;
        } else {
            module.last = Run {
                running: false,
                failed: state == "failed",
                ..now
            };
        }
        std::mem::take(&mut module.again)
    }
}

fn take_output(module: &mut Module, line: &str) {
    if let Some(output) = line.splitn(4, '\t').nth(3) {
        let run = if module.now.running {
            &mut module.now
        } else {
            &mut module.last
        };
        run.output.add(output);
    }
}

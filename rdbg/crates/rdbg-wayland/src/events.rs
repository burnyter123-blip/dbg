use std::io::Read;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

use anyhow::{Result, anyhow, bail};

use crate::portal::Sharing;

const EXIT_GRACE_PERIOD: Duration = Duration::from_secs(1);

pub enum Event {
    FrameRequested,
    InputClosed,
    PermissionAnswered(Result<Sharing>),
    FormatNegotiated { width: u32, height: u32 },
    FirstFrameArrived,
    DeadlineReached,
    Failed(String),
}

pub struct Inbox {
    pub events: Receiver<Event>,
    pub unanswered_requests: usize,
}

impl Inbox {
    /// Counts frame requests and turns failures into errors; everything else
    /// is returned.
    pub fn next(&mut self, deadline: Option<Instant>) -> Result<Event> {
        let event = match deadline {
            None => self.events.recv()?,
            Some(deadline) => {
                let remaining = deadline.saturating_duration_since(Instant::now());
                match self.events.recv_timeout(remaining) {
                    Err(RecvTimeoutError::Timeout) => Event::DeadlineReached,
                    received => received?,
                }
            }
        };
        match event {
            Event::Failed(reason) => bail!(reason),
            Event::FrameRequested => self.unanswered_requests += 1,
            _ => {}
        }
        Ok(event)
    }
}

pub fn watch_input(events: Sender<Event>) {
    std::thread::spawn(move || {
        if let Err(error) = read_requests(&events) {
            let _ = events.send(Event::Failed(error.to_string()));
            return;
        }
        let _ = events.send(Event::InputClosed);
        // The main thread may be stuck writing a frame that nobody reads.
        std::thread::sleep(EXIT_GRACE_PERIOD);
        std::process::exit(0);
    });
}

fn read_requests(events: &Sender<Event>) -> Result<()> {
    let mut input = std::io::stdin().lock();
    let mut requests = [0; 64];
    loop {
        let length = input.read(&mut requests)?;
        if length == 0 {
            return Ok(());
        }
        for request in &requests[..length] {
            if *request != b'f' {
                return Err(anyhow!("unknown request {request:#04x} on stdin"));
            }
            events.send(Event::FrameRequested)?;
        }
    }
}

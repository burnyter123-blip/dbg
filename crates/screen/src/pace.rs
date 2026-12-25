//! Decides when to send the next update and how large it may be.
//!
//! The hub confirms every update. From that the agent knows what the link
//! carries, and it keeps only a little on the way: whatever waits in buffers
//! makes the picture late and holds up everything else.

use std::collections::VecDeque;
use std::time::{Duration, Instant};

/// What the Bluetooth link carries at least; faster links show soon.
const FIRST_GUESS: f64 = 12_000.0;
const SLOWEST: f64 = 2_000.0;
const FASTEST: f64 = 8_000_000.0;
const SMALLEST_UPDATE: f64 = 700.0;
const LARGEST_UPDATE: f64 = 300_000.0;
/// Smaller updates say more about the delay of the link than about its speed.
const TELLING: usize = 500;

struct Sent {
    seq: u32,
    at: Instant,
    bytes: usize,
}

fn interval(frames_per_second: u32) -> Duration {
    Duration::from_secs(1) / frames_per_second.clamp(1, 30)
}

pub struct Pace {
    interval: Duration,
    on_the_way: VecDeque<Sent>,
    /// Bytes per second.
    speed: f64,
    /// The shortest time to a confirmation seen so far.
    delay: Duration,
    last_confirmed: Option<Instant>,
    last_sent: Option<Instant>,
}

impl Pace {
    pub fn new(frames_per_second: u32) -> Pace {
        Pace {
            interval: interval(frames_per_second),
            on_the_way: VecDeque::new(),
            speed: FIRST_GUESS,
            delay: Duration::from_millis(400),
            last_confirmed: None,
            last_sent: None,
        }
    }

    /// For a new live view on the same link.
    pub fn restarted(self, frames_per_second: u32) -> Pace {
        Pace {
            interval: interval(frames_per_second),
            on_the_way: VecDeque::new(),
            last_sent: None,
            ..self
        }
    }

    pub fn interval(&self) -> Duration {
        self.interval
    }

    pub fn speed(&self) -> f64 {
        self.speed
    }

    /// How long to wait before the next update. `None`: until a confirmation.
    pub fn wait(&self, now: Instant) -> Option<Duration> {
        let on_the_way: usize = self.on_the_way.iter().map(|sent| sent.bytes).sum();
        // What arrives while a confirmation comes back, plus one update.
        let window = self.speed * (self.delay.as_secs_f64() + self.interval.as_secs_f64());
        if self.on_the_way.len() > 1 && on_the_way as f64 >= window {
            return None;
        }
        let next = self.last_sent.map_or(now, |last| last + self.interval);
        Some(next.saturating_duration_since(now))
    }

    pub fn budget(&self) -> usize {
        // A tenth is left for everything else on the link.
        let bytes = self.speed * self.interval.as_secs_f64() * 0.9;
        bytes.clamp(SMALLEST_UPDATE, LARGEST_UPDATE) as usize
    }

    pub fn sent(&mut self, seq: u32, bytes: usize, now: Instant) {
        self.on_the_way.push_back(Sent { seq, at: now, bytes });
        self.last_sent = Some(now);
    }

    pub fn confirmed(&mut self, seq: u32, now: Instant) {
        while self.on_the_way.front().is_some_and(|sent| sent.seq < seq) {
            self.on_the_way.pop_front();
        }
        let Some(sent) = self.on_the_way.pop_front_if(|sent| sent.seq == seq) else {
            return;
        };
        let took = now.duration_since(sent.at);
        // Forgets slowly, in case the link gets a longer delay.
        self.delay = took.min(self.delay + self.delay / 100);
        if sent.bytes >= TELLING {
            // Sent while the one before was still on the way: the link was busy
            // from that one's arrival until now.
            let busy_since = self.last_confirmed.filter(|&last| last > sent.at);
            let time = match busy_since {
                Some(since) => now.duration_since(since),
                None => took.saturating_sub(self.delay),
            };
            let speed = sent.bytes as f64 / time.as_secs_f64().max(0.001);
            // One lucky measurement must not flood the link.
            let speed = speed.min(self.speed * 1.6);
            self.speed = (self.speed * 0.7 + speed * 0.3).clamp(SLOWEST, FASTEST);
        }
        self.last_confirmed = Some(now);
    }
}

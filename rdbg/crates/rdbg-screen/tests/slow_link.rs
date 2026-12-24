//! A live view over a simulated Bluetooth link, in simulated time.

use rdbg_proto::{ScreenPart, Size};
use rdbg_screen::{Decoder, Encoder, Pace};
use std::collections::VecDeque;
use std::time::{Duration, Instant};

const SIZE: Size = Size { width: 1280, height: 720 };
const LINK_DELAY: Duration = Duration::from_millis(40);

fn noise(seed: u32) -> u32 {
    let mut value = seed.wrapping_mul(0x9e37_79b1);
    value ^= value >> 15;
    value = value.wrapping_mul(0x85eb_ca77);
    value ^ (value >> 13)
}

/// Something like a desktop: a gradient, and a window with lines of text.
struct Desktop {
    window: (usize, usize),
    scrolled: usize,
    typed: usize,
    video: Option<u32>,
}

impl Desktop {
    fn new() -> Desktop {
        Desktop { window: (200, 100), scrolled: 0, typed: 0, video: None }
    }

    fn draw(&self) -> Vec<u8> {
        let (width, height) = (SIZE.width as usize, SIZE.height as usize);
        let mut out = Vec::with_capacity(width * height * 3);
        for y in 0..height {
            for x in 0..width {
                let mut colour = [(x / 8) as u8, (y / 5) as u8, 150];
                let inside = x >= self.window.0
                    && y >= self.window.1
                    && x < self.window.0 + 800
                    && y < self.window.1 + 500;
                if inside {
                    let (left, top) = (x - self.window.0, y - self.window.1 + self.scrolled);
                    let (column, line) = (left / 8, top / 18);
                    let visible = line * 100 + column < 2500 + self.typed || self.scrolled > 0;
                    let glyph = noise((line * 100 + column) as u32);
                    let dot = noise(glyph % 60 * 64 + (left % 8 / 2 + top % 18 / 2 * 4) as u32);
                    let ink = visible && !glyph.is_multiple_of(6) && left % 8 < 7 && top % 18 < 12 && dot % 5 < 2;
                    colour = if ink { [30, 30, 40] } else { [250, 250, 250] };
                }
                if let Some(time) = self.video {
                    let wave = ((x as f32 / 90.0 + time as f32 / 4.0).sin() * 60.0
                        + (y as f32 / 70.0 - time as f32 / 5.0).cos() * 60.0) as i32;
                    colour = [(128 + wave) as u8, (120 - wave) as u8, (x / 8 + time as usize) as u8];
                }
                out.extend_from_slice(&colour);
            }
        }
        out
    }
}

struct Message {
    seq: u32,
    parts: Vec<ScreenPart>,
    arrives: Instant,
    drawn: Instant,
}

struct Run {
    encoder: Encoder,
    decoder: Decoder,
    pace: Pace,
    bytes_per_second: f64,
    now: Instant,
    link_free: Instant,
    on_the_way: VecDeque<Message>,
    confirmations: VecDeque<(u32, Instant)>,
    seq: u32,
    updates: usize,
    latest: Duration,
}

impl Run {
    fn new(bytes_per_second: f64, frames_per_second: u32) -> Run {
        let now = Instant::now();
        Run {
            encoder: Encoder::new(SIZE, now),
            decoder: Decoder::new(SIZE).unwrap(),
            pace: Pace::new(frames_per_second),
            bytes_per_second,
            now,
            link_free: now,
            on_the_way: VecDeque::new(),
            confirmations: VecDeque::new(),
            seq: 0,
            updates: 0,
            latest: Duration::ZERO,
        }
    }

    /// Let `seconds` pass. `change` gets the tenths of a second.
    fn pass(&mut self, desktop: &mut Desktop, seconds: f64, change: impl Fn(&mut Desktop, usize)) {
        self.updates = 0;
        self.latest = Duration::ZERO;
        let start = self.now;
        let mut picture = desktop.draw();
        let mut tenths = 0;
        while self.now < start + Duration::from_secs_f64(seconds) {
            self.now += Duration::from_millis(5);
            let now = self.now;
            if now.duration_since(start).as_millis() as usize / 100 > tenths {
                tenths += 1;
                change(desktop, tenths);
                picture = desktop.draw();
            }
            while let Some(message) = self.on_the_way.pop_front_if(|message| message.arrives <= now) {
                for part in &message.parts {
                    self.decoder.apply(part).unwrap();
                }
                self.updates += 1;
                self.latest = self.latest.max(now - message.drawn);
                self.confirmations.push_back((message.seq, now + LINK_DELAY));
            }
            while let Some((seq, _)) = self.confirmations.pop_front_if(|(_, at)| *at <= now) {
                self.pace.confirmed(seq, now);
            }
            if self.pace.wait(now) == Some(Duration::ZERO) {
                self.encoder.update(picture.clone(), now);
                let parts = self.encoder.encode(self.pace.budget(), now);
                if parts.is_empty() {
                    continue;
                }
                let bytes = parts.iter().map(|part| part.data.len() + part.tiles.len() * 2 + 4).sum();
                self.seq += 1;
                self.pace.sent(self.seq, bytes, now);
                self.link_free = self.link_free.max(now)
                    + Duration::from_secs_f64((bytes + 40) as f64 / self.bytes_per_second);
                let arrives = self.link_free + LINK_DELAY;
                self.on_the_way.push_back(Message { seq: self.seq, parts, arrives, drawn: now });
            }
        }
    }

    /// Average difference per colour value.
    fn error(&self, desktop: &Desktop) -> f64 {
        let picture = desktop.draw();
        let sum: u64 = picture
            .as_chunks::<3>()
            .0
            .iter()
            .zip(self.decoder.picture().as_chunks::<4>().0)
            .flat_map(|(a, b)| a.iter().zip(b).map(|(a, b)| u64::from(a.abs_diff(*b))))
            .sum();
        sum as f64 / picture.len() as f64
    }

    fn report(&self, what: &str, desktop: &Desktop, seconds: f64) -> (f64, u128, f64) {
        let (rate, delay, error) =
            (self.updates as f64 / seconds, self.latest.as_millis(), self.error(desktop));
        println!(
            "{what:<12} {rate:>5.1} fps, at most {delay:>4} ms old, difference {error:>5.2}, \
             speed estimate {:.0}",
            self.pace.speed()
        );
        (rate, delay, error)
    }
}

fn everyday_use(bytes_per_second: f64) {
    println!("--- {bytes_per_second} bytes per second");
    let mut desktop = Desktop::new();
    let mut run = Run::new(bytes_per_second, 10);
    run.pass(&mut desktop, 2.0, |_, _| {});
    run.report("first 2 s", &desktop, 2.0);
    run.pass(&mut desktop, 45.0, |_, _| {});
    let (_, _, error) = run.report("standing", &desktop, 45.0);
    assert!(run.encoder.is_finished());
    assert!(error < 3.0);

    run.pass(&mut desktop, 5.0, |desktop, _| desktop.typed += 1);
    let (rate, delay, _) = run.report("typing", &desktop, 5.0);
    assert!(rate > 7.0 && delay < 400);

    run.pass(&mut desktop, 5.0, |desktop, _| desktop.scrolled += 30);
    let (rate, delay, error) = run.report("scrolling", &desktop, 5.0);
    assert!(rate > 6.0 && delay < 500 && error < 40.0);

    run.pass(&mut desktop, 5.0, |desktop, _| desktop.window.0 += 5);
    let (rate, delay, _) = run.report("moving", &desktop, 5.0);
    assert!(rate > 6.0 && delay < 500);

    run.pass(&mut desktop, 5.0, |desktop, tenths| desktop.video = Some(tenths as u32));
    let (rate, delay, _) = run.report("video", &desktop, 5.0);
    assert!(rate > 6.0 && delay < 500);

    desktop.video = None;
    run.pass(&mut desktop, 45.0, |_, _| {});
    let (_, _, error) = run.report("still again", &desktop, 45.0);
    assert!(error < 3.0);
}

#[test]
fn bluetooth_at_100_kbit() {
    everyday_use(12_500.0);
}

#[test]
fn bluetooth_at_400_kbit() {
    everyday_use(50_000.0);
}

#[test]
fn fast_link() {
    everyday_use(5_000_000.0);
}

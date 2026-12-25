use crate::platform::console::Console;
use crate::platform::events::size_in;
use crate::platform::framebuffer::Framebuffer;
use crate::platform::picture::Picture;
use crate::platform::{Window, scale_of};
use crate::stills::STEPS;
use crate::{Loading, SplashWindow, loading};
use slint::ComponentHandle;
use std::fs::File;
use std::os::fd::{AsRawFd, RawFd};
use std::process::ExitCode;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

const LOADED_BEFORE: f32 = STEPS[2];
const LOADED: f32 = 96.0;
const FRAME: Duration = Duration::from_millis(50);
const COPY: &str = "live/medium_swap/filesystem.squashfs";
const SOURCE: &str = "live/medium/live/filesystem.squashfs";
const READY: &str = "rescue-ready";
const ESCAPE: u8 = 27;

static STOPPED: AtomicBool = AtomicBool::new(false);

extern "C" fn stop(_signal: libc::c_int) {
    STOPPED.store(true, Ordering::Relaxed);
}

fn time_left(seconds: f64) -> String {
    if seconds > 90.0 {
        format!("About {} minutes left", (seconds / 60.0 + 0.5) as u32)
    } else if seconds > 50.0 {
        "About a minute left".to_string()
    } else if seconds > 5.0 {
        format!("About {} seconds left", (seconds as u32 / 10 + 1) * 10)
    } else {
        "Almost done".to_string()
    }
}

fn show_details(console: &Console, run: RawFd) {
    console.draw_on(false);
    let mut messages = vec![0u8; 1 << 17];
    let read_all = 3;
    let length = unsafe { libc::klogctl(read_all, messages.as_mut_ptr().cast(), messages.len() as libc::c_int) };
    messages.truncate(length.max(0) as usize);
    let mut lines = messages.rsplit(|byte| *byte == b'\n').take(31).collect::<Vec<_>>();
    lines.reverse();
    console.write(b"\x1bc");
    console.write(&lines.join(&b'\n'));
    console.write(b"\n");
    while !STOPPED.load(Ordering::Relaxed) && size_in(run, READY).is_none() {
        if let (Some(done), Some(total)) = (size_in(run, COPY), size_in(run, SOURCE).filter(|total| *total > 0)) {
            console.write(format!("\r  Loaded {:.1} of {:.1} MB ", done as f64 / 1e6, total as f64 / 1e6).as_bytes());
        }
        std::thread::sleep(Duration::from_millis(500));
    }
}

pub fn run() -> ExitCode {
    let (Ok(run), Some(console), Some(mut framebuffer)) = (File::open("/run"), Console::open(), Framebuffer::open())
    else {
        return ExitCode::FAILURE;
    };
    let run = run.as_raw_fd();
    unsafe {
        libc::signal(libc::SIGTERM, stop as extern "C" fn(libc::c_int) as libc::sighandler_t);
        libc::signal(libc::SIGHUP, libc::SIG_IGN);
    }
    let before = console.settings();
    console.send_keys_unseen();
    console.activate(1);
    console.draw_on(true);

    let (width, height) = (framebuffer.width, framebuffer.height);
    let window = Window::open();
    window.resize(width, height, scale_of(height));
    let layout = SplashWindow::new().unwrap();
    layout.show().unwrap();
    loading::set_logo(&layout, scale_of(height));
    let loading = layout.global::<Loading>();
    let mut picture = Picture::new(width, height);

    let mut percent = LOADED_BEFORE;
    let mut copying: Option<(Instant, u64)> = None;
    let mut total = None;
    let mut details = false;
    while !STOPPED.load(Ordering::Relaxed) && size_in(run, READY).is_none() {
        let mut goal = percent;
        let (mut status, mut detail) = ("Loading the rescue system", String::new());
        match size_in(run, COPY).filter(|done| *done > 0) {
            Some(done) => {
                let (since, first) = *copying.get_or_insert_with(|| {
                    total = size_in(run, SOURCE).filter(|total| *total > 0);
                    (Instant::now(), done)
                });
                let took = since.elapsed().as_secs_f64();
                if let Some(total) = total {
                    goal = LOADED_BEFORE + (LOADED - LOADED_BEFORE) * done as f32 / total as f32;
                    if took > 3.0 && done > first && total >= done {
                        detail = time_left(took * (total - done) as f64 / (done - first) as f64);
                    }
                }
            }
            None if copying.is_some() => {
                goal = 99.0;
                status = "Starting";
            }
            None => {}
        }
        percent += (goal - percent) * 0.15;
        loading.set_percent(percent);
        loading.set_status(status.into());
        loading.set_detail(detail.into());
        window.draw(&mut picture);
        framebuffer.show(&picture);

        let mut key = [0];
        if console.read(&mut key) == 1 && key[0] == ESCAPE {
            details = true;
            show_details(&console, run);
            break;
        }
        std::thread::sleep(FRAME);
    }
    let stopped = STOPPED.load(Ordering::Relaxed);
    if !stopped && !details {
        loading.set_percent(100.0);
        loading.set_status("Starting".into());
        loading.set_detail("".into());
        window.draw(&mut picture);
        framebuffer.show(&picture);
        std::thread::sleep(Duration::from_millis(300));
    }
    console.set(&before, libc::TCSANOW);
    if stopped {
        console.draw_on(false);
    }
    ExitCode::SUCCESS
}

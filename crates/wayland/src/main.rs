mod card;
mod desktop;
mod events;
mod geometry;
mod gpu;
mod memory;
mod pipewire;
mod pod;
mod portal;
mod protocol;
mod root;
mod screen;
mod software;

use std::fs::File;
use std::io::{BufWriter, Write};
use std::os::fd::AsFd;
use std::process::ExitCode;
use std::sync::mpsc::channel;
use std::time::{Duration, Instant};

use anyhow::{Context, Result, anyhow, bail};
use serde_json::json;

use crate::desktop::Place;
use crate::events::{Event, Inbox, watch_input};
use crate::pipewire::PipeWire;
use crate::protocol::Frame;
use crate::screen::ScreenStream;

const FORMAT_TIMEOUT: Duration = Duration::from_secs(10);
const FIRST_FRAME_TIMEOUT: Duration = Duration::from_secs(5);

fn main() -> ExitCode {
    let output = std::io::stdout().as_fd().try_clone_to_owned().expect("stdout is not open");
    let mut output = BufWriter::new(File::from(output));

    let result = match std::env::args().nth(1).as_deref() {
        None => run(&mut output),
        Some("--root") => root::run(&mut output),
        Some(other) => Err(anyhow!("unknown option {other}")),
    };
    let Err(error) = result else {
        return ExitCode::SUCCESS;
    };
    let text = describe(&error);
    if protocol::write_error(&mut output, &text).is_err() {
        eprintln!("rdbg-wayland: {text}");
    }
    ExitCode::FAILURE
}

fn describe(error: &anyhow::Error) -> String {
    let mut text = String::new();
    for cause in error.chain().map(ToString::to_string) {
        if text.is_empty() {
            text = cause;
        } else if !text.contains(&cause) {
            text = format!("{text}: {cause}");
        }
    }
    text
}

fn run(output: &mut impl Write) -> Result<()> {
    let pipewire = PipeWire::load()?;

    let (sender, events) = channel();
    let mut inbox = Inbox { events, unanswered_requests: 0 };
    watch_input(sender.clone());
    portal::ask_for_permission(sender.clone());

    let (sharing, remote) = loop {
        match inbox.next(None)? {
            Event::InputClosed => return Ok(()),
            Event::PermissionAnswered(answer) => break answer?,
            _ => {}
        }
    };

    let stream = ScreenStream::connect(pipewire, remote, sharing.node_id, sender)?;
    let deadline = Instant::now() + FORMAT_TIMEOUT;
    let frame_size = loop {
        match inbox.next(Some(deadline))? {
            Event::InputClosed => return sharing.close(),
            Event::FormatNegotiated { width, height } => break (width, height),
            Event::DeadlineReached => bail!("the desktop allowed the screen but does not send it"),
            _ => {}
        }
    };
    let (width, height) = sharing.size.unwrap_or((frame_size.0 as i32, frame_size.1 as i32));
    let started = json!({
        "x": sharing.position.map(|(x, _)| x),
        "y": sharing.position.map(|(_, y)| y),
        "width": width,
        "height": height,
        "desktop": desktop::read_area().ok().map(Place::describe),
    });
    protocol::write_started(output, &started)?;

    answer_requests(&mut inbox, &stream, output)?;
    drop(stream);
    sharing.close()
}

fn answer_requests(inbox: &mut Inbox, stream: &ScreenStream, output: &mut impl Write) -> Result<()> {
    let mut frame = Frame::default();
    let mut first_frame_deadline = None;
    let mut has_frame = false;
    loop {
        if inbox.unanswered_requests > 0 && !has_frame && first_frame_deadline.is_none() {
            first_frame_deadline = Some(Instant::now() + FIRST_FRAME_TIMEOUT);
        }
        while has_frame && inbox.unanswered_requests > 0 {
            if stream.take_newest_frame(&mut frame) {
                protocol::write_frame(output, &frame)
            } else {
                protocol::write_nothing_new(output)
            }
            .context("writing to stdout")?;
            inbox.unanswered_requests -= 1;
        }
        match inbox.next(first_frame_deadline)? {
            Event::InputClosed => return Ok(()),
            Event::DeadlineReached => bail!(
                "the desktop allowed the screen but sends no picture of it yet; \
                 some desktops only do so when something on it moves, such as the mouse"
            ),
            Event::FirstFrameArrived => {
                has_frame = true;
                first_frame_deadline = None;
            }
            _ => {}
        }
    }
}

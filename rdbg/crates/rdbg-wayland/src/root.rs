//! Reads the screens from the kernel. This needs root and works with every
//! desktop, on the login screen and on the text console. The desktop does not
//! ask anybody: whoever is at the PC agreed by starting the agent as root.

use std::cmp::Reverse;
use std::io::{BufReader, Read, Write};

use anyhow::{Context, Result, bail, ensure};

use crate::card::{Card, Layer, Monitor, cards};
use crate::desktop::{self, Output};
use crate::geometry::Transform;
use crate::gpu::Gpu;
use crate::protocol::{self, Area, Frame, RootScreen};
use crate::software;

struct Screen {
    card: usize,
    monitor: Monitor,
    transform: Transform,
}

struct Source {
    card: Card,
    /// None for drivers that only the processor draws for.
    gpu: Option<Gpu>,
}

impl Source {
    fn draw(&mut self, layers: &[Layer], screen: &Screen, area: Area, frame: &mut Frame) -> Result<()> {
        let panel = screen.monitor.size;
        match &mut self.gpu {
            Some(gpu) => gpu.draw(layers, screen.transform, panel, area, frame),
            None => software::draw(layers, screen.transform, panel, area, frame),
        }
    }
}

pub fn run(output: &mut impl Write) -> Result<()> {
    let mut sources: Vec<Source> = cards()?
        .into_iter()
        .map(|card| Source {
            gpu: Gpu::open(&card.path)
                .inspect_err(|error| eprintln!("rdbg-wayland: {}: {error:#}", card.path.display()))
                .ok(),
            card,
        })
        .collect();
    let mut screens = list(&sources, output)?;
    let mut frame = Frame::default();
    let mut input = BufReader::new(std::io::stdin().lock());
    let mut request = [0];
    while input.read(&mut request)? == 1 {
        match request[0] {
            b'l' => screens = list(&sources, output)?,
            b'g' => {
                let [index, x, y, width, height] = read_numbers(&mut input)?;
                let screen = screens.get(index as usize).context("there is no such screen")?;
                let area = Area { x, y, width, height };
                grab(&mut sources[screen.card], screen, area, &mut frame)?;
                protocol::write_frame(output, &frame).context("writing to stdout")?;
            }
            other => bail!("unknown request {other:#04x} on stdin"),
        }
    }
    Ok(())
}

fn read_numbers<const COUNT: usize>(input: &mut impl Read) -> Result<[u32; COUNT]> {
    let mut numbers = [0; COUNT];
    for number in &mut numbers {
        let mut bytes = [0; 4];
        input.read_exact(&mut bytes)?;
        *number = u32::from_le_bytes(bytes);
    }
    Ok(numbers)
}

fn grab(source: &mut Source, screen: &Screen, area: Area, frame: &mut Frame) -> Result<()> {
    let (width, height) = screen.transform.upright_size(screen.monitor.size);
    let fits = |start: u32, length: u32, end: u32| length > 0 && u64::from(start) + u64::from(length) <= end.into();
    ensure!(
        fits(area.x, area.width, width) && fits(area.y, area.height, height),
        "the area does not fit on the screen"
    );
    let layers = source.card.layers(&screen.monitor)?;
    source.draw(&layers, screen, area, frame)
}

fn list(sources: &[Source], output: &mut impl Write) -> Result<Vec<Screen>> {
    let mut found = Vec::new();
    for (card, source) in sources.iter().enumerate() {
        for monitor in source.card.monitors()? {
            found.push((card, monitor));
        }
    }
    // Nobody says which one is the main one; most likely it is the largest.
    found.sort_by_key(|(_, monitor)| Reverse(monitor.size.0 * monitor.size.1));
    ensure!(!found.is_empty(), "no monitor of this PC is switched on");
    let names: Vec<&str> = found.iter().map(|(_, monitor)| monitor.name.as_str()).collect();
    let layout = desktop::find_layout(&names);
    let output_of = |name: &str| -> Option<&Output> { layout.iter().find(|output| output.name == name) };

    let mut screens = Vec::new();
    let mut described = Vec::new();
    for (card, monitor) in found {
        let place = output_of(&monitor.name);
        let transform = place.map_or(Transform::default(), |output| output.transform);
        described.push(RootScreen {
            name: monitor.name.clone(),
            size: transform.upright_size(monitor.size),
            place: place.map(|output| output.area),
        });
        screens.push(Screen { card, monitor, transform });
    }
    protocol::write_screens(output, &described, desktop::enclosing_area(&layout)).context("writing to stdout")?;
    Ok(screens)
}

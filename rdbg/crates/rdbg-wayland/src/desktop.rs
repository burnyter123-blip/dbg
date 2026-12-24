//! The monitors in the logical coordinates of the compositor. The portal gives
//! the chosen monitor in the same space.

use std::os::unix::fs::MetadataExt;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;

use anyhow::{Context, Result};
use wayland_client::globals::{GlobalList, GlobalListContents, registry_queue_init};
use wayland_client::protocol::wl_output::{self, WlOutput};
use wayland_client::protocol::wl_registry::WlRegistry;
use wayland_client::{Connection, Dispatch, Proxy, QueueHandle, delegate_noop};
use wayland_protocols::xdg::xdg_output::zv1::client::zxdg_output_manager_v1::ZxdgOutputManagerV1;
use wayland_protocols::xdg::xdg_output::zv1::client::zxdg_output_v1::{self, ZxdgOutputV1};

use crate::geometry::Transform;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Place {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

#[derive(Clone, Debug, Default)]
pub struct Output {
    /// The name of the connector, such as `DP-1`.
    pub name: String,
    pub area: Place,
    pub transform: Transform,
}

struct Outputs(Vec<Output>);

/// The area that all monitors cover together.
pub fn read_area() -> Result<Place> {
    let outputs = read_outputs(&Connection::connect_to_env()?)?;
    enclosing_area(&outputs).context("the compositor has no monitors")
}

/// The outputs of the desktop that is shown on monitors with these names. Empty
/// on the text console and with an X server.
pub fn find_layout(names: &[&str]) -> Vec<Output> {
    sockets()
        .into_iter()
        .filter_map(|path| {
            let connection = Connection::from_socket(UnixStream::connect(path).ok()?).ok()?;
            read_outputs(&connection).ok()
        })
        .find(|outputs| outputs.iter().any(|output| names.contains(&output.name.as_str())))
        .unwrap_or_default()
}

/// Several people can be logged in. The one at the screen comes first.
fn sockets() -> Vec<PathBuf> {
    let seat = std::fs::read_to_string("/run/systemd/seats/seat0").unwrap_or_default();
    let active = seat.lines().find_map(|line| line.strip_prefix("ACTIVE_UID=")?.parse::<u32>().ok());
    let entries = |path: PathBuf| std::fs::read_dir(path).into_iter().flatten().flatten().map(|entry| entry.path());
    let mut sockets: Vec<PathBuf> = entries("/run/user".into())
        .flat_map(entries)
        .filter(|path| {
            let name = path.file_name().unwrap_or_default().to_string_lossy();
            name.starts_with("wayland-") && !name.ends_with(".lock")
        })
        .collect();
    sockets.sort_by_key(|path| {
        let owner = path.metadata().ok().map(|metadata| metadata.uid());
        (active.is_none() || owner != active, path.clone())
    });
    sockets
}

fn read_outputs(connection: &Connection) -> Result<Vec<Output>> {
    let (globals, mut queue) = registry_queue_init::<Outputs>(connection)?;
    let handle = queue.handle();
    let manager: ZxdgOutputManagerV1 = globals.bind(&handle, 1..=3, ())?;
    let mut outputs = Outputs(Vec::new());
    for output in bind_outputs(&globals, &handle) {
        manager.get_xdg_output(&output, &handle, outputs.0.len());
        outputs.0.push(Output::default());
    }
    queue.roundtrip(&mut outputs)?;
    Ok(outputs.0)
}

fn bind_outputs(globals: &GlobalList, handle: &QueueHandle<Outputs>) -> Vec<WlOutput> {
    globals
        .contents()
        .clone_list()
        .into_iter()
        .filter(|global| global.interface == WlOutput::interface().name)
        .enumerate()
        .map(|(index, global)| globals.registry().bind(global.name, 1, handle, index))
        .collect()
}

pub fn enclosing_area(outputs: &[Output]) -> Option<Place> {
    let areas = || outputs.iter().map(|output| output.area);
    let x = areas().map(|area| area.x).min()?;
    let y = areas().map(|area| area.y).min()?;
    let right = areas().map(|area| area.x + area.width).max()?;
    let bottom = areas().map(|area| area.y + area.height).max()?;
    Some(Place {
        x,
        y,
        width: right - x,
        height: bottom - y,
    })
}

impl Dispatch<ZxdgOutputV1, usize> for Outputs {
    fn event(
        outputs: &mut Self,
        _: &ZxdgOutputV1,
        event: zxdg_output_v1::Event,
        index: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let output = &mut outputs.0[*index];
        match event {
            zxdg_output_v1::Event::LogicalPosition { x, y } => (output.area.x, output.area.y) = (x, y),
            zxdg_output_v1::Event::LogicalSize { width, height } => {
                (output.area.width, output.area.height) = (width, height);
            }
            zxdg_output_v1::Event::Name { name } => output.name = name,
            _ => {}
        }
    }
}

impl Dispatch<WlOutput, usize> for Outputs {
    fn event(
        outputs: &mut Self,
        _: &WlOutput,
        event: wl_output::Event,
        index: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Geometry { transform, .. } = event {
            outputs.0[*index].transform = Transform(transform.into());
        }
    }
}

impl Dispatch<WlRegistry, GlobalListContents> for Outputs {
    fn event(
        _: &mut Self,
        _: &WlRegistry,
        _: <WlRegistry as Proxy>::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

delegate_noop!(Outputs: ignore ZxdgOutputManagerV1);

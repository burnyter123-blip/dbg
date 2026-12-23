//! The area that all monitors cover together, in the logical coordinates of
//! the compositor. The portal gives the chosen monitor in the same space.

use anyhow::{Context, Result};
use wayland_client::globals::{GlobalList, GlobalListContents, registry_queue_init};
use wayland_client::protocol::wl_output::WlOutput;
use wayland_client::protocol::wl_registry::WlRegistry;
use wayland_client::{Connection, Dispatch, Proxy, QueueHandle, delegate_noop};
use wayland_protocols::xdg::xdg_output::zv1::client::zxdg_output_manager_v1::ZxdgOutputManagerV1;
use wayland_protocols::xdg::xdg_output::zv1::client::zxdg_output_v1::{Event, ZxdgOutputV1};

#[derive(Clone, Copy, Default)]
pub struct Area {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

struct Monitors(Vec<Area>);

pub fn read_area() -> Result<Area> {
    let connection = Connection::connect_to_env()?;
    let (globals, mut queue) = registry_queue_init::<Monitors>(&connection)?;
    let handle = queue.handle();
    let manager: ZxdgOutputManagerV1 = globals.bind(&handle, 1..=3, ())?;
    let mut monitors = Monitors(Vec::new());
    for output in bind_outputs(&globals, &handle) {
        manager.get_xdg_output(&output, &handle, monitors.0.len());
        monitors.0.push(Area::default());
    }
    queue.roundtrip(&mut monitors)?;
    enclosing_area(&monitors.0).context("the compositor has no monitors")
}

fn bind_outputs(globals: &GlobalList, handle: &QueueHandle<Monitors>) -> Vec<WlOutput> {
    globals
        .contents()
        .clone_list()
        .into_iter()
        .filter(|global| global.interface == WlOutput::interface().name)
        .map(|global| globals.registry().bind(global.name, 1, handle, ()))
        .collect()
}

fn enclosing_area(monitors: &[Area]) -> Option<Area> {
    let x = monitors.iter().map(|monitor| monitor.x).min()?;
    let y = monitors.iter().map(|monitor| monitor.y).min()?;
    let right = monitors.iter().map(|monitor| monitor.x + monitor.width).max()?;
    let bottom = monitors.iter().map(|monitor| monitor.y + monitor.height).max()?;
    Some(Area {
        x,
        y,
        width: right - x,
        height: bottom - y,
    })
}

impl Dispatch<ZxdgOutputV1, usize> for Monitors {
    fn event(
        monitors: &mut Self,
        _: &ZxdgOutputV1,
        event: Event,
        index: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let monitor = &mut monitors.0[*index];
        match event {
            Event::LogicalPosition { x, y } => (monitor.x, monitor.y) = (x, y),
            Event::LogicalSize { width, height } => (monitor.width, monitor.height) = (width, height),
            _ => {}
        }
    }
}

impl Dispatch<WlRegistry, GlobalListContents> for Monitors {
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

delegate_noop!(Monitors: ignore WlOutput);
delegate_noop!(Monitors: ignore ZxdgOutputManagerV1);

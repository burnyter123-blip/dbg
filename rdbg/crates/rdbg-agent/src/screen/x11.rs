//! Screens of an X11 desktop.

use super::{Capture, Grab};
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use rdbg_screen::Pixels;
use x11rb::connection::Connection;
use x11rb::protocol::randr::ConnectionExt as _;
use x11rb::protocol::xproto::{ConnectionExt as _, ImageFormat, ImageOrder, Window};
use x11rb::rust_connection::RustConnection;

pub struct Desktop {
    connection: RustConnection,
    root: Window,
    size: Size,
}

fn failed(problem: impl std::fmt::Display) -> String {
    format!("the X server refused: {problem}")
}

impl Desktop {
    pub fn open() -> Result<Desktop, String> {
        let (connection, number) = x11rb::connect(None).map_err(|problem| {
            format!(
                "cannot reach the desktop of this PC ({problem}); rdbg must be started from \
                 within the desktop"
            )
        })?;
        let xwayland = connection
            .query_extension(b"XWAYLAND")
            .map_err(failed)?
            .reply()
            .map_err(failed)?;
        if xwayland.present {
            return Err("this desktop uses Wayland, where only a program of the logged-in user \
                may ask to see the screen; start rdbg without administrator rights"
                .to_string());
        }
        let setup = connection.setup();
        let screen = &setup.roots[number];
        let format = setup.pixmap_formats.iter().find(|format| format.depth == screen.root_depth);
        let is_supported = matches!(screen.root_depth, 24 | 32)
            && format.is_some_and(|format| format.bits_per_pixel == 32)
            && setup.image_byte_order == ImageOrder::LSB_FIRST;
        if !is_supported {
            return Err(format!("screens with {} bit colour are not supported", screen.root_depth));
        }
        let root = screen.root;
        let size = Size {
            width: screen.width_in_pixels.into(),
            height: screen.height_in_pixels.into(),
        };
        Ok(Desktop { connection, root, size })
    }
}

impl Capture for Desktop {
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        let root = self
            .connection
            .get_geometry(self.root)
            .map_err(failed)?
            .reply()
            .map_err(failed)?;
        self.size = Size { width: root.width.into(), height: root.height.into() };
        let monitors = self
            .connection
            .randr_get_monitors(self.root, true)
            .map_err(failed)?
            .reply()
            .map_err(failed)?
            .monitors;
        let mut screens = Vec::new();
        for monitor in monitors {
            let name = self
                .connection
                .get_atom_name(monitor.name)
                .map_err(failed)?
                .reply()
                .map_err(failed)?
                .name;
            screens.push(ScreenInfo {
                index: 0,
                name: String::from_utf8_lossy(&name).into_owned(),
                x: monitor.x.into(),
                y: monitor.y.into(),
                size: Size { width: monitor.width.into(), height: monitor.height.into() },
                primary: monitor.primary,
            });
        }
        screens.sort_by_key(|screen| (!screen.primary, screen.x, screen.y));
        if screens.is_empty() {
            screens.push(ScreenInfo {
                index: 0,
                name: "Screen".to_string(),
                x: 0,
                y: 0,
                size: self.size,
                primary: true,
            });
        }
        for (index, screen) in screens.iter_mut().enumerate() {
            screen.index = index as u32;
        }
        Ok(screens)
    }

    fn grab(&mut self, screen: &ScreenInfo, area: Area, _fresh: bool) -> Result<Grab, String> {
        let image = self
            .connection
            .get_image(
                ImageFormat::Z_PIXMAP,
                self.root,
                (screen.x + area.x as i32) as i16,
                (screen.y + area.y as i32) as i16,
                area.width as u16,
                area.height as u16,
                !0,
            )
            .map_err(failed)?
            .reply()
            .map_err(|problem| format!("cannot read the screen; did its size change? ({problem})"))?;
        Ok(Grab::New(Pixels {
            width: area.width as usize,
            height: area.height as usize,
            bytes: image.data,
        }))
    }

    fn pointer(&mut self, screen: &ScreenInfo) -> Option<(u32, u32)> {
        let pointer = self.connection.query_pointer(self.root).ok()?.reply().ok()?;
        let x = u32::try_from(i32::from(pointer.root_x) - screen.x).ok()?;
        let y = u32::try_from(i32::from(pointer.root_y) - screen.y).ok()?;
        (x < screen.size.width && y < screen.size.height).then_some((x, y))
    }

    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String> {
        let (x, y) = ((screen.x + x as i32) as i16, (screen.y + y as i32) as i16);
        self.connection
            .warp_pointer(x11rb::NONE, self.root, 0, 0, 0, 0, x, y)
            .map_err(failed)?
            .check()
            .map_err(failed)?;
        Ok(Response::PointerMoved)
    }
}

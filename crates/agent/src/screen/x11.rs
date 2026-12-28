use super::{Capture, Grab, in_order, on_screen};
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use rdbg_screen::Pixels;
use x11rb::connection::Connection;
use x11rb::cookie::Cookie;
use x11rb::errors::ConnectionError;
use x11rb::protocol::randr::ConnectionExt as _;
use x11rb::protocol::xproto::{ConnectionExt as _, ImageFormat, ImageOrder, Window};
use x11rb::rust_connection::RustConnection;
use x11rb::x11_utils::TryParse;

pub struct Desktop {
    connection: RustConnection,
    root: Window,
}

fn failed(problem: impl std::fmt::Display) -> String {
    format!("the X server refused: {problem}")
}

fn reply<R: TryParse>(asked: Result<Cookie<'_, RustConnection, R>, ConnectionError>) -> Result<R, String> {
    asked.map_err(failed)?.reply().map_err(failed)
}

impl Desktop {
    pub fn open() -> Result<Desktop, String> {
        let (connection, number) = x11rb::connect(None).map_err(|problem| {
            format!(
                "cannot reach the desktop of this PC ({problem}); rdbg must be started from \
                 within the desktop"
            )
        })?;
        if reply(connection.query_extension(b"XWAYLAND"))?.present {
            return Err("this desktop uses Wayland, so its screen can only be seen \
                with administrator rights or by rdbg started from within the desktop"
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
        Ok(Desktop { connection, root })
    }
}

impl Capture for Desktop {
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        let mut screens = Vec::new();
        for monitor in reply(self.connection.randr_get_monitors(self.root, true))?.monitors {
            let name = reply(self.connection.get_atom_name(monitor.name))?.name;
            screens.push(ScreenInfo {
                index: 0,
                name: String::from_utf8_lossy(&name).into_owned(),
                x: monitor.x.into(),
                y: monitor.y.into(),
                size: Size { width: monitor.width.into(), height: monitor.height.into() },
                primary: monitor.primary,
            });
        }
        if screens.is_empty() {
            let root = reply(self.connection.get_geometry(self.root))?;
            screens.push(ScreenInfo {
                index: 0,
                name: "Screen".to_string(),
                x: 0,
                y: 0,
                size: Size { width: root.width.into(), height: root.height.into() },
                primary: true,
            });
        }
        Ok(in_order(screens))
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
        let pointer = reply(self.connection.query_pointer(self.root)).ok()?;
        on_screen(screen, pointer.root_x.into(), pointer.root_y.into())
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

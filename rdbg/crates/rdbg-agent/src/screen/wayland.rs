//! The screen of a Wayland desktop that the person at the PC has chosen in the
//! dialog of the desktop, through the helper program.

use super::helper::{Helper, Place, middle_of, read_frame};
use super::{Capture, Grab};
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use rdbg_screen::Pixels;

pub fn is_running() -> bool {
    std::env::var_os("WAYLAND_DISPLAY").is_some_and(|name| !name.is_empty())
}

struct Sharing {
    helper: Helper,
    /// The chosen screen on the desktop, and the whole desktop.
    place: Option<(Place, Place)>,
    newest: Pixels,
}

impl Sharing {
    /// Waits for the answer of the person at the PC.
    fn start() -> Result<Sharing, String> {
        let mut helper = Helper::start(&[])?;
        let started = helper.receive_json(b'S')?;
        let place = Place::from(&started).zip(Place::from(&started["desktop"]));
        let newest = Pixels { width: 0, height: 0, bytes: Vec::new() };
        let mut sharing = Sharing { helper, place, newest };
        if !sharing.refresh()? {
            return Err("the desktop does not deliver a picture".to_string());
        }
        Ok(sharing)
    }

    /// Get the newest picture. Returns whether it is another one.
    fn refresh(&mut self) -> Result<bool, String> {
        self.helper.send(b"f");
        match self.helper.receive()? {
            (b'N', _) => Ok(false),
            (b'F', payload) => {
                self.newest = read_frame(payload)?;
                Ok(true)
            }
            _ => Err("unexpected answer from rdbg-wayland".to_string()),
        }
    }
}

#[derive(Default)]
pub struct Desktop(Option<Sharing>);

impl Desktop {
    fn sharing(&mut self) -> Result<&mut Sharing, String> {
        self.0.as_mut().ok_or_else(|| "the screen is not shared yet".to_string())
    }
}

impl Capture for Desktop {
    fn prepare(&mut self) -> Result<(), String> {
        if self.0.is_none() {
            self.0 = Some(Sharing::start()?);
        }
        Ok(())
    }

    /// The size is 0 x 0 until the person at the PC has chosen a screen.
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        let size = self.0.as_ref().map_or(Size { width: 0, height: 0 }, |sharing| Size {
            width: sharing.newest.width as u32,
            height: sharing.newest.height as u32,
        });
        let name = "Chosen at the PC".to_string();
        Ok(vec![ScreenInfo { index: 0, name, x: 0, y: 0, size, primary: true }])
    }

    fn grab(&mut self, screen: &ScreenInfo, area: Area, fresh: bool) -> Result<Grab, String> {
        let sharing = self.sharing()?;
        let is_new = sharing.refresh()?;
        let newest = &sharing.newest;
        if (newest.width, newest.height) != (screen.size.width as usize, screen.size.height as usize) {
            return Err("the size of the screen has changed".to_string());
        }
        if !is_new && !fresh {
            return Ok(Grab::Same);
        }
        let (width, height) = (area.width as usize, area.height as usize);
        let mut bytes = Vec::with_capacity(width * height * 4);
        for row in 0..height {
            let start = ((area.y as usize + row) * newest.width + area.x as usize) * 4;
            bytes.extend_from_slice(&newest.bytes[start..start + width * 4]);
        }
        Ok(Grab::New(Pixels { width, height, bytes }))
    }

    /// The desktop draws it into the picture.
    fn pointer(&mut self, _screen: &ScreenInfo) -> Option<(u32, u32)> {
        None
    }

    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String> {
        let (place, desktop) = self
            .sharing()?
            .place
            .ok_or("this desktop does not say where the shared screen is")?;
        Ok(place.point_at(&desktop, (middle_of(x, screen.size.width), middle_of(y, screen.size.height))))
    }
}

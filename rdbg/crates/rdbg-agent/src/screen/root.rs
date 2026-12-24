//! All screens of a PC, read from the kernel by the helper program. This works
//! with every desktop and on the login screen, but only as root.

use super::helper::{Helper, Place, middle_of, read_frame};
use super::{Capture, Grab};
use crate::platform::is_elevated;
use rdbg_proto::{Area, Response, ScreenInfo, Size};
use serde_json::Value;

/// Programs of root cannot take part in a Wayland desktop. An X server is
/// better asked directly.
pub fn is_needed() -> bool {
    is_elevated() && active_session_type().as_deref() != Some("x11")
}

/// What is on the monitors right now, according to systemd.
fn active_session_type() -> Option<String> {
    let value = |path: String, key: &str| {
        let text = std::fs::read_to_string(path).ok()?;
        text.lines().find_map(|line| Some(line.strip_prefix(key)?.strip_prefix('=')?.to_string()))
    };
    let session = value("/run/systemd/seats/seat0".to_string(), "ACTIVE")?;
    value(format!("/run/systemd/sessions/{session}"), "TYPE")
}

#[derive(Debug, PartialEq)]
struct Screens {
    list: Vec<ScreenInfo>,
    /// Where each one is on the desktop, if that is known.
    places: Vec<Option<Place>>,
    desktop: Option<Place>,
}

impl Screens {
    fn from(message: &Value) -> Option<Screens> {
        let described = message["screens"].as_array()?;
        let places: Vec<_> = described.iter().map(|screen| Place::from(&screen["place"])).collect();
        let list = described
            .iter()
            .zip(&places)
            .enumerate()
            .map(|(index, (screen, place))| {
                Some(ScreenInfo {
                    index: index as u32,
                    name: screen["name"].as_str()?.to_string(),
                    x: place.map_or(0, |place| place.x as i32),
                    y: place.map_or(0, |place| place.y as i32),
                    size: Size {
                        width: screen["width"].as_u64()? as u32,
                        height: screen["height"].as_u64()? as u32,
                    },
                    primary: index == 0,
                })
            })
            .collect::<Option<Vec<_>>>()?;
        Some(Screens { list, places, desktop: Place::from(&message["desktop"]) })
    }
}

pub struct Desktop {
    helper: Helper,
    screens: Screens,
}

fn receive_screens(helper: &mut Helper) -> Result<Screens, String> {
    let message = helper.receive_json(b'L')?;
    Screens::from(&message).ok_or_else(|| "bad answer from rdbg-wayland".to_string())
}

impl Desktop {
    pub fn open() -> Result<Desktop, String> {
        let mut helper = Helper::start(&["--root"])?;
        let screens = receive_screens(&mut helper)?;
        Ok(Desktop { helper, screens })
    }
}

impl Capture for Desktop {
    fn screens(&mut self) -> Result<Vec<ScreenInfo>, String> {
        self.helper.send(b"l");
        self.screens = receive_screens(&mut self.helper)?;
        Ok(self.screens.list.clone())
    }

    fn grab(&mut self, screen: &ScreenInfo, area: Area, _fresh: bool) -> Result<Grab, String> {
        if self.screens.list.get(screen.index as usize) != Some(screen) {
            return Err("the screens of this PC have changed".to_string());
        }
        let mut request = vec![b'g'];
        for number in [screen.index, area.x, area.y, area.width, area.height] {
            request.extend(number.to_le_bytes());
        }
        self.helper.send(&request);
        match self.helper.receive()? {
            (b'F', payload) => Ok(Grab::New(read_frame(payload)?)),
            _ => Err("unexpected answer from rdbg-wayland".to_string()),
        }
    }

    /// It is part of the picture.
    fn pointer(&mut self, _screen: &ScreenInfo) -> Option<(u32, u32)> {
        None
    }

    fn move_pointer(&mut self, screen: &ScreenInfo, x: u32, y: u32) -> Result<Response, String> {
        let place = self.screens.places.get(screen.index as usize).copied().flatten();
        let (place, desktop) = place
            .zip(self.screens.desktop)
            .ok_or("this desktop does not say where its screens are")?;
        Ok(place.point_at(&desktop, (middle_of(x, screen.size.width), middle_of(y, screen.size.height))))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn points_at_the_second_screen() {
        let place = |x: i32, y: i32, width: i32| json!({"x": x, "y": y, "width": width, "height": 1080});
        let screens = Screens::from(&json!({
            "screens": [
                {"name": "DP-1", "width": 3840, "height": 2160, "place": place(1920, 0, 1920)},
                {"name": "DP-2", "width": 1920, "height": 1080, "place": place(0, 0, 1920)},
                {"name": "DP-3", "width": 1920, "height": 1080, "place": null},
            ],
            "desktop": place(0, 0, 3840),
        }))
        .unwrap();
        let primary: Vec<bool> = screens.list.iter().map(|screen| screen.primary).collect();
        assert_eq!(primary, [true, false, false]);
        assert_eq!(screens.places[2], None);
        let place = screens.places[0].unwrap();
        let answer = place.point_at(&screens.desktop.unwrap(), (0.5, 0.5));
        assert!(matches!(answer, Response::PointerByDevice { x: 24575, y: 16384 }), "{answer:?}");
    }
}

//! The client's screen: the live view of the operator, and the tools with
//! which Claude looks and points.

use crate::{Core, Outgoing, Sink};
use base64::Engine;
use rdbg_hub::client::{Client, View, ViewEvent};
use rdbg_hub::mcp::{Image, Output};
use rdbg_proto::{Area, Picture, Request, Response, ScreenInfo, ScreenUpdate, Size};
use rdbg_screen::Decoder;
use serde_json::{Value, json};
use std::sync::Arc;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};
use tokio::task::AbortHandle;

const LEFT: u32 = 1;
const RIGHT: u32 = 2;
const MIDDLE: u32 = 4;
/// Buttons whose state on the client is not certain.
const UNKNOWN: u32 = u32::MAX;
/// How long a button is down in a click. Programs miss shorter ones.
const PRESS: Duration = Duration::from_millis(40);

const NO_ACCESS: &str = "The technician has not allowed Claude to see the screen and use the \
    pointer. They can allow it in the settings of the app; ask them if you need it.";

/// The last picture a source has seen. Its coordinates refer to that.
pub(crate) struct Seen {
    source: String,
    /// Another session is maybe another PC.
    session: String,
    picture: Picture,
}

fn number(value: &Value, key: &str) -> Result<u32, String> {
    value
        .get(key)
        .and_then(Value::as_u64)
        .and_then(|number| u32::try_from(number).ok())
        .ok_or_else(|| format!("`{key}` must be a whole number, 0 or more"))
}

fn wheel(value: &Value, key: &str) -> Result<i64, String> {
    match value.get(key) {
        None => Ok(0),
        Some(wheel) => wheel
            .as_i64()
            .filter(|steps| (-127..=127).contains(steps))
            .ok_or_else(|| format!("`{key}` must be a whole number from -127 to 127")),
    }
}

fn area(value: &Value) -> Result<Option<Area>, String> {
    match value.get("area") {
        None | Some(Value::Null) => Ok(None),
        Some(area) => Ok(Some(Area {
            x: number(area, "x")?,
            y: number(area, "y")?,
            width: number(area, "width")?,
            height: number(area, "height")?,
        })),
    }
}

fn describe(screen: &ScreenInfo) -> Value {
    json!({
        "index": screen.index,
        "name": screen.name,
        "x": screen.x,
        "y": screen.y,
        "width": screen.size.width,
        "height": screen.size.height,
        "primary": screen.primary,
    })
}

/// The screen pixel in the middle of a pixel of `picture`.
fn on_screen(picture: &Picture, x: u32, y: u32) -> Result<(u32, u32), String> {
    let Picture { area, size, .. } = picture;
    if x >= size.width || y >= size.height {
        return Err(format!(
            "{x}, {y} is outside of the last screenshot, which has {} x {} pixels",
            size.width, size.height
        ));
    }
    let along = |place: u32, start: u32, length: u32, pixels: u32| {
        start + ((u64::from(place) * 2 + 1) * u64::from(length) / (u64::from(pixels) * 2)) as u32
    };
    Ok((
        along(x, area.x, area.width, size.width),
        along(y, area.y, area.height, size.height),
    ))
}

pub(crate) fn definitions() -> [Value; 2] {
    let coordinate = |text: &str| json!({"type": "integer", "minimum": 0, "description": text});
    [
        json!({
            "name": "screenshot",
            "description": "See the client's screen. Needs the rdbg agent, and the technician \
                must have allowed it in the app. A picture of the whole screen takes about 5 \
                seconds on the slow link, so do not take one after every step, and prefer \
                commands for what they can tell you. For small text, look at a part of it with \
                `area`. On Linux with Wayland, the human at the machine first has to allow it in a \
                dialog, unless the agent runs as root. UAC prompts and the lock screen of Windows \
                cannot be seen.",
            "inputSchema": {"type": "object", "properties": {
                "screen": {"type": "integer", "minimum": 0, "description":
                    "Number of the screen, 0 is the main one. The result lists all."},
                "area": {
                    "type": "object",
                    "description": "Only this part, in pixels of your last screenshot. It then \
                        comes with more detail.",
                    "properties": {
                        "x": coordinate("Left edge."),
                        "y": coordinate("Upper edge."),
                        "width": coordinate("Width."),
                        "height": coordinate("Height."),
                    },
                    "required": ["x", "y", "width", "height"],
                },
            }, "required": []},
            "annotations": {"readOnlyHint": true, "openWorldHint": false},
        }),
        json!({
            "name": "pointer",
            "description": "Move the client's mouse pointer to a place in your last screenshot, \
                and click, drag or scroll there. Take a screenshot first and make sure that the \
                target is what you expect; afterwards check the result with another one. Use \
                inject_hid to type. Never use this to answer a UAC, sudo, polkit or other \
                elevation prompt, or to allow screen sharing: those are for the human at the \
                machine.",
            "inputSchema": {"type": "object", "properties": {
                "action": {"type": "string", "enum": [
                    "move", "click", "double_click", "right_click", "middle_click", "drag", "scroll"]},
                "x": coordinate("Pixels from the left edge of your last screenshot."),
                "y": coordinate("Pixels from its upper edge."),
                "to_x": coordinate("Where a drag ends."),
                "to_y": coordinate("Where a drag ends."),
                "wheel": {"type": "integer", "description":
                    "Steps to scroll, usually 3 lines each. Up is positive."},
            }, "required": ["action", "x", "y"]},
            "annotations": {"readOnlyHint": false, "openWorldHint": false},
        }),
    ]
}

impl Core {
    pub(crate) async fn screens(&self) -> Result<Vec<ScreenInfo>, String> {
        match self.client()?.request(Request::ScreenList).await? {
            Response::Screens(screens) => Ok(screens),
            other => Err(format!("unexpected response from client: {other:?}")),
        }
    }

    /// Requests of the app's own UI.
    pub(crate) async fn screen_request(
        &self,
        method: &str,
        params: &Value,
    ) -> Result<Value, String> {
        match method {
            "screens" => Ok(self.screens().await?.iter().map(describe).collect()),
            "screen_start" => {
                let limit = Size {
                    width: number(params, "max_width")?,
                    height: number(params, "max_height")?,
                };
                let client = self.client()?;
                self.watching.lock().unwrap().take();
                let view = client
                    .watch(number(params, "screen")?, area(params)?, limit, number(params, "fps")?)
                    .await?;
                let decoder = Decoder::new(view.picture.size)?;
                let Picture { screen, area, size } = &view.picture;
                let reply = json!({
                    "width": size.width,
                    "height": size.height,
                    "area": {"x": area.x, "y": area.y, "width": area.width, "height": area.height},
                    "screen": describe(screen),
                });
                let task = tokio::spawn(show(client, view, decoder, self.sink.clone()));
                *self.watching.lock().unwrap() = Some(Watching(task.abort_handle()));
                Ok(reply)
            }
            "screen_stop" => {
                self.watching.lock().unwrap().take();
                self.client()?.stop_watching().await?;
                Ok(Value::Null)
            }
            "screen_pointer" => {
                let place = (number(params, "x")?, number(params, "y")?);
                let buttons = number(params, "buttons")?;
                self.point(number(params, "screen")?, place, buttons, wheel(params, "wheel")?).await?;
                Ok(Value::Null)
            }
            "set_screen_access" => {
                let allowed = params.get("allowed").and_then(Value::as_bool).ok_or("missing `allowed`")?;
                self.screen_access.store(allowed, Ordering::SeqCst);
                Ok(Value::Null)
            }
            other => Err(format!("unknown method `{other}`")),
        }
    }

    /// Put the pointer on a pixel of a screen. The agent knows the exact place;
    /// the buttons are always those of the USB mouse, which every program takes.
    async fn point(
        &self,
        screen: u32,
        (x, y): (u32, u32),
        buttons: u32,
        wheel: i64,
    ) -> Result<(), String> {
        match self.client()?.request(Request::PointerMove { screen, x, y }).await? {
            Response::PointerMoved => {
                if wheel != 0 || self.buttons_held.load(Ordering::SeqCst) != buttons {
                    self.press("mouse", json!({"buttons": buttons, "wheel": wheel})).await?;
                }
                Ok(())
            }
            Response::PointerByDevice { x, y } => {
                let report = json!({"x": x, "y": y, "buttons": buttons, "wheel": wheel});
                self.press("pointer", report).await
            }
            other => Err(format!("unexpected response from client: {other:?}")),
        }
    }

    /// Send a report of the USB mouse or pointer, and remember its buttons.
    pub(crate) async fn press(&self, kind: &str, report: Value) -> Result<(), String> {
        let buttons = report.get("buttons").and_then(Value::as_u64).unwrap_or(0);
        // Before sending: a call that is stopped may still arrive.
        self.buttons_held.store(UNKNOWN, Ordering::SeqCst);
        self.device_request("inject_hid", json!({kind: report})).await?;
        self.buttons_held.store(buttons as u32, Ordering::SeqCst);
        Ok(())
    }

    fn check_access(&self, source: &str) -> Result<(), String> {
        if source != "operator" && !self.screen_access.load(Ordering::SeqCst) {
            return Err(NO_ACCESS.to_string());
        }
        Ok(())
    }

    fn last_seen(&self, source: &str, client: &Client) -> Result<Picture, String> {
        self.seen
            .lock()
            .unwrap()
            .iter()
            .find(|seen| seen.source == source && seen.session == client.fingerprint)
            .map(|seen| seen.picture.clone())
            .ok_or_else(|| "take a screenshot first; coordinates refer to it".to_string())
    }

    pub(crate) async fn screenshot(
        &self,
        source: &str,
        arguments: &Value,
    ) -> Result<Output, String> {
        self.check_access(source)?;
        let client = self.client()?;
        let part = area(arguments)?;
        let (screen, part) = match part {
            None => (arguments.get("screen").map_or(Ok(0), |_| number(arguments, "screen"))?, None),
            Some(part) => {
                let seen = self.last_seen(source, &client)?;
                if part.width == 0 || part.height == 0 {
                    return Err("the area is empty".to_string());
                }
                let last = (part.x.saturating_add(part.width - 1), part.y.saturating_add(part.height - 1));
                let (left, top) = on_screen(&seen, part.x, part.y)?;
                let (right, bottom) = on_screen(&seen, last.0, last.1)?;
                let area =
                    Area { x: left, y: top, width: right - left + 1, height: bottom - top + 1 };
                (seen.screen.index, Some(area))
            }
        };
        let limit = Size { width: 1280, height: 1280 };
        let (picture, jpeg) = client.screenshot(screen, part, limit).await?;
        let mut text = format!(
            "The picture has {} x {} pixels and shows {} screen {} ({}).",
            picture.size.width,
            picture.size.height,
            if part.is_some() { "a part of" } else { "the whole" },
            picture.screen.index,
            picture.screen.name,
        );
        let others: Vec<String> = self
            .screens()
            .await?
            .iter()
            .filter(|screen| screen.index != picture.screen.index)
            .map(|screen| format!("{} ({})", screen.index, screen.name))
            .collect();
        if !others.is_empty() {
            text.push_str(&format!(" Other screens: {}.", others.join(", ")));
        }
        let mut seen = self.seen.lock().unwrap();
        seen.retain(|seen| seen.source != source);
        seen.push(Seen {
            source: source.to_string(),
            session: client.fingerprint.clone(),
            picture,
        });
        let base64 = base64::engine::general_purpose::STANDARD.encode(jpeg);
        Ok(Output { text, images: vec![Image { media_type: "image/jpeg", base64 }] })
    }

    pub(crate) async fn pointer(&self, source: &str, arguments: &Value) -> Result<String, String> {
        self.check_access(source)?;
        let seen = self.last_seen(source, self.client()?.as_ref())?;
        let screen = seen.screen.index;
        let place = on_screen(&seen, number(arguments, "x")?, number(arguments, "y")?)?;
        let action = arguments.get("action").and_then(Value::as_str).unwrap_or("");
        let (button, clicks) = match action {
            "move" => (0, 0),
            "click" => (LEFT, 1),
            "double_click" => (LEFT, 2),
            "right_click" => (RIGHT, 1),
            "middle_click" => (MIDDLE, 1),
            "scroll" => {
                let steps = wheel(arguments, "wheel")?;
                if steps == 0 {
                    return Err("`wheel` says how far to scroll".to_string());
                }
                self.point(screen, place, 0, steps).await?;
                return Ok("Scrolled.".to_string());
            }
            "drag" => {
                let end = on_screen(&seen, number(arguments, "to_x")?, number(arguments, "to_y")?)?;
                self.point(screen, place, 0, 0).await?;
                self.point(screen, place, LEFT, 0).await?;
                // Programs recognise a drag by the movement in between.
                for step in 1..=4 {
                    let along = |from: u32, to: u32| {
                        (i64::from(from) + (i64::from(to) - i64::from(from)) * step / 4) as u32
                    };
                    let between = (along(place.0, end.0), along(place.1, end.1));
                    self.point(screen, between, LEFT, 0).await?;
                }
                tokio::time::sleep(PRESS).await;
                self.point(screen, end, 0, 0).await?;
                return Ok("Dragged.".to_string());
            }
            other => return Err(format!("unknown action `{other}`")),
        };
        self.point(screen, place, 0, 0).await?;
        for _ in 0..clicks {
            self.point(screen, place, button, 0).await?;
            tokio::time::sleep(PRESS).await;
            self.point(screen, place, 0, 0).await?;
        }
        Ok(if clicks == 0 { "Moved." } else { "Clicked." }.to_string())
    }
}

/// A running live view. Dropping it stops the pictures.
pub(crate) struct Watching(AbortHandle);

impl Drop for Watching {
    fn drop(&mut self) {
        self.0.abort();
    }
}

/// What is reported next to the pictures.
#[derive(Default)]
struct Report {
    pointer: Option<(u32, u32)>,
    hidden: bool,
    bytes: usize,
    pictures: usize,
}

async fn show(client: Arc<Client>, mut view: View, mut decoder: Decoder, sink: Sink) {
    const PERIOD: Duration = Duration::from_secs(1);
    let size = view.picture.size;
    let mut report = Report::default();
    let mut rates = json!({"bytes_per_second": 0, "frames_per_second": 0});
    let mut since = Instant::now();
    let ended = |reason: String| {
        sink(Outgoing::Event(json!({"event": "screen_ended", "reason": reason})));
    };
    loop {
        let rest = PERIOD.saturating_sub(since.elapsed());
        let mut next = match tokio::time::timeout(rest, view.events.recv()).await {
            Ok(Some(ViewEvent::Update(update))) => Some(update),
            Ok(Some(ViewEvent::Ended(reason))) => return ended(reason),
            Ok(None) => return ended("the connection to the agent ended".to_string()),
            Err(_) => None,
        };
        let mut changed = false;
        // What has piled up is worth one picture only.
        while let Some(ScreenUpdate { seq, pointer, hidden, parts, .. }) = next.take() {
            for part in &parts {
                if let Err(problem) = decoder.apply(part) {
                    let _ = client.stop_watching().await;
                    return ended(problem);
                }
                report.bytes += part.data.len();
            }
            changed |= !parts.is_empty();
            (report.pointer, report.hidden) = (pointer, hidden);
            client.confirm(view.number, seq).await;
            if let Ok(ViewEvent::Update(update)) = view.events.try_recv() {
                next = Some(update);
            }
        }
        if changed {
            report.pictures += 1;
            sink(Outgoing::Picture {
                width: size.width,
                height: size.height,
                rgba: decoder.picture().to_vec(),
            });
        }
        let elapsed = since.elapsed();
        if elapsed >= PERIOD {
            let seconds = elapsed.as_secs_f64();
            rates = json!({
                "bytes_per_second": (report.bytes as f64 / seconds) as u64,
                "frames_per_second": (report.pictures as f64 / seconds * 10.0).round() / 10.0,
            });
            (report.bytes, report.pictures, since) = (0, 0, Instant::now());
        }
        sink(Outgoing::Event(json!({
            "event": "screen",
            "pointer": report.pointer.map(|(x, y)| json!({"x": x, "y": y})),
            "hidden": report.hidden,
            "bytes_per_second": rates["bytes_per_second"],
            "frames_per_second": rates["frames_per_second"],
        })));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn coordinates_of_a_picture_lead_to_the_screen() {
        let size = Size { width: 1920, height: 1080 };
        let screen =
            ScreenInfo { index: 0, name: String::new(), x: 0, y: 0, size, primary: true };
        let area = Area { x: 400, y: 200, width: 640, height: 360 };
        let picture = Picture { screen, area, size: Size { width: 320, height: 180 } };
        assert_eq!(on_screen(&picture, 0, 0), Ok((401, 201)));
        assert_eq!(on_screen(&picture, 319, 179), Ok((1039, 559)));
        assert!(on_screen(&picture, 320, 0).is_err());
    }
}

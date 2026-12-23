//! Live view, screenshots and the pointer on an X server of its own.
#![cfg(target_os = "linux")]

mod common;

use base64::Engine;
use common::{Rig, SLOW, rig};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

struct XServer(Child);

impl Drop for XServer {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// Needs `Xvfb` and `xsetroot`. The desktop of this computer is left alone.
fn x_server() -> XServer {
    let mut process = Command::new("Xvfb")
        .args(["-displayfd", "1", "-screen", "0", "1280x800x24", "-nolisten", "tcp", "-noreset"])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .expect("Xvfb is installed");
    let mut number = String::new();
    BufReader::new(process.stdout.take().unwrap()).read_line(&mut number).unwrap();
    // Safe: the only test of this program, before it starts anything else.
    unsafe {
        std::env::set_var("DISPLAY", format!(":{}", number.trim()));
        std::env::remove_var("WAYLAND_DISPLAY");
        std::env::remove_var("XAUTHORITY");
    }
    XServer(process)
}

fn paint(colour: &str) {
    assert!(Command::new("xsetroot").args(["-solid", colour]).status().unwrap().success());
}

async fn wait_for_colour(rig: &Rig, wanted: [u8; 3]) -> Duration {
    let start = Instant::now();
    while start.elapsed() < Duration::from_secs(10) {
        if let Some((_, _, pixels)) = &*rig.picture.lock().unwrap()
            && pixels.as_chunks::<4>().0.iter().all(|pixel| {
                pixel.iter().zip(wanted).all(|(is, wanted)| is.abs_diff(wanted) < 12)
            })
        {
            return start.elapsed();
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    panic!("the picture did not become {wanted:?}");
}

async fn request(rig: &Rig, method: &str, params: Value) -> Value {
    rig.core.request(method, params).await.unwrap_or_else(|e| panic!("{method} failed: {e}"))
}

#[tokio::test(flavor = "multi_thread")]
async fn seeing_and_pointing() {
    let _server = x_server();
    paint("#c02020");
    let rig = rig(244, Some(SLOW));
    rig.start_agent().await;

    let screens = request(&rig, "screens", json!({})).await;
    assert_eq!((&screens[0]["width"], &screens[0]["height"]), (&json!(1280), &json!(800)));

    let start = json!({"screen": 0, "max_width": 640, "max_height": 640, "fps": 10});
    let view = request(&rig, "screen_start", start).await;
    assert_eq!((&view["width"], &view["height"]), (&json!(640), &json!(400)));
    wait_for_colour(&rig, [0xc0, 0x20, 0x20]).await;
    paint("#2040c0");
    let delay = wait_for_colour(&rig, [0x20, 0x40, 0xc0]).await;
    assert!(delay < Duration::from_secs(2), "{delay:?}");

    // Commands go on next to it.
    let begun = Instant::now();
    assert!(rig.ok("run_command", json!({"command": "echo hello"})).await.contains("hello"));
    assert!(begun.elapsed() < Duration::from_secs(3));

    let from = rig.position();
    let point = json!({"screen": 0, "x": 700, "y": 300, "buttons": 1, "wheel": 0});
    request(&rig, "screen_pointer", point).await;
    rig.event(from, |e| e["event"] == "screen" && e["pointer"] == json!({"x": 700, "y": 300})).await;
    let point = json!({"screen": 0, "x": 710, "y": 300, "buttons": 0, "wheel": 0});
    request(&rig, "screen_pointer", point).await;
    let log: Vec<String> = rig.log.lock().unwrap().drain(..).collect();
    let pressed: Vec<&String> = log.iter().filter(|line| line.starts_with("mouse")).collect();
    assert_eq!(pressed, [r#"mouse {"buttons":1,"wheel":0}"#, r#"mouse {"buttons":0,"wheel":0}"#]);

    // Claude may do nothing of this until the technician allows it.
    for (tool, arguments) in
        [("screenshot", json!({})), ("pointer", json!({"action": "move", "x": 1, "y": 1}))]
    {
        assert!(rig.call(tool, arguments).await.unwrap_err().contains("not allowed"));
    }
    request(&rig, "set_screen_access", json!({"allowed": true})).await;
    let click = json!({"action": "click", "x": 100, "y": 100});
    assert!(rig.call("pointer", click.clone()).await.unwrap_err().contains("screenshot first"));

    let output = rig.core.call_tool("assistant", "screenshot", &json!({})).await.unwrap();
    assert!(output.text.contains("1280 x 800"), "{}", output.text);
    let jpeg = base64::engine::general_purpose::STANDARD.decode(&output.images[0].base64).unwrap();
    assert!(jpeg.starts_with(&[0xff, 0xd8]) && jpeg.ends_with(&[0xff, 0xd9]));
    let part = json!({"area": {"x": 200, "y": 100, "width": 320, "height": 200}});
    let text = rig.ok("screenshot", part).await;
    assert!(text.contains("320 x 200") && text.contains("a part of"), "{text}");

    // Coordinates now refer to that part.
    let from = rig.position();
    rig.ok("pointer", click).await;
    rig.event(from, |e| e["event"] == "screen" && e["pointer"] == json!({"x": 300, "y": 200})).await;
    let outside = json!({"action": "click", "x": 320, "y": 0});
    assert!(rig.call("pointer", outside).await.unwrap_err().contains("outside"));
    assert_eq!(rig.log.lock().unwrap().len(), 2, "one press and one release");

    request(&rig, "screen_stop", json!({})).await;
    tokio::time::sleep(Duration::from_millis(500)).await;
    let from = rig.position();
    paint("#ffffff");
    tokio::time::sleep(Duration::from_secs(1)).await;
    let late = rig.events.lock().unwrap()[from..].iter().any(|e| e["event"] == "screen");
    assert!(!late, "pictures after the end");
}

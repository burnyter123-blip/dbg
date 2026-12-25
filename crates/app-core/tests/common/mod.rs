//! The app's part: moves bytes between the core and a simulated device.
#![allow(dead_code)]

use rdbg_app_core::simulator::{FromDevice, Options, Simulator};
use rdbg_app_core::{Core, Outgoing};
use serde_json::{Value, json};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, OnceLock, Weak};
use std::time::Duration;

/// 100 kbit/s, the slow end of what Bluetooth LE gives.
pub const SLOW: u32 = 12_500;

/// Width, height, pixels.
pub type Picture = (u32, u32, Vec<u8>);

pub struct Rig {
    pub core: Arc<Core>,
    pub device: Arc<Simulator>,
    pub events: Arc<Mutex<Vec<Value>>>,
    pub log: Arc<Mutex<Vec<String>>>,
    pub restarts: Arc<AtomicUsize>,
    /// The newest one of the live view.
    pub picture: Arc<Mutex<Option<Picture>>>,
}

pub fn rig(payload: usize, bytes_per_second: Option<u32>) -> Rig {
    rig_with(Options { payload, bytes_per_second, sd_card: true })
}

pub fn rig_with(options: Options) -> Rig {
    let payload = options.payload;
    let events: Arc<Mutex<Vec<Value>>> = Arc::default();
    let log: Arc<Mutex<Vec<String>>> = Arc::default();
    let restarts: Arc<AtomicUsize> = Arc::default();
    let core_slot: Arc<OnceLock<Weak<Core>>> = Arc::default();
    let device_log = log.clone();
    let slot = core_slot.clone();
    let device = Simulator::new(
        Arc::new(move |from_device| {
            let Some(core) = slot.get().and_then(Weak::upgrade) else { return };
            match from_device {
                FromDevice::Notify { channel, bytes } => core.received(channel, &bytes),
                FromDevice::Written(id) => core.written(id, true),
                FromDevice::Closed => panic!("the device ended the connection"),
                FromDevice::Log(line) => device_log.lock().unwrap().push(line),
                FromDevice::Typed(text) => {
                    device_log.lock().unwrap().push(format!("text {}", Value::from(text)));
                }
            }
        }),
        options,
    );
    let (sink_device, sink_events, sink_restarts) = (device.clone(), events.clone(), restarts.clone());
    let picture: Arc<Mutex<Option<Picture>>> = Arc::default();
    let sink_picture = picture.clone();
    let slot = core_slot.clone();
    let core = Core::new(Arc::new(move |outgoing| match outgoing {
        Outgoing::Write { channel, id, bytes } => {
            assert!(bytes.len() <= payload);
            sink_device.write(channel, id, bytes);
        }
        Outgoing::StartData => {
            sink_restarts.fetch_add(1, Ordering::SeqCst);
            sink_device.subscribe_data(true);
            slot.get().and_then(Weak::upgrade).unwrap().data_started();
        }
        Outgoing::Picture { width, height, rgba } => {
            assert_eq!(rgba.len(), width as usize * height as usize * 4);
            *sink_picture.lock().unwrap() = Some((width, height, rgba));
        }
        Outgoing::Event(event) => sink_events.lock().unwrap().push(event),
    }));
    core_slot.set(Arc::downgrade(&core)).unwrap();
    core.link_up(payload);
    Rig { core, device, events, log, restarts, picture }
}

impl Rig {
    pub async fn call(&self, name: &str, arguments: Value) -> Result<String, String> {
        self.core.call_tool("assistant", name, &arguments).await.map(|output| output.text)
    }

    pub async fn ok(&self, name: &str, arguments: Value) -> String {
        self.call(name, arguments).await.unwrap_or_else(|e| panic!("{name} failed: {e}"))
    }

    /// Wait for an event after position `from`.
    pub async fn event(&self, from: usize, matches: impl Fn(&Value) -> bool) -> Value {
        for _ in 0..600 {
            if let Some(event) = self.events.lock().unwrap().iter().skip(from).find(|e| matches(e)) {
                return event.clone();
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        panic!("event did not come; got {:#?}", self.events.lock().unwrap());
    }

    pub fn position(&self) -> usize {
        self.events.lock().unwrap().len()
    }

    pub async fn agent(&self, from: usize) -> Value {
        self.event(from, |e| e["event"] == "agent" && e["agent"].is_object()).await
    }

    pub async fn start_agent(&self) {
        let from = self.position();
        self.ok("fire_payload", json!({"system": "ubuntu", "admin": false})).await;
        self.agent(from).await;
    }
}

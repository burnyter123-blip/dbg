//! The control channel: requests to the device's firmware and its events.
//! Messages are `u16 BE length | JSON`, split over writes and notifications.

use crate::writer::Writer;
use crate::{Channel, Outgoing, Sink};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::{mpsc, oneshot};

pub const MAX_JSON: usize = 4096;
const MAX_ID: u64 = i32::MAX as u64;
/// Typing takes the device a while, everything else is immediate.
const TYPING_TIMEOUT: Duration = Duration::from_secs(60);
const TIMEOUT: Duration = Duration::from_secs(10);

type Pending = Arc<Mutex<HashMap<u64, oneshot::Sender<Result<Value, String>>>>>;

pub struct Control {
    pub writer: Arc<Writer>,
    sink: Sink,
    queue: mpsc::UnboundedSender<Vec<u8>>,
    pending: Pending,
    next_id: AtomicU64,
    received: Mutex<Vec<u8>>,
}

pub fn encode(message: &Value) -> Result<Vec<u8>, String> {
    let json = message.to_string();
    if json.len() > MAX_JSON {
        return Err(format!("control message too long ({} bytes, at most {MAX_JSON})", json.len()));
    }
    let mut frame = (json.len() as u16).to_be_bytes().to_vec();
    frame.extend_from_slice(json.as_bytes());
    Ok(frame)
}

/// Take the next complete message out of `buffer`.
pub fn decode(buffer: &mut Vec<u8>) -> Result<Option<Value>, String> {
    let [high, low, ..] = buffer[..] else { return Ok(None) };
    let length = u16::from_be_bytes([high, low]) as usize;
    if length > MAX_JSON {
        return Err(format!("control message of {length} bytes announced"));
    }
    if buffer.len() < 2 + length {
        return Ok(None);
    }
    let frame: Vec<u8> = buffer.drain(..2 + length).collect();
    serde_json::from_slice(&frame[2..])
        .map(Some)
        .map_err(|e| format!("control message is not JSON: {e}"))
}

impl Control {
    pub fn new(sink: Sink) -> Control {
        let writer = Writer::new(Channel::Control, sink.clone());
        let (queue, mut frames) = mpsc::unbounded_channel::<Vec<u8>>();
        let pending = Pending::default();
        // A task of its own: a request that is given up in the middle of its
        // frame would break the framing.
        let (task_writer, task_pending) = (writer.clone(), pending.clone());
        tokio::spawn(async move {
            while let Some(frame) = frames.recv().await {
                if task_writer.write(&frame).await.is_err() {
                    task_pending.lock().unwrap().clear();
                }
            }
        });
        Control {
            writer,
            sink,
            queue,
            pending,
            next_id: AtomicU64::new(0),
            received: Mutex::default(),
        }
    }

    pub fn up(&self, payload: usize) {
        self.writer.up(payload);
        // The answer to a write is the only limit.
        self.writer.allow(u64::MAX);
    }

    pub fn down(&self) {
        self.writer.down();
        self.pending.lock().unwrap().clear();
        self.received.lock().unwrap().clear();
    }

    /// Feed a notification. Returns the events it completed.
    pub fn received(&self, bytes: &[u8]) -> Vec<Value> {
        let mut buffer = self.received.lock().unwrap();
        buffer.extend_from_slice(bytes);
        let mut events = Vec::new();
        loop {
            match decode(&mut buffer) {
                Ok(Some(message)) => {
                    let Some(id) = message.get("id").and_then(Value::as_u64) else {
                        events.push(message);
                        continue;
                    };
                    if let Some(done) = self.pending.lock().unwrap().remove(&id) {
                        let _ = done.send(match message.get("error") {
                            Some(error) => Err(match error.as_str() {
                                Some(text) => text.to_string(),
                                None => error.to_string(),
                            }),
                            None => Ok(message.get("result").cloned().unwrap_or(Value::Null)),
                        });
                    }
                }
                Ok(None) => return events,
                Err(problem) => {
                    // The position in the stream is lost; only a new
                    // connection helps.
                    buffer.clear();
                    (self.sink)(Outgoing::Event(json!({"event": "link_broken", "message": problem})));
                    return events;
                }
            }
        }
    }

    pub async fn request(&self, method: &str, params: Value) -> Result<Value, String> {
        if !self.writer.is_up() {
            return Err("the device is not connected".to_string());
        }
        let id = self.next_id.fetch_add(1, Ordering::Relaxed) & MAX_ID;
        let frame = encode(&json!({"id": id, "method": method, "params": params}))?;
        let (done, reply) = oneshot::channel();
        self.pending.lock().unwrap().insert(id, done);
        let _ = self.queue.send(frame);
        let timeout = match method {
            "fire_payload" | "inject_hid" => TYPING_TIMEOUT,
            _ => TIMEOUT,
        };
        match tokio::time::timeout(timeout, reply).await {
            Ok(Ok(result)) => result,
            Ok(Err(_)) => Err("the connection to the device was lost".to_string()),
            Err(_) => {
                self.pending.lock().unwrap().remove(&id);
                Err(format!("the device did not answer `{method}`"))
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn messages_survive_any_split() {
        let first = json!({"id": 1, "result": {"payloads": [{"id": "ü"}]}});
        let second = json!({"event": "agent_connected"});
        let bytes = [encode(&first).unwrap(), encode(&second).unwrap()].concat();
        for size in 1..bytes.len() {
            let mut buffer = Vec::new();
            let mut messages = Vec::new();
            for piece in bytes.chunks(size) {
                buffer.extend_from_slice(piece);
                while let Some(message) = decode(&mut buffer).unwrap() {
                    messages.push(message);
                }
            }
            assert_eq!(messages, [first.clone(), second.clone()]);
        }
    }

    #[test]
    fn oversized_messages_are_refused() {
        assert!(encode(&json!({"text": "x".repeat(MAX_JSON)})).is_err());
        assert!(decode(&mut vec![0xff, 0xff, b'{']).is_err());
    }
}

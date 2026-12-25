//! Every tool call, whoever made it, as events for the app's activity log.
//! Each running call can be stopped from there.

use crate::{Outgoing, Sink};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;
use tokio::sync::oneshot;

/// Longest string kept in a log entry.
const LOG_TEXT: usize = 2000;

/// The app itself, which only watches what happens on the PC. "Stop" ends what
/// somebody does, not this.
pub const WATCHER: &str = "app";

pub struct Activity {
    sink: Sink,
    next_id: AtomicU64,
    /// By id: who called, and the sender whose drop stops the call.
    running: Mutex<HashMap<u64, (String, oneshot::Sender<()>)>>,
}

/// Reports a call that is dropped before it ends (cancelled by its caller).
struct Entry<'a> {
    activity: &'a Activity,
    id: u64,
    started: Instant,
    ended: bool,
}

impl Entry<'_> {
    fn end(&mut self, state: &str, result: &str) {
        self.ended = true;
        self.activity.running.lock().unwrap().remove(&self.id);
        (self.activity.sink)(Outgoing::Event(json!({
            "event": "activity",
            "id": self.id,
            "state": state,
            "result": shorten(result),
            "milliseconds": self.started.elapsed().as_millis() as u64,
        })));
    }
}

impl Drop for Entry<'_> {
    fn drop(&mut self) {
        if !self.ended {
            self.end("stopped", "");
        }
    }
}

fn shorten(text: &str) -> String {
    match text.char_indices().nth(LOG_TEXT) {
        Some((end, _)) => format!("{} … ({} bytes)", &text[..end], text.len()),
        None => text.to_string(),
    }
}

fn shorten_values(arguments: &Value) -> Value {
    match arguments {
        Value::Object(map) => map
            .iter()
            .map(|(key, value)| (key.clone(), shorten_values(value)))
            .collect::<serde_json::Map<_, _>>()
            .into(),
        Value::String(text) => shorten(text).into(),
        other => other.clone(),
    }
}

impl Activity {
    pub fn new(sink: Sink) -> Activity {
        Activity {
            sink,
            next_id: AtomicU64::new(1),
            running: Mutex::default(),
        }
    }

    pub fn stop_all(&self) {
        self.running.lock().unwrap().retain(|_, (from, _)| from == WATCHER);
    }

    #[cfg(feature = "http")]
    pub fn stop_from(&self, source: &str) {
        self.running.lock().unwrap().retain(|_, (from, _)| from != source);
    }

    pub async fn run(
        &self,
        source: &str,
        tool: &str,
        arguments: &Value,
        work: impl Future<Output = Result<String, String>>,
    ) -> Result<String, String> {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        let (stop, stopped) = oneshot::channel();
        self.running.lock().unwrap().insert(id, (source.to_string(), stop));
        (self.sink)(Outgoing::Event(json!({
            "event": "activity",
            "id": id,
            "state": "running",
            "source": source,
            "tool": tool,
            "arguments": shorten_values(arguments),
        })));
        let mut entry = Entry {
            activity: self,
            id,
            started: Instant::now(),
            ended: false,
        };
        let result = tokio::select! {
            result = work => result,
            _ = stopped => {
                entry.end("stopped", "");
                return Err("Stopped by the operator.".to_string());
            }
        };
        match &result {
            Ok(text) => entry.end("done", text),
            Err(text) => entry.end("failed", text),
        }
        result
    }
}

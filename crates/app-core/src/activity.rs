use crate::{Outgoing, Sink};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::fmt::Display;
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;
use tokio::sync::oneshot;

const LOG_TEXT: usize = 2000;

pub const WATCHER: &str = "app";

pub struct Activity {
    sink: Sink,
    next_id: AtomicU64,
    running: Mutex<HashMap<u64, (String, oneshot::Sender<()>)>>,
}

struct Entry<'a> {
    activity: &'a Activity,
    id: u64,
    started: Instant,
    state: &'static str,
    result: String,
}

impl Drop for Entry<'_> {
    fn drop(&mut self) {
        self.activity.running.lock().unwrap().remove(&self.id);
        (self.activity.sink)(Outgoing::Event(json!({
            "event": "activity",
            "id": self.id,
            "state": self.state,
            "result": shorten(&self.result),
            "milliseconds": self.started.elapsed().as_millis() as u64,
        })));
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
        Activity { sink, next_id: AtomicU64::new(1), running: Mutex::default() }
    }

    pub fn stop_all(&self) {
        self.running.lock().unwrap().retain(|_, (from, _)| from == WATCHER);
    }

    #[cfg(feature = "http")]
    pub fn stop_from(&self, source: &str) {
        self.running.lock().unwrap().retain(|_, (from, _)| from != source);
    }

    pub async fn run<T: Display>(
        &self,
        source: &str,
        tool: &str,
        arguments: &Value,
        work: impl Future<Output = Result<T, String>>,
    ) -> Result<T, String> {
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
        let started = Instant::now();
        let mut entry = Entry { activity: self, id, started, state: "stopped", result: String::new() };
        let result = tokio::select! {
            result = work => result,
            _ = stopped => return Err("Stopped by the operator.".to_string()),
        };
        (entry.state, entry.result) = match &result {
            Ok(done) => ("done", done.to_string()),
            Err(problem) => ("failed", problem.clone()),
        };
        result
    }
}

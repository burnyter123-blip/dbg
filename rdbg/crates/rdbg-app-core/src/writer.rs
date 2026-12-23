//! Characteristic writes with response. Bluetooth allows one unanswered write
//! at a time, over all characteristics.

use crate::{Channel, Outgoing, Sink};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use tokio::sync::{OwnedMutexGuard, oneshot};

/// Held by the write that has not been answered yet. Whoever waits gets it in
/// order, so a control write waits for one piece of data at most.
pub type Turn = Arc<tokio::sync::Mutex<()>>;

/// Shared by both channels, so an id names its channel too.
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

struct Unanswered {
    done: oneshot::Sender<bool>,
    _turn: OwnedMutexGuard<()>,
}

pub struct Writer {
    channel: Channel,
    sink: Sink,
    /// Zero while the device is not connected.
    payload: AtomicUsize,
    waiting: Mutex<HashMap<u64, Unanswered>>,
    turn: Turn,
}

impl Writer {
    pub fn new(channel: Channel, sink: Sink, turn: Turn) -> Arc<Writer> {
        Arc::new(Writer {
            channel,
            sink,
            payload: AtomicUsize::new(0),
            waiting: Mutex::default(),
            turn,
        })
    }

    pub fn up(&self, payload: usize) {
        self.payload.store(payload.max(1), Ordering::Relaxed);
    }

    pub fn down(&self) {
        self.payload.store(0, Ordering::Relaxed);
        self.waiting.lock().unwrap().clear();
    }

    pub fn is_up(&self) -> bool {
        self.payload() > 0
    }

    pub fn payload(&self) -> usize {
        self.payload.load(Ordering::Relaxed)
    }

    pub fn written(&self, id: u64, success: bool) {
        if let Some(write) = self.waiting.lock().unwrap().remove(&id) {
            let _ = write.done.send(success);
        }
    }

    /// Write all bytes in pieces. Returns once the device has taken them.
    pub async fn write(&self, bytes: &[u8]) -> Result<(), String> {
        let mut rest = bytes;
        while !rest.is_empty() {
            // Kept until the answer comes, even if this future is dropped.
            let turn = self.turn.clone().lock_owned().await;
            let size = self.payload().min(rest.len());
            if size == 0 {
                return Err("the device is not connected".to_string());
            }
            let (piece, remaining) = rest.split_at(size);
            rest = remaining;
            let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
            let (done, written) = oneshot::channel();
            self.waiting.lock().unwrap().insert(id, Unanswered { done, _turn: turn });
            (self.sink)(Outgoing::Write { channel: self.channel, id, bytes: piece.to_vec() });
            if written.await != Ok(true) {
                return Err("writing to the device failed".to_string());
            }
        }
        Ok(())
    }
}

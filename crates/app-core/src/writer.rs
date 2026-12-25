//! Characteristic writes. The next one goes out once the app reports that the
//! last one is done: for *control* the device has answered it, for *data in*
//! the system has taken it. How much data the device can take it says itself.

use crate::{Channel, Outgoing, Sink};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use tokio::sync::{OwnedMutexGuard, oneshot, watch};

/// Shared by both channels, so an id names its channel too.
static NEXT_ID: AtomicU64 = AtomicU64::new(1);

struct Unfinished {
    done: oneshot::Sender<bool>,
    _turn: OwnedMutexGuard<()>,
}

pub struct Writer {
    channel: Channel,
    sink: Sink,
    /// Zero while the device is not connected.
    payload: AtomicUsize,
    waiting: Mutex<HashMap<u64, Unfinished>>,
    /// Held by the write that is not done yet. Whoever waits gets it in order.
    turn: Arc<tokio::sync::Mutex<()>>,
    /// Bytes written since the device connected, and how many it allows.
    sent: AtomicU64,
    limit: watch::Sender<u64>,
}

impl Writer {
    pub fn new(channel: Channel, sink: Sink) -> Arc<Writer> {
        Arc::new(Writer {
            channel,
            sink,
            payload: AtomicUsize::new(0),
            waiting: Mutex::default(),
            turn: Arc::default(),
            sent: AtomicU64::new(0),
            limit: watch::Sender::new(0),
        })
    }

    pub fn up(&self, payload: usize) {
        self.payload.store(payload.max(1), Ordering::Relaxed);
    }

    pub fn down(&self) {
        self.payload.store(0, Ordering::Relaxed);
        self.waiting.lock().unwrap().clear();
        self.sent.store(0, Ordering::Relaxed);
        // Also wakes who waits for room.
        self.limit.send_replace(0);
    }

    /// The device can take this many bytes in total since it connected. It may
    /// say so before [`Writer::up`].
    pub fn allow(&self, bytes: u64) {
        self.limit.send_replace(bytes);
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

    /// How many bytes may be written now; waits until there are some. Zero if
    /// the device is not connected.
    async fn room(&self) -> usize {
        let mut limit = self.limit.subscribe();
        loop {
            let allowed = *limit.borrow_and_update();
            let room = allowed.saturating_sub(self.sent.load(Ordering::Relaxed));
            if room > 0 || !self.is_up() {
                return self.payload().min(room as usize);
            }
            // The sender lives as long as `self`.
            let _ = limit.changed().await;
        }
    }

    /// Write all bytes in pieces.
    pub async fn write(&self, bytes: &[u8]) -> Result<(), String> {
        let mut rest = bytes;
        while !rest.is_empty() {
            // Kept until the write is done, even if this future is dropped.
            let turn = self.turn.clone().lock_owned().await;
            let size = self.room().await.min(rest.len());
            if size == 0 {
                return Err("the device is not connected".to_string());
            }
            let (piece, remaining) = rest.split_at(size);
            rest = remaining;
            self.sent.fetch_add(size as u64, Ordering::Relaxed);
            let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
            let (done, written) = oneshot::channel();
            self.waiting.lock().unwrap().insert(id, Unfinished { done, _turn: turn });
            (self.sink)(Outgoing::Write { channel: self.channel, id, bytes: piece.to_vec() });
            if written.await != Ok(true) {
                return Err("writing to the device failed".to_string());
            }
        }
        Ok(())
    }
}

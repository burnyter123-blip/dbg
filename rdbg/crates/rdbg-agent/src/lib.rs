//! rdbg agent: runs on the client machine, reaches the hub in the app through
//! the USB device and executes its requests.

pub mod conn;
pub mod exec;
pub mod fs;
pub mod platform;
pub mod screen;
pub mod serial;
pub mod session;
pub mod sysinfo;

use std::sync::Arc;

/// What the agent reports to its window / console.
#[derive(Debug, Clone)]
pub enum UiEvent {
    Searching,
    Connecting(String),
    Connected {
        hub: String,
        addr: String,
        fingerprint: String,
    },
    Disconnected(String),
    /// Whether the screen is being watched live.
    Watched(bool),
    /// One line for the activity log.
    Log(Kind, String),
}

/// What a line of the activity log is about.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Note,
    Problem,
    Command,
    /// How a command ended.
    Done,
    Failed,
    Read,
    Write,
    Delete,
}

pub type UiSink = Arc<dyn Fn(UiEvent) + Send + Sync>;

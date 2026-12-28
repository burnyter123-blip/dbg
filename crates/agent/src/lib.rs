pub mod conn;
mod exec;
mod fs;
#[cfg_attr(unix, path = "platform/unix.rs")]
#[cfg_attr(windows, path = "platform/windows.rs")]
pub mod platform;
mod screen;
pub mod serial;
mod session;
mod sysinfo;

use std::sync::Arc;

#[derive(Debug, Clone)]
pub enum UiEvent {
    Searching,
    Connecting(String),
    Connected {
        hub: String,
        port: String,
    },
    Disconnected(String),
    Watched(bool),
    Log(Kind, String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Note,
    Problem,
    Command,
    Done,
    Failed,
    Read,
    Write,
    Delete,
}

pub type UiSink = Arc<dyn Fn(UiEvent) + Send + Sync>;

//! Wire protocol shared by the rdbg agent (client machine) and hub (laptop).
//!
//! Discovery: the agent sends [`DISCOVER_MAGIC`] over UDP (IPv4 broadcast and
//! IPv6 link-local multicast); the hub answers with [`ANNOUNCE_MAGIC`], its TCP
//! port (u16 BE) and its hostname.
//!
//! Transport: the agent connects over TCP and runs a Noise NN handshake as
//! initiator. Afterwards both sides exchange postcard-encoded [`HubMsg`] /
//! [`AgentMsg`] values in encrypted frames (see [`secure`]).

pub mod secure;
pub mod stall;

use serde::{Deserialize, Serialize};

/// Default TCP and UDP port of the hub.
pub const PORT: u16 = 47600;
pub const PROTOCOL_VERSION: u32 = 2;
pub const DISCOVER_MAGIC: &[u8] = b"RDBG1?";
pub const ANNOUNCE_MAGIC: &[u8] = b"RDBG1!";

/// Chunk size used for file transfers over the network.
pub const FILE_CHUNK: usize = 256 * 1024;
/// Chunk size used for file transfers through the USB device. Its Bluetooth
/// link carries about 12 KB/s and every other message waits for the chunk.
pub const DEVICE_FILE_CHUNK: usize = 16 * 1024;
/// Largest piece of command or shell output in one message, for the same reason.
pub const OUTPUT_CHUNK: usize = 4 * 1024;

/// Seconds between keepalive pings from the hub.
pub const PING_INTERVAL_SECS: u64 = 5;
/// A side that hears nothing for this long considers the link dead.
pub const DEAD_AFTER_SECS: u64 = 20;

pub fn encode_announce(tcp_port: u16, hostname: &str) -> Vec<u8> {
    let mut v = ANNOUNCE_MAGIC.to_vec();
    v.extend_from_slice(&tcp_port.to_be_bytes());
    v.extend_from_slice(hostname.as_bytes());
    v
}

pub fn decode_announce(buf: &[u8]) -> Option<(u16, String)> {
    let rest = buf.strip_prefix(ANNOUNCE_MAGIC)?;
    if rest.len() < 2 {
        return None;
    }
    let port = u16::from_be_bytes([rest[0], rest[1]]);
    Some((port, String::from_utf8_lossy(&rest[2..]).into_owned()))
}

#[derive(Serialize, Deserialize, Debug, Clone, Default)]
pub struct AgentInfo {
    pub hostname: String,
    /// "windows" or "linux"
    pub os: String,
    pub os_version: String,
    pub arch: String,
    pub user: String,
    pub elevated: bool,
    /// Shells that exist on the machine; the first one is the default.
    pub shells: Vec<String>,
    pub agent_version: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stream {
    Stdout,
    Stderr,
}

/// Hub → agent.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub enum HubMsg {
    Hello { hostname: String, version: u32 },
    Req { id: u64, body: Request },
    Ping(u64),
    /// The hub has shown update `seq` of live view `view`.
    ScreenAck { view: u32, seq: u32 },
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub enum Request {
    /// Run a command to completion. Output arrives as `AgentMsg::ExecOutput`
    /// with the same id, followed by `Response::ExecExit`.
    Exec {
        /// Empty string selects the default shell.
        shell: String,
        command: String,
        cwd: Option<String>,
        timeout_ms: u64,
    },
    /// Kill the running `Exec` with request id `target`.
    Kill { target: u64 },
    SessionOpen {
        shell: String,
        cwd: Option<String>,
        cols: u16,
        rows: u16,
    },
    SessionWrite {
        session: u32,
        #[serde(with = "serde_bytes")]
        data: Vec<u8>,
    },
    SessionResize { session: u32, cols: u16, rows: u16 },
    SessionClose { session: u32 },
    FsRead { path: String, offset: u64, len: u32 },
    /// `truncate` creates or empties the file before writing at `offset`.
    /// `append` ignores `offset` and writes at the end.
    FsWrite {
        path: String,
        offset: u64,
        #[serde(with = "serde_bytes")]
        data: Vec<u8>,
        truncate: bool,
        append: bool,
    },
    FsList { path: String },
    FsStat { path: String },
    FsRemove { path: String, recursive: bool },
    FsMkdir { path: String },
    FsRename { from: String, to: String },
    /// SHA-256 of a file.
    FsHash { path: String },
    ScreenList,
    /// Take a picture and keep it for `ScreenshotRead`.
    Screenshot { screen: u32, area: Option<Area>, limit: Size },
    ScreenshotRead { offset: u32, len: u32 },
    /// Start sending `AgentMsg::Screen`, instead of any earlier live view.
    ScreenStart {
        /// Number of this live view, chosen by the hub.
        view: u32,
        screen: u32,
        area: Option<Area>,
        limit: Size,
        frames_per_second: u32,
    },
    ScreenStop,
    /// Put the pointer on a pixel of a screen.
    PointerMove { screen: u32, x: u32, y: u32 },
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Size {
    pub width: u32,
    pub height: u32,
}

/// Part of a screen, in its pixels.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Area {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct ScreenInfo {
    pub index: u32,
    pub name: String,
    /// Position on the desktop.
    pub x: i32,
    pub y: i32,
    pub size: Size,
    pub primary: bool,
}

/// What a picture shows, and its own size.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct Picture {
    pub screen: ScreenInfo,
    pub area: Area,
    pub size: Size,
}

/// Changes of a live view.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct ScreenUpdate {
    pub view: u32,
    pub seq: u32,
    /// Position on the screen. `None` if it is elsewhere, unknown, or already
    /// part of the picture.
    pub pointer: Option<(u32, u32)>,
    /// The screen shows something no program may see, such as a UAC prompt.
    pub hidden: bool,
    pub parts: Vec<ScreenPart>,
}

/// Tiles of the same sharpness, see the crate `rdbg-screen`.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct ScreenPart {
    pub level: u8,
    /// Runs of tiles in reading order: how many to skip, how many follow.
    pub tiles: Vec<(u16, u16)>,
    #[serde(with = "serde_bytes")]
    pub data: Vec<u8>,
}

/// Agent → hub.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub enum AgentMsg {
    Hello(AgentInfo),
    Resp { id: u64, body: Result<Response, String> },
    ExecOutput {
        id: u64,
        stream: Stream,
        #[serde(with = "serde_bytes")]
        data: Vec<u8>,
    },
    SessionOutput {
        session: u32,
        #[serde(with = "serde_bytes")]
        data: Vec<u8>,
    },
    SessionExit { session: u32, code: Option<i32> },
    Pong(u64),
    Screen(ScreenUpdate),
    /// Live view `view` ended by itself.
    ScreenEnded { view: u32, reason: String },
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub enum Response {
    Ok,
    ExecExit { code: Option<i32>, timed_out: bool },
    SessionOpened { session: u32 },
    Data {
        #[serde(with = "serde_bytes")]
        data: Vec<u8>,
        eof: bool,
    },
    List(Vec<DirEntry>),
    Stat(FileStat),
    Hash(#[serde(with = "serde_bytes")] Vec<u8>),
    Screens(Vec<ScreenInfo>),
    /// A JPEG of `length` bytes is ready.
    Screenshot { picture: Picture, length: u32 },
    ScreenStarted(Picture),
    PointerMoved,
    /// Programs may not move the pointer on this desktop. The USB device can:
    /// this is the position on the whole desktop, from 0 to 32767.
    PointerByDevice { x: u16, y: u16 },
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct FileStat {
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    /// Seconds since the Unix epoch.
    pub modified: Option<u64>,
    pub readonly: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct DirEntry {
    pub name: String,
    pub stat: Option<FileStat>,
}

/// Best-effort name of this machine.
pub fn hostname() -> String {
    if let Ok(h) = std::env::var("COMPUTERNAME")
        && !h.is_empty() {
            return h;
        }
    if let Ok(h) = std::fs::read_to_string("/proc/sys/kernel/hostname") {
        let h = h.trim();
        if !h.is_empty() {
            return h.to_string();
        }
    }
    std::env::var("HOSTNAME").unwrap_or_else(|_| "unknown".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn announce_roundtrip() {
        let b = encode_announce(1234, "laptop");
        assert_eq!(decode_announce(&b), Some((1234, "laptop".to_string())));
        assert_eq!(decode_announce(b"nope"), None);
    }

    #[test]
    fn message_roundtrip() {
        let m = HubMsg::Req {
            id: 7,
            body: Request::FsWrite {
                path: "C:\\x".into(),
                offset: 9,
                data: vec![0, 1, 2, 255],
                truncate: true,
                append: false,
            },
        };
        let bytes = postcard::to_allocvec(&m).unwrap();
        match postcard::from_bytes::<HubMsg>(&bytes).unwrap() {
            HubMsg::Req {
                id: 7,
                body: Request::FsWrite { data, offset: 9, .. },
            } => assert_eq!(data, vec![0, 1, 2, 255]),
            other => panic!("unexpected {other:?}"),
        }
    }
}

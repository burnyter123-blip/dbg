pub mod secure;
pub mod stall;
pub mod typed;

use serde::{Deserialize, Serialize};

pub const PROTOCOL_VERSION: u32 = 3;

pub const FILE_CHUNK: usize = 16 * 1024;
pub const OUTPUT_CHUNK: usize = 4 * 1024;

pub const PING_INTERVAL_SECS: u64 = 5;
pub const DEAD_AFTER_SECS: u64 = 20;

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct AgentInfo {
    pub hostname: String,
    pub os: String,
    pub os_version: String,
    pub arch: String,
    pub user: String,
    pub elevated: bool,
    pub shells: Vec<String>,
    pub agent_version: String,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stream {
    Stdout,
    Stderr,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub enum HubMsg {
    Hello { hostname: String, version: u32 },
    Req { id: u64, body: Request },
    Ping(u64),
    ScreenAck { view: u32, seq: u32 },
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub enum Request {
    Exec {
        shell: String,
        command: String,
        cwd: Option<String>,
        timeout_ms: u64,
    },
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
    SessionClose { session: u32 },
    FsRead { path: String, offset: u64, len: u32 },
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
    FsHash { path: String },
    ScreenList,
    Screenshot { screen: u32, area: Option<Area>, limit: Size },
    ScreenshotRead { offset: u32, len: u32 },
    ScreenStart {
        view: u32,
        screen: u32,
        area: Option<Area>,
        limit: Size,
        frames_per_second: u32,
    },
    ScreenStop,
    PointerMove { screen: u32, x: u32, y: u32 },
    TerminalOpen {
        shell: String,
        cwd: Option<String>,
        cols: u16,
        rows: u16,
    },
    SessionResize { session: u32, cols: u16, rows: u16 },
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Size {
    pub width: u32,
    pub height: u32,
}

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
    pub x: i32,
    pub y: i32,
    pub size: Size,
    pub primary: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct Picture {
    pub screen: ScreenInfo,
    pub area: Area,
    pub size: Size,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct ScreenUpdate {
    pub view: u32,
    pub seq: u32,
    pub pointer: Option<(u32, u32)>,
    pub hidden: bool,
    pub parts: Vec<ScreenPart>,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct ScreenPart {
    pub level: u8,
    pub tiles: Vec<(u16, u16)>,
    #[serde(with = "serde_bytes")]
    pub data: Vec<u8>,
}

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
    Screenshot { picture: Picture, length: u32 },
    ScreenStarted(Picture),
    PointerMoved,
    PointerByDevice { x: u16, y: u16 },
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct FileStat {
    pub is_dir: bool,
    pub is_symlink: bool,
    pub size: u64,
    pub modified: Option<u64>,
    pub readonly: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct DirEntry {
    pub name: String,
    pub stat: Option<FileStat>,
}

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

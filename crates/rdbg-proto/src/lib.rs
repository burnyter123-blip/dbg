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

use serde::{Deserialize, Serialize};

/// Default TCP and UDP port of the hub.
pub const PORT: u16 = 47600;
pub const PROTOCOL_VERSION: u32 = 1;
pub const DISCOVER_MAGIC: &[u8] = b"RDBG1?";
pub const ANNOUNCE_MAGIC: &[u8] = b"RDBG1!";

/// Chunk size used for file transfers.
pub const FILE_CHUNK: usize = 256 * 1024;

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

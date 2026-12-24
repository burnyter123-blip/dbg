//! The MCP tools: definitions and implementations.

use crate::Hub;
use crate::client::{Client, SessionOutput};
use crate::text::{clean_terminal, decode_text, fmt_size, fmt_time, hex, readable_errors};
use rdbg_proto::{Request, Response};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::sync::Arc;
use std::time::Duration;

const CLIENT_PROP: &str = "Name of the client machine. Only needed when several are connected.";

fn tool(name: &str, description: &str, read_only: bool, props: Value, required: &[&str]) -> Value {
    let mut props = props;
    props["client"] = json!({"type": "string", "description": CLIENT_PROP});
    json!({
        "name": name,
        "description": description,
        "inputSchema": {"type": "object", "properties": props, "required": required},
        "annotations": {"readOnlyHint": read_only, "openWorldHint": false},
    })
}

pub fn definitions() -> Value {
    let path = |what: &str| json!({"type": "string", "description": what});
    json!([
        tool(
            "list_clients",
            "List the client machines connected through rdbg, with OS, user, whether the agent \
             runs as administrator/root, and the available shells. Call this first.",
            true,
            json!({"wait_s": {"type": "integer", "description":
                "If no client is connected, wait up to this many seconds for one (max 120)."}}),
            &[],
        ),
        tool(
            "run_command",
            "Run a command on the client machine and return stdout, stderr and the exit code. \
             Each call is a fresh process: the working directory and variables do not carry \
             over (use `cwd`, or a session for that). There is no stdin, so commands must not \
             prompt. Long output is cut in the middle.",
            false,
            json!({
                "command": {"type": "string", "description": "Command line or script text."},
                "shell": {"type": "string", "enum": ["powershell", "cmd", "pwsh", "bash", "sh"],
                    "description": "Default: powershell on Windows, bash on Linux."},
                "cwd": {"type": "string", "description": "Working directory."},
                "timeout_s": {"type": "integer", "description":
                    "Kill the command after this many seconds. Default 120, max 3600."},
            }),
            &["command"],
        ),
        tool(
            "session_open",
            "Open a persistent interactive shell (a real terminal) on the client. It keeps its \
             working directory and variables between calls and can drive interactive programs. \
             Returns the session id and the first output.",
            false,
            json!({
                "shell": {"type": "string", "enum": ["powershell", "cmd", "pwsh", "bash", "sh"]},
                "cwd": {"type": "string", "description": "Starting directory."},
            }),
            &[],
        ),
        tool(
            "session_send",
            "Type into a shell session and return what it printed. Returns when the output has \
             paused for a moment or after `wait_s`; if the command is still running, call \
             session_read for the rest. Control keys can be sent as characters, e.g. \\u0003 \
             for Ctrl+C.",
            false,
            json!({
                "session": {"type": "integer"},
                "input": {"type": "string", "description": "Text to type."},
                "enter": {"type": "boolean", "description": "Press Enter afterwards. Default true."},
                "wait_s": {"type": "integer", "description":
                    "Longest time to wait for output. Default 15, max 600."},
            }),
            &["session", "input"],
        ),
        tool(
            "session_read",
            "Return output a shell session has printed since the last call, waiting up to \
             `wait_s` seconds for new output.",
            true,
            json!({
                "session": {"type": "integer"},
                "wait_s": {"type": "integer", "description": "Default 10, max 600."},
            }),
            &["session"],
        ),
        tool(
            "session_close",
            "Close a shell session and kill what runs in it.",
            false,
            json!({"session": {"type": "integer"}}),
            &["session"],
        ),
        tool(
            "file_read",
            "Read a text file on the client (UTF-8 or UTF-16). Returns up to `max_bytes` \
             starting at byte `offset`. For binary or very large files use download.",
            true,
            json!({
                "path": path("Absolute path on the client. ~ is the user's home."),
                "offset": {"type": "integer", "description": "Byte offset. Default 0."},
                "max_bytes": {"type": "integer", "description": "Default 200000, max 1000000."},
            }),
            &["path"],
        ),
        tool(
            "file_write",
            "Write a UTF-8 text file on the client, replacing it or appending to it. Missing \
             parent directories are created.",
            false,
            json!({
                "path": path("Absolute path on the client."),
                "content": {"type": "string"},
                "append": {"type": "boolean", "description": "Append instead of replacing."},
            }),
            &["path", "content"],
        ),
        tool(
            "file_edit",
            "Replace exact text in a UTF-8 file on the client. `old_string` must occur exactly \
             once unless `replace_all` is set. Line endings of the file are respected.",
            false,
            json!({
                "path": path("Absolute path on the client."),
                "old_string": {"type": "string"},
                "new_string": {"type": "string"},
                "replace_all": {"type": "boolean"},
            }),
            &["path", "old_string", "new_string"],
        ),
        tool(
            "file_list",
            "List a directory on the client: type, size, modification time (UTC), name.",
            true,
            json!({"path": path("Directory on the client.")}),
            &["path"],
        ),
        tool(
            "file_stat",
            "Show type, size and modification time of a file or directory on the client.",
            true,
            json!({"path": path("Path on the client.")}),
            &["path"],
        ),
        tool(
            "file_delete",
            "Delete a file or directory on the client. A directory that is not empty needs \
             `recursive`.",
            false,
            json!({"path": path("Path on the client."), "recursive": {"type": "boolean"}}),
            &["path"],
        ),
        tool(
            "file_mkdir",
            "Create a directory on the client, including missing parents.",
            false,
            json!({"path": path("Directory on the client.")}),
            &["path"],
        ),
        tool(
            "file_move",
            "Move or rename a file or directory on the client.",
            false,
            json!({"from": path("Current path."), "to": path("New path.")}),
            &["from", "to"],
        ),
        tool(
            "upload",
            "Copy a file from this laptop to the client (any size, verified with SHA-256). \
             Use it for installers, drivers and scripts.",
            false,
            json!({
                "local_path": path("File on the laptop."),
                "remote_path": path("Destination file path on the client."),
            }),
            &["local_path", "remote_path"],
        ),
        tool(
            "download",
            "Copy a file from the client to this laptop (any size, verified with SHA-256).",
            false,
            json!({
                "remote_path": path("File on the client."),
                "local_path": path("Destination file path on the laptop."),
            }),
            &["remote_path", "local_path"],
        ),
    ])
}

pub const INSTRUCTIONS: &str = "rdbg gives you a shell and file access on a client machine that \
a technician sits in front of. The client runs the rdbg agent, which connected to this laptop \
over a local network. Start with list_clients to see the machine, its OS and whether the agent \
has administrator rights. Use run_command for single commands, session_* when state must \
persist or a program is interactive, file_* for text files and upload/download for whole \
files. The client may have no internet access. If a task needs administrator rights and the \
agent does not have them, ask the user to click 'Restart as administrator' in the rdbg window \
(Windows) or to start rdbg with sudo (Linux).";

// ---- argument helpers ----

fn str_arg<'a>(args: &'a Value, key: &str) -> Result<&'a str, String> {
    args.get(key)
        .and_then(Value::as_str)
        .ok_or_else(|| format!("missing argument `{key}`"))
}

fn opt_str<'a>(args: &'a Value, key: &str) -> Option<&'a str> {
    args.get(key).and_then(Value::as_str).filter(|s| !s.is_empty())
}

fn opt_u64(args: &Value, key: &str) -> Option<u64> {
    let v = args.get(key)?;
    v.as_u64().or_else(|| v.as_str()?.parse().ok())
}

fn opt_bool(args: &Value, key: &str) -> Option<bool> {
    let v = args.get(key)?;
    v.as_bool().or_else(|| v.as_str()?.parse().ok())
}

fn session_arg(args: &Value) -> Result<u32, String> {
    opt_u64(args, "session")
        .map(|n| n as u32)
        .ok_or_else(|| "missing argument `session`".to_string())
}

fn unexpected(r: Response) -> String {
    format!("unexpected response from client: {r:?}")
}

// ---- implementations ----

/// Run a tool. `Err` becomes an MCP tool error.
pub async fn call(hub: &Arc<Hub>, name: &str, args: &Value) -> Result<String, String> {
    if name == "list_clients" {
        return list_clients(hub, args).await;
    }
    let client = hub.pick(opt_str(args, "client"))?;
    match name {
        "run_command" => run_command(&client, args).await,
        "session_open" => session_open(&client, args).await,
        "session_send" => session_send(&client, args).await,
        "session_read" => {
            let session = session_arg(args)?;
            let wait = Duration::from_secs(opt_u64(args, "wait_s").unwrap_or(10).min(600));
            let out = client
                .read_session(session, Duration::from_millis(700), wait)
                .await?;
            Ok(render_session(out, "(no new output)"))
        }
        "session_close" => {
            let session = session_arg(args)?;
            if !client.has_session(session) {
                return Err(format!("session {session} does not exist or has ended"));
            }
            let _ = client.request(Request::SessionClose { session }).await;
            client.forget_session(session);
            Ok(format!("Session {session} closed."))
        }
        "file_read" => file_read(&client, args).await,
        "file_write" => file_write(&client, args).await,
        "file_edit" => file_edit(&client, args).await,
        "file_list" => file_list(&client, args).await,
        "file_stat" => {
            let path = str_arg(args, "path")?;
            match client.request(Request::FsStat { path: path.into() }).await? {
                Response::Stat(s) => Ok(format!(
                    "{}{}, {}, modified {}{}",
                    if s.is_dir { "directory" } else { "file" },
                    if s.is_symlink { " (symlink)" } else { "" },
                    fmt_size(s.size),
                    s.modified.map(fmt_time).unwrap_or_else(|| "unknown".into()),
                    if s.readonly { ", read-only" } else { "" },
                )),
                other => Err(unexpected(other)),
            }
        }
        "file_delete" => {
            let path = str_arg(args, "path")?;
            let recursive = opt_bool(args, "recursive").unwrap_or(false);
            client
                .request(Request::FsRemove {
                    path: path.into(),
                    recursive,
                })
                .await?;
            Ok(format!("Deleted {path}"))
        }
        "file_mkdir" => {
            let path = str_arg(args, "path")?;
            client.request(Request::FsMkdir { path: path.into() }).await?;
            Ok(format!("Created {path}"))
        }
        "file_move" => {
            let (from, to) = (str_arg(args, "from")?, str_arg(args, "to")?);
            client
                .request(Request::FsRename {
                    from: from.into(),
                    to: to.into(),
                })
                .await?;
            Ok(format!("Moved {from} to {to}"))
        }
        "upload" => upload(&client, args).await,
        "download" => download(&client, args).await,
        other => Err(format!("unknown tool `{other}`")),
    }
}

async fn list_clients(hub: &Arc<Hub>, args: &Value) -> Result<String, String> {
    if hub.listen_error.is_some() {
        return hub.pick(None).map(|_| String::new());
    }
    if let Some(wait) = opt_u64(args, "wait_s") {
        hub.wait_for_client(Duration::from_secs(wait.min(120))).await;
    }
    let clients = hub.clients();
    let net_status = hub.net_status.lock().unwrap().clone();
    let mut net_note = if net_status.is_empty() { String::new() } else { format!("\n{net_status}") };
    if clients.is_empty() && hub.is_offline() {
        return hub.pick(None).map(|_| String::new());
    }
    let urls = crate::web::urls(hub.port);
    if clients.is_empty() && crate::web::has_agents() && !urls.is_empty() {
        net_note.push_str(&format!(
            "\nIf rdbg is not on the client yet, it can be downloaded there in a browser from \
             this laptop: {} (use the address on the network both machines share).",
            urls.join(" or ")
        ));
    }
    if clients.is_empty() {
        return Ok(format!(
            "No client connected. The hub is listening on port {} (TCP and UDP). Start rdbg on \
             the client machine; it finds this laptop automatically when both are on the same \
             network (hotspot, LAN cable, USB network adapter). If it does not, type this \
             laptop's IP address into the rdbg window and check that the laptop's firewall \
             allows port {}.{net_note}",
            hub.port, hub.port
        ));
    }
    let mut out = String::new();
    for c in clients {
        let i = &c.info;
        let admin = if i.os == "windows" { "administrator" } else { "root" };
        out.push_str(&format!(
            "{}\n  OS: {} ({})\n  User: {}, {}: {}\n  Shells: {} (first is the default)\n  \
             Address: {}, connected {} s ago, session code {}\n",
            c.name,
            i.os_version,
            i.arch,
            i.user,
            admin,
            if i.elevated { "yes" } else { "NO" },
            i.shells.join(", "),
            c.peer,
            c.connected.elapsed().as_secs(),
            c.fingerprint,
        ));
        let sessions = c.session_ids();
        if !sessions.is_empty() {
            out.push_str(&format!("  Open shell sessions: {sessions:?}\n"));
        }
    }
    out.push_str(net_note.trim_start());
    Ok(out)
}

async fn run_command(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let command = str_arg(args, "command")?;
    let timeout = opt_u64(args, "timeout_s").unwrap_or(120).clamp(1, 3600);
    let result = client
        .exec(
            opt_str(args, "shell").unwrap_or(""),
            command,
            opt_str(args, "cwd"),
            Duration::from_secs(timeout),
            40_000,
        )
        .await?;
    let mut out = if result.timed_out {
        format!("Timed out after {timeout} s; the command was killed.\n")
    } else {
        match result.code {
            Some(code) => format!("Exit code: {code}\n"),
            None => "Killed by a signal.\n".to_string(),
        }
    };
    let (stdout, stderr) = (&result.output.stdout, &result.output.stderr);
    let errors = readable_errors(&stderr.render());
    if stdout.is_empty() && errors.is_empty() {
        out.push_str("(no output)\n");
    }
    if !stdout.is_empty() {
        out.push_str(&stdout.render());
        if !out.ends_with('\n') {
            out.push('\n');
        }
    }
    if !errors.is_empty() {
        out.push_str("--- stderr ---\n");
        out.push_str(&errors);
    }
    Ok(out)
}

fn render_session(out: SessionOutput, empty: &str) -> String {
    let mut text = String::new();
    if out.dropped > 0 {
        text.push_str(&format!("[{} bytes of older output were dropped]\n", out.dropped));
    }
    let cleaned = clean_terminal(&out.data);
    if cleaned.trim().is_empty() {
        text.push_str(empty);
    } else {
        text.push_str(&cleaned);
    }
    if let Some(code) = out.exited {
        text.push_str(&match code {
            Some(c) => format!("\n[the shell exited with code {c}; the session is closed]"),
            None => "\n[the shell ended; the session is closed]".to_string(),
        });
    }
    text
}

async fn session_open(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let request = Request::SessionOpen {
        shell: opt_str(args, "shell").unwrap_or("").to_string(),
        cwd: opt_str(args, "cwd").map(str::to_string),
        cols: 200,
        rows: 50,
    };
    let session = match client.request(request).await? {
        Response::SessionOpened { session } => session,
        other => return Err(unexpected(other)),
    };
    client.register_session(session);
    let out = client
        .read_session(session, Duration::from_millis(500), Duration::from_secs(5))
        .await?;
    Ok(format!("Session {session} opened.\n{}", render_session(out, "")))
}

async fn session_send(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let session = session_arg(args)?;
    if !client.has_session(session) {
        return Err(format!("session {session} does not exist or has ended"));
    }
    let mut data = str_arg(args, "input")?.as_bytes().to_vec();
    if opt_bool(args, "enter").unwrap_or(true) {
        data.push(b'\r');
    }
    client.request(Request::SessionWrite { session, data }).await?;
    let wait = Duration::from_secs(opt_u64(args, "wait_s").unwrap_or(15).min(600));
    let out = client
        .read_session(session, Duration::from_millis(700), wait)
        .await?;
    Ok(render_session(
        out,
        "(no output yet; the command may still be running - use session_read)",
    ))
}

async fn read_chunk(
    client: &Arc<Client>,
    path: &str,
    offset: u64,
    len: usize,
) -> Result<(Vec<u8>, bool), String> {
    let request = Request::FsRead {
        path: path.into(),
        offset,
        len: len as u32,
    };
    match client.request(request).await? {
        Response::Data { data, eof } => Ok((data, eof)),
        other => Err(unexpected(other)),
    }
}

async fn file_read(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let path = str_arg(args, "path")?;
    let offset = opt_u64(args, "offset").unwrap_or(0);
    let len = opt_u64(args, "max_bytes").unwrap_or(200_000).clamp(1, 1_000_000) as usize;
    let mut data = Vec::new();
    let mut eof = false;
    while !eof && data.len() < len {
        let wanted = client.peer.file_chunk().min(len - data.len());
        let (chunk, end) = read_chunk(client, path, offset + data.len() as u64, wanted).await?;
        eof = end || chunk.is_empty();
        data.extend_from_slice(&chunk);
    }
    if data.is_empty() {
        return Ok(if offset == 0 { "(empty file)" } else { "(end of file)" }.to_string());
    }
    let (mut text, note) = decode_text(&data)?;
    if let Some(note) = note {
        text = format!("[encoding: {note}]\n{text}");
    }
    if !eof {
        text.push_str(&format!(
            "\n[more data follows; continue with offset={}]",
            offset + data.len() as u64
        ));
    }
    Ok(text)
}

async fn write_all(
    client: &Arc<Client>,
    path: &str,
    data: &[u8],
    append: bool,
) -> Result<(), String> {
    let mut offset = 0u64;
    let mut chunks = data.chunks(client.peer.file_chunk());
    // An empty file still needs one request to create or truncate it.
    let mut chunk = chunks.next().unwrap_or(&[]);
    loop {
        client
            .request(Request::FsWrite {
                path: path.into(),
                offset,
                data: chunk.to_vec(),
                truncate: !append && offset == 0,
                append,
            })
            .await?;
        offset += chunk.len() as u64;
        match chunks.next() {
            Some(next) => chunk = next,
            None => return Ok(()),
        }
    }
}

async fn file_write(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let path = str_arg(args, "path")?;
    let content = str_arg(args, "content")?;
    let append = opt_bool(args, "append").unwrap_or(false);
    write_all(client, path, content.as_bytes(), append).await?;
    Ok(format!(
        "{} {} bytes to {path}",
        if append { "Appended" } else { "Wrote" },
        content.len(),
    ))
}

async fn read_all(client: &Arc<Client>, path: &str, max: usize) -> Result<Vec<u8>, String> {
    let mut data = Vec::new();
    loop {
        let offset = data.len() as u64;
        let (chunk, eof) = read_chunk(client, path, offset, client.peer.file_chunk()).await?;
        data.extend_from_slice(&chunk);
        if eof || chunk.is_empty() {
            return Ok(data);
        }
        if data.len() > max {
            return Err(format!("{path} is too large for this operation"));
        }
    }
}

async fn file_edit(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let path = str_arg(args, "path")?;
    let mut old = str_arg(args, "old_string")?.to_string();
    let mut new = str_arg(args, "new_string")?.to_string();
    let replace_all = opt_bool(args, "replace_all").unwrap_or(false);
    if old.is_empty() {
        return Err("old_string must not be empty".to_string());
    }
    let bytes = read_all(client, path, 16 * 1024 * 1024).await?;
    let text = String::from_utf8(bytes).map_err(|_| {
        format!(
            "{path} is not UTF-8 text (maybe UTF-16); edit it with a command instead, \
             e.g. PowerShell Get-Content/Set-Content"
        )
    })?;
    // Windows files use CRLF; accept LF in the arguments.
    if !text.contains(&old) && text.contains("\r\n") && !old.contains('\r') {
        old = old.replace('\n', "\r\n");
        new = new.replace('\n', "\r\n");
    }
    let count = text.matches(&old).count();
    if count == 0 {
        return Err(format!("old_string was not found in {path}"));
    }
    if count > 1 && !replace_all {
        return Err(format!(
            "old_string occurs {count} times in {path}; add surrounding text to make it \
             unique or set replace_all"
        ));
    }
    let edited = text.replace(&old, &new);
    write_all(client, path, edited.as_bytes(), false).await?;
    Ok(format!("Replaced {count} occurrence(s) in {path}"))
}

async fn file_list(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let path = str_arg(args, "path")?;
    let entries = match client.request(Request::FsList { path: path.into() }).await? {
        Response::List(entries) => entries,
        other => return Err(unexpected(other)),
    };
    if entries.is_empty() {
        return Ok("(empty directory)".to_string());
    }
    let mut out = String::new();
    for e in entries {
        match e.stat {
            Some(s) => out.push_str(&format!(
                "{} {:>10}  {}  {}\n",
                if s.is_dir { "d" } else if s.is_symlink { "l" } else { "-" },
                if s.is_dir { String::new() } else { fmt_size(s.size) },
                s.modified.map(fmt_time).unwrap_or_else(|| " ".repeat(16)),
                e.name
            )),
            None => out.push_str(&format!("? {:>10}  {}  {}\n", "", " ".repeat(16), e.name)),
        }
    }
    Ok(out)
}

async fn remote_hash(client: &Arc<Client>, path: &str) -> Result<Vec<u8>, String> {
    match client.request(Request::FsHash { path: path.into() }).await? {
        Response::Hash(h) => Ok(h),
        other => Err(unexpected(other)),
    }
}

async fn upload(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let local = str_arg(args, "local_path")?;
    let remote = str_arg(args, "remote_path")?;
    let mut file = std::fs::File::open(local).map_err(|e| format!("{local}: {e}"))?;
    let mut hasher = Sha256::new();
    let mut offset = 0u64;
    let mut buf = vec![0u8; client.peer.file_chunk()];
    loop {
        let mut n = 0;
        while n < buf.len() {
            match file.read(&mut buf[n..]).map_err(|e| format!("{local}: {e}"))? {
                0 => break,
                read => n += read,
            }
        }
        if n == 0 && offset > 0 {
            break;
        }
        hasher.update(&buf[..n]);
        client
            .request(Request::FsWrite {
                path: remote.into(),
                offset,
                data: buf[..n].to_vec(),
                truncate: offset == 0,
                append: false,
            })
            .await?;
        offset += n as u64;
        if n < buf.len() {
            break;
        }
    }
    let local_hash = hasher.finalize().to_vec();
    if remote_hash(client, remote).await? != local_hash {
        return Err(format!(
            "upload of {remote} finished but the checksum does not match; try again"
        ));
    }
    Ok(format!(
        "Uploaded {local} to {remote} ({}, sha256 {}, verified)",
        fmt_size(offset),
        hex(&local_hash)
    ))
}

async fn download(client: &Arc<Client>, args: &Value) -> Result<String, String> {
    let remote = str_arg(args, "remote_path")?;
    let local = str_arg(args, "local_path")?;
    // Fail early when the remote file is missing, before creating the local one.
    match client.request(Request::FsStat { path: remote.into() }).await? {
        Response::Stat(s) if s.is_dir => {
            return Err(format!("{remote} is a directory; archive it on the client first"));
        }
        _ => {}
    }
    let mut file = std::fs::File::create(local).map_err(|e| format!("{local}: {e}"))?;
    let mut hasher = Sha256::new();
    let mut offset = 0u64;
    loop {
        let (data, eof) = read_chunk(client, remote, offset, client.peer.file_chunk()).await?;
        file.write_all(&data).map_err(|e| format!("{local}: {e}"))?;
        hasher.update(&data);
        offset += data.len() as u64;
        if eof || data.is_empty() {
            break;
        }
    }
    file.flush().map_err(|e| format!("{local}: {e}"))?;
    let local_hash = hasher.finalize().to_vec();
    if remote_hash(client, remote).await? != local_hash {
        return Err(format!(
            "download of {remote} finished but the checksum does not match (the file may \
             have changed while it was read); try again"
        ));
    }
    Ok(format!(
        "Downloaded {remote} to {local} ({}, sha256 {}, verified)",
        fmt_size(offset),
        hex(&local_hash)
    ))
}

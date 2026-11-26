//! Starts a hub and an agent in this process, connected over localhost, and
//! drives the agent through the same functions the MCP server calls.

use rdbg_hub::{Hub, tools};
use serde_json::{Value, json};
use std::sync::Arc;
use std::time::Duration;

async fn start(port: u16) -> Arc<Hub> {
    let hub = Hub::start(port);
    assert!(hub.listen_error.is_none(), "{:?}", hub.listen_error);
    let (manual_tx, manual_rx) = tokio::sync::watch::channel(None);
    // Keep the sender alive for the whole test process.
    std::mem::forget(manual_tx);
    tokio::spawn(rdbg_agent::run(port, manual_rx, Arc::new(|_| {})));
    hub.wait_for_client(Duration::from_secs(10)).await;
    assert_eq!(hub.clients().len(), 1, "agent did not find the hub");
    hub
}

async fn ok(hub: &Arc<Hub>, tool: &str, args: Value) -> String {
    tools::call(hub, tool, &args)
        .await
        .unwrap_or_else(|e| panic!("{tool} failed: {e}"))
}

async fn err(hub: &Arc<Hub>, tool: &str, args: Value) -> String {
    tools::call(hub, tool, &args).await.expect_err("expected an error")
}

#[tokio::test(flavor = "multi_thread")]
async fn commands() {
    let hub = start(47711).await;

    let list = ok(&hub, "list_clients", json!({})).await;
    assert!(list.contains("Shells: bash"), "{list}");
    assert!(list.contains("session code"), "{list}");

    let out = ok(&hub, "run_command", json!({"command": "echo hello; echo oops >&2; exit 3"})).await;
    assert!(out.contains("Exit code: 3"), "{out}");
    assert!(out.contains("hello\n--- stderr ---\noops"), "{out}");

    let out = ok(&hub, "run_command", json!({"command": "pwd", "cwd": "/tmp", "shell": "sh"})).await;
    assert!(out.contains("/tmp"), "{out}");

    // Quoting survives untouched.
    let out = ok(&hub, "run_command", json!({"command": "printf '%s|' \"a b\" 'c\"d' $((1+2))"})).await;
    assert!(out.contains("a b|c\"d|3|"), "{out}");

    // Timeout kills the whole process tree quickly.
    let started = std::time::Instant::now();
    let out = ok(&hub, "run_command", json!({"command": "sleep 30 & sleep 30", "timeout_s": 1})).await;
    assert!(out.contains("Timed out after 1 s"), "{out}");
    assert!(started.elapsed() < Duration::from_secs(8));

    // Large output is cut in the middle.
    let out = ok(&hub, "run_command", json!({"command": "seq 1 100000"})).await;
    assert!(out.contains("bytes omitted"), "{out}");
    assert!(out.contains("\n1\n2\n") && out.trim_end().ends_with("100000"));
    assert!(out.len() < 50_000);

    let e = err(&hub, "run_command", json!({"command": "ver", "shell": "cmd"})).await;
    assert!(e.contains("not available"), "{e}");
    let e = err(&hub, "run_command", json!({"command": "true", "client": "nope"})).await;
    assert!(e.contains("not connected"), "{e}");
}

#[tokio::test(flavor = "multi_thread")]
async fn files() {
    let hub = start(47712).await;
    let dir = tempfile::tempdir().unwrap();
    let p = |name: &str| dir.path().join(name).to_string_lossy().into_owned();

    ok(&hub, "file_write", json!({"path": p("sub/a.txt"), "content": "line one\r\nline two\r\n"})).await;
    ok(&hub, "file_write", json!({"path": p("sub/a.txt"), "content": "tail\r\n", "append": true})).await;
    let text = ok(&hub, "file_read", json!({"path": p("sub/a.txt")})).await;
    assert_eq!(text, "line one\r\nline two\r\ntail\r\n");

    // LF in the arguments matches CRLF in the file.
    ok(&hub, "file_edit", json!({"path": p("sub/a.txt"),
        "old_string": "one\nline two", "new_string": "1\nline 2"})).await;
    let text = ok(&hub, "file_read", json!({"path": p("sub/a.txt")})).await;
    assert_eq!(text, "line 1\r\nline 2\r\ntail\r\n");
    let e = err(&hub, "file_edit", json!({"path": p("sub/a.txt"),
        "old_string": "line", "new_string": "x"})).await;
    assert!(e.contains("occurs 2 times"), "{e}");
    let e = err(&hub, "file_edit", json!({"path": p("sub/a.txt"),
        "old_string": "absent", "new_string": "x"})).await;
    assert!(e.contains("not found"), "{e}");

    // Paged reading.
    let text = ok(&hub, "file_read", json!({"path": p("sub/a.txt"), "max_bytes": 6})).await;
    assert!(text.starts_with("line 1\n[more data follows; continue with offset=6]"), "{text}");

    // UTF-16 files (common on Windows) are decoded.
    let utf16: Vec<u8> = [0xFF, 0xFE]
        .into_iter()
        .chain("Größe".encode_utf16().flat_map(|u| u.to_le_bytes()))
        .collect();
    std::fs::write(dir.path().join("u16.txt"), utf16).unwrap();
    let text = ok(&hub, "file_read", json!({"path": p("u16.txt")})).await;
    assert!(text.contains("UTF-16") && text.contains("Größe"), "{text}");

    ok(&hub, "file_mkdir", json!({"path": p("x/y")})).await;
    ok(&hub, "file_move", json!({"from": p("sub/a.txt"), "to": p("x/y/b.txt")})).await;
    let list = ok(&hub, "file_list", json!({"path": p("x/y")})).await;
    assert!(list.contains("b.txt") && list.contains(" B "), "{list}");
    let stat = ok(&hub, "file_stat", json!({"path": p("x")})).await;
    assert!(stat.starts_with("directory"), "{stat}");
    let e = err(&hub, "file_delete", json!({"path": p("x")})).await;
    assert!(e.contains(&p("x")), "{e}");
    ok(&hub, "file_delete", json!({"path": p("x"), "recursive": true})).await;
    assert!(!dir.path().join("x").exists());
    let e = err(&hub, "file_read", json!({"path": p("missing.txt")})).await;
    assert!(e.contains("missing.txt"), "{e}");

    // Binary transfer in both directions, larger than one chunk, plus an
    // exact multiple of the chunk size and an empty file.
    for (name, size) in [("big.bin", 700_001usize), ("even.bin", 2 * rdbg_proto::FILE_CHUNK), ("empty.bin", 0)] {
        let data: Vec<u8> = (0..size).map(|i| (i * 7 % 256) as u8).collect();
        std::fs::write(dir.path().join(name), &data).unwrap();
        let up = ok(&hub, "upload", json!({"local_path": p(name), "remote_path": p("up.bin")})).await;
        assert!(up.contains("verified"), "{up}");
        assert_eq!(std::fs::read(dir.path().join("up.bin")).unwrap(), data);
        let down = ok(&hub, "download", json!({"remote_path": p("up.bin"), "local_path": p("down.bin")})).await;
        assert!(down.contains("verified"), "{down}");
        assert_eq!(std::fs::read(dir.path().join("down.bin")).unwrap(), data);
    }
    let e = err(&hub, "file_read", json!({"path": p("big.bin")})).await;
    assert!(e.contains("binary"), "{e}");
}

#[tokio::test(flavor = "multi_thread")]
async fn sessions() {
    let hub = start(47713).await;
    let opened = ok(&hub, "session_open", json!({"shell": "bash", "cwd": "/"})).await;
    assert!(opened.starts_with("Session 1 opened."), "{opened}");

    // State persists between calls.
    ok(&hub, "session_send", json!({"session": 1, "input": "cd /tmp && export RDBG_T=persist"})).await;
    let out = ok(&hub, "session_send", json!({"session": 1, "input": "echo \"$PWD $RDBG_T\""})).await;
    assert!(out.contains("/tmp persist"), "{out}");
    assert!(!out.contains('\x1b'), "{out:?}");

    // An interactive program reads what is typed.
    ok(&hub, "session_send", json!({"session": 1, "input": "read -p 'name? ' N"})).await;
    let out = ok(&hub, "session_send", json!({"session": 1, "input": "rdbg"})).await;
    assert!(!out.contains("command not found"), "{out}");
    let out = ok(&hub, "session_send", json!({"session": 1, "input": "echo \"hi $N\""})).await;
    assert!(out.contains("hi rdbg"), "{out}");

    // Ctrl+C interrupts, and output of a slow command arrives via session_read.
    ok(&hub, "session_send", json!({"session": 1, "input": "sleep 100", "wait_s": 1})).await;
    ok(&hub, "session_send", json!({"session": 1, "input": "\u{3}", "enter": false, "wait_s": 2})).await;
    ok(&hub, "session_send", json!({"session": 1, "input": "(sleep 2; echo late) &", "wait_s": 1})).await;
    let out = ok(&hub, "session_read", json!({"session": 1, "wait_s": 10})).await;
    assert!(out.contains("late"), "{out}");

    let list = ok(&hub, "list_clients", json!({})).await;
    assert!(list.contains("Open shell sessions: [1]"), "{list}");

    // Leaving the shell ends the session.
    let out = ok(&hub, "session_send", json!({"session": 1, "input": "exit 4"})).await;
    assert!(out.contains("exited with code 4"), "{out}");
    let e = err(&hub, "session_send", json!({"session": 1, "input": "echo"})).await;
    assert!(e.contains("has ended"), "{e}");

    let opened = ok(&hub, "session_open", json!({})).await;
    assert!(opened.starts_with("Session 2 opened."), "{opened}");
    ok(&hub, "session_close", json!({"session": 2})).await;
    let e = err(&hub, "session_read", json!({"session": 2})).await;
    assert!(e.contains("has ended"), "{e}");
}

async fn http(port: u16, request: &str) -> String {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let mut stream = tokio::net::TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    stream.write_all(request.as_bytes()).await.unwrap();
    let mut response = Vec::new();
    stream.read_to_end(&mut response).await.unwrap();
    String::from_utf8_lossy(&response).into_owned()
}

/// Browsers get the download page on the port the agent is connected to.
#[tokio::test(flavor = "multi_thread")]
async fn download_page() {
    let hub = start(47714).await;

    let page = http(47714, "GET / HTTP/1.1\r\nHost: 169.254.47.1:47714\r\n\r\n").await;
    assert!(page.starts_with("HTTP/1.1 200 OK\r\n"), "{page}");
    assert!(page.contains("<title>rdbg</title>"), "{page}");

    let head = http(47714, "HEAD /?x=1 HTTP/1.1\r\n\r\n").await;
    assert!(head.starts_with("HTTP/1.1 200 OK\r\n") && head.ends_with("\r\n\r\n"), "{head}");

    let missing = http(47714, "GET /etc/passwd HTTP/1.1\r\n\r\n").await;
    assert!(missing.starts_with("HTTP/1.1 404 "), "{missing}");

    // A host header that is not an address stays out of the page.
    let page = http(47714, "GET / HTTP/1.1\r\nHost: <script>\r\n\r\n").await;
    assert!(!page.contains("<script>"), "{page}");

    let agent = http(47714, "GET /rdbg.exe HTTP/1.1\r\n\r\n").await;
    if rdbg_hub::web::has_agents() {
        assert!(page.contains("href=\"/rdbg.exe\""), "{page}");
        assert!(agent.contains("Content-Disposition: attachment; filename=\"rdbg.exe\""));
        // Windows programs start with "MZ".
        assert!(agent.contains("\r\n\r\nMZ"));
    } else {
        assert!(page.contains("built without the agent programs"), "{page}");
        assert!(agent.starts_with("HTTP/1.1 404 "), "{agent}");
    }

    // The agent on the same port was not disturbed.
    let out = ok(&hub, "run_command", json!({"command": "echo still here"})).await;
    assert!(out.contains("still here"), "{out}");
}

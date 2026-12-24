//! The tools of the agent, each with a real agent behind the simulated device.
#![cfg(unix)]

mod common;

use common::{Rig, rig};
use serde_json::{Value, json};
use std::time::Duration;

async fn start() -> Rig {
    let rig = rig(4096, None);
    rig.start_agent().await;
    rig
}

async fn err(rig: &Rig, tool: &str, args: Value) -> String {
    rig.call(tool, args).await.expect_err("expected an error")
}

#[tokio::test(flavor = "multi_thread")]
async fn commands() {
    let rig = start().await;

    let list = rig.ok("list_clients", json!({})).await;
    assert!(list.contains("Shells: bash"), "{list}");
    assert!(list.contains("session code"), "{list}");

    let out = rig.ok("run_command", json!({"command": "echo hello; echo oops >&2; exit 3"})).await;
    assert!(out.contains("Exit code: 3"), "{out}");
    assert!(out.contains("hello\n--- stderr ---\noops"), "{out}");

    let out = rig.ok("run_command", json!({"command": "pwd", "cwd": "/tmp", "shell": "sh"})).await;
    assert!(out.contains("/tmp"), "{out}");

    // Quoting survives untouched.
    let out = rig.ok("run_command", json!({"command": "printf '%s|' \"a b\" 'c\"d' $((1+2))"})).await;
    assert!(out.contains("a b|c\"d|3|"), "{out}");

    // Timeout kills the whole process tree quickly.
    let started = std::time::Instant::now();
    let out = rig.ok("run_command", json!({"command": "sleep 30 & sleep 30", "timeout_s": 1})).await;
    assert!(out.contains("Timed out after 1 s"), "{out}");
    assert!(started.elapsed() < Duration::from_secs(8));

    // Large output is cut in the middle.
    let out = rig.ok("run_command", json!({"command": "seq 1 100000"})).await;
    assert!(out.contains("bytes omitted"), "{out}");
    assert!(out.contains("\n1\n2\n") && out.trim_end().ends_with("100000"));
    assert!(out.len() < 50_000);

    let e = err(&rig, "run_command", json!({"command": "ver", "shell": "cmd"})).await;
    assert!(e.contains("not available"), "{e}");
}

#[tokio::test(flavor = "multi_thread")]
async fn files() {
    let rig = start().await;
    let dir = tempfile::tempdir().unwrap();
    let p = |name: &str| dir.path().join(name).to_string_lossy().into_owned();

    rig.ok("file_write", json!({"path": p("sub/a.txt"), "content": "line one\r\nline two\r\n"})).await;
    rig.ok("file_write", json!({"path": p("sub/a.txt"), "content": "tail\r\n", "append": true})).await;
    let text = rig.ok("file_read", json!({"path": p("sub/a.txt")})).await;
    assert_eq!(text, "line one\r\nline two\r\ntail\r\n");

    // LF in the arguments matches CRLF in the file.
    rig.ok("file_edit", json!({"path": p("sub/a.txt"),
        "old_string": "one\nline two", "new_string": "1\nline 2"})).await;
    let text = rig.ok("file_read", json!({"path": p("sub/a.txt")})).await;
    assert_eq!(text, "line 1\r\nline 2\r\ntail\r\n");
    let e = err(&rig, "file_edit", json!({"path": p("sub/a.txt"),
        "old_string": "line", "new_string": "x"})).await;
    assert!(e.contains("occurs 2 times"), "{e}");
    let e = err(&rig, "file_edit", json!({"path": p("sub/a.txt"),
        "old_string": "absent", "new_string": "x"})).await;
    assert!(e.contains("not found"), "{e}");

    // Paged reading.
    let text = rig.ok("file_read", json!({"path": p("sub/a.txt"), "max_bytes": 6})).await;
    assert!(text.starts_with("line 1\n[more data follows; continue with offset=6]"), "{text}");

    // UTF-16 files (common on Windows) are decoded.
    let utf16: Vec<u8> = [0xFF, 0xFE]
        .into_iter()
        .chain("Größe".encode_utf16().flat_map(|u| u.to_le_bytes()))
        .collect();
    std::fs::write(dir.path().join("u16.txt"), utf16).unwrap();
    let text = rig.ok("file_read", json!({"path": p("u16.txt")})).await;
    assert!(text.contains("UTF-16") && text.contains("Größe"), "{text}");

    rig.ok("file_mkdir", json!({"path": p("x/y")})).await;
    rig.ok("file_move", json!({"from": p("sub/a.txt"), "to": p("x/y/b.txt")})).await;
    let list = rig.ok("file_list", json!({"path": p("x/y")})).await;
    assert!(list.contains("b.txt") && list.contains(" B "), "{list}");
    let stat = rig.ok("file_stat", json!({"path": p("x")})).await;
    assert!(stat.starts_with("directory"), "{stat}");
    let e = err(&rig, "file_delete", json!({"path": p("x")})).await;
    assert!(e.contains(&p("x")), "{e}");
    rig.ok("file_delete", json!({"path": p("x"), "recursive": true})).await;
    assert!(!dir.path().join("x").exists());
    let e = err(&rig, "file_read", json!({"path": p("missing.txt")})).await;
    assert!(e.contains("missing.txt"), "{e}");

    // Binary transfer in both directions, larger than one chunk, plus an
    // exact multiple of the chunk size and an empty file.
    for (name, size) in [("big.bin", 700_001usize), ("even.bin", 2 * rdbg_proto::FILE_CHUNK), ("empty.bin", 0)] {
        let data: Vec<u8> = (0..size).map(|i| (i * 7 % 256) as u8).collect();
        std::fs::write(dir.path().join(name), &data).unwrap();
        let up = rig.ok("upload", json!({"local_path": p(name), "remote_path": p("up.bin")})).await;
        assert!(up.contains("verified"), "{up}");
        assert_eq!(std::fs::read(dir.path().join("up.bin")).unwrap(), data);
        let down = rig.ok("download", json!({"remote_path": p("up.bin"), "local_path": p("down.bin")})).await;
        assert!(down.contains("verified"), "{down}");
        assert_eq!(std::fs::read(dir.path().join("down.bin")).unwrap(), data);
    }
    let e = err(&rig, "file_read", json!({"path": p("big.bin")})).await;
    assert!(e.contains("binary"), "{e}");
}

#[tokio::test(flavor = "multi_thread")]
async fn sessions() {
    let rig = start().await;
    let opened = rig.ok("session_open", json!({"shell": "bash", "cwd": "/"})).await;
    assert!(opened.starts_with("Session 1 opened."), "{opened}");

    // State persists between calls.
    rig.ok("session_send", json!({"session": 1, "input": "cd /tmp && export RDBG_T=persist"})).await;
    let out = rig.ok("session_send", json!({"session": 1, "input": "echo \"$PWD $RDBG_T\""})).await;
    assert!(out.contains("/tmp persist"), "{out}");
    assert!(!out.contains('\x1b'), "{out:?}");

    // An interactive program reads what is typed.
    rig.ok("session_send", json!({"session": 1, "input": "read -p 'name? ' N"})).await;
    let out = rig.ok("session_send", json!({"session": 1, "input": "rdbg"})).await;
    assert!(!out.contains("command not found"), "{out}");
    let out = rig.ok("session_send", json!({"session": 1, "input": "echo \"hi $N\""})).await;
    assert!(out.contains("hi rdbg"), "{out}");

    // Ctrl+C interrupts, and output of a slow command arrives via session_read.
    rig.ok("session_send", json!({"session": 1, "input": "sleep 100", "wait_s": 1})).await;
    rig.ok("session_send", json!({"session": 1, "input": "\u{3}", "enter": false, "wait_s": 2})).await;
    rig.ok("session_send", json!({"session": 1, "input": "(sleep 2; echo late) &", "wait_s": 1})).await;
    let out = rig.ok("session_read", json!({"session": 1, "wait_s": 10})).await;
    assert!(out.contains("late"), "{out}");

    let list = rig.ok("list_clients", json!({})).await;
    assert!(list.contains("Open shell sessions: [1]"), "{list}");

    // Leaving the shell ends the session.
    let out = rig.ok("session_send", json!({"session": 1, "input": "exit 4"})).await;
    assert!(out.contains("exited with code 4"), "{out}");
    let e = err(&rig, "session_send", json!({"session": 1, "input": "echo"})).await;
    assert!(e.contains("has ended"), "{e}");

    let opened = rig.ok("session_open", json!({})).await;
    assert!(opened.starts_with("Session 2 opened."), "{opened}");
    rig.ok("session_close", json!({"session": 2})).await;
    let e = err(&rig, "session_read", json!({"session": 2})).await;
    assert!(e.contains("has ended"), "{e}");
}

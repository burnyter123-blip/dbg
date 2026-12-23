//! The MCP endpoint, spoken to byte by byte.
#![cfg(unix)]

mod common;

use common::{Rig, rig};
use serde_json::{Value, json};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

const TOKEN: &str = "0123456789abcdef0123456789abcdef";

async fn start(rig: &Rig) -> u16 {
    let started = rig.core.request("mcp_start", json!({"port": 0, "token": TOKEN})).await.unwrap();
    started["port"].as_u64().unwrap() as u16
}

/// Send one request and return the status code and the rest of the response.
async fn http(port: u16, method: &str, headers: &[(&str, &str)], body: &str) -> (u16, String) {
    let mut stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    let mut request = format!("{method} /mcp HTTP/1.1\r\nConnection: close\r\n");
    if !headers.iter().any(|(name, _)| *name == "Host") {
        request += &format!("Host: 127.0.0.1:{port}\r\n");
    }
    for (name, value) in headers {
        request += &format!("{name}: {value}\r\n");
    }
    request += &format!("Content-Length: {}\r\n\r\n{body}", body.len());
    stream.write_all(request.as_bytes()).await.unwrap();
    let mut response = String::new();
    stream.read_to_string(&mut response).await.unwrap();
    let status = response.split(' ').nth(1).unwrap().parse().unwrap();
    (status, response.split_once("\r\n\r\n").unwrap().1.to_string())
}

fn authorization() -> String {
    format!("Bearer {TOKEN}")
}

async fn rpc(port: u16, message: Value) -> Value {
    let (status, body) =
        http(port, "POST", &[("Authorization", &authorization())], &message.to_string()).await;
    assert_eq!(status, 200, "{body}");
    serde_json::from_str(&body).unwrap()
}

#[tokio::test(flavor = "multi_thread")]
async fn only_authorized_local_callers() {
    let rig = rig(244, None);
    let port = start(&rig).await;
    let ping = json!({"jsonrpc": "2.0", "id": 1, "method": "ping"}).to_string();
    let authorization = authorization();
    let authorized = ("Authorization", authorization.as_str());
    let local = format!("http://localhost:{port}");

    let cases: &[(u16, &[(&str, &str)])] = &[
        (401, &[]),
        (401, &[("Authorization", "Bearer wrong")]),
        (401, &[("Authorization", TOKEN)]),
        (403, &[authorized, ("Origin", "https://example.com")]),
        (403, &[authorized, ("Origin", "null")]),
        (403, &[authorized, ("Origin", "http://localhost:1")]),
        (403, &[authorized, ("Host", "attacker.example")]),
        (200, &[authorized, ("Origin", &local)]),
        (200, &[authorized]),
    ];
    for (expected, headers) in cases {
        let (status, _) = http(port, "POST", headers, &ping).await;
        assert_eq!(status, *expected, "{headers:?}");
    }
    assert_eq!(http(port, "GET", &[authorized], "").await.0, 405);
    assert_eq!(http(port, "GET", &[], "").await.0, 401);
    assert_eq!(http(port, "POST", &[authorized], "nonsense").await.0, 400);

    // Not reachable from the network.
    if let Ok(name) = std::process::Command::new("hostname").arg("-I").output() {
        let addresses = String::from_utf8_lossy(&name.stdout).into_owned();
        for address in addresses.split_whitespace().filter(|a| a.contains('.')) {
            assert!(TcpStream::connect((address, port)).await.is_err(), "open on {address}");
        }
    }
    let short = rig.core.request("mcp_start", json!({"port": 0, "token": "short"})).await;
    assert!(short.is_err());
}

#[tokio::test(flavor = "multi_thread")]
async fn tools_over_http() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let port = start(&rig).await;
    let initialized = rpc(
        port,
        json!({"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}}),
    )
    .await;
    let instructions = initialized["result"]["instructions"].as_str().unwrap();
    assert!(instructions.contains("Elevation prompts"), "{instructions}");

    let list = rpc(port, json!({"jsonrpc": "2.0", "id": 1, "method": "tools/list"})).await;
    let tools = list["result"]["tools"].as_array().unwrap();
    for name in ["run_command", "download", "inject_hid", "fire_payload", "get_status"] {
        assert_eq!(tools.iter().filter(|tool| tool["name"] == name).count(), 1, "{name}");
    }
    for name in ["inject_hid", "fire_payload"] {
        let tool = tools.iter().find(|tool| tool["name"] == name).unwrap();
        assert!(tool["description"].as_str().unwrap().contains("human at the machine"), "{name}");
    }

    let call = json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call",
        "params": {"name": "run_command", "arguments": {"command": "echo over http"}}});
    let result = rpc(port, call.clone()).await;
    assert!(result["result"]["content"][0]["text"].as_str().unwrap().contains("over http"));

    let accept = ("Accept", "application/json, text/event-stream");
    let (status, body) = http(
        port,
        "POST",
        &[("Authorization", &authorization()), accept],
        &call.to_string(),
    )
    .await;
    assert_eq!(status, 200);
    assert!(body.contains("event: message") && body.contains("over http"), "{body}");
}

#[tokio::test(flavor = "multi_thread")]
async fn cancelled_and_abandoned_calls_stop() {
    let rig = rig(244, None);
    rig.start_agent().await;
    let port = start(&rig).await;
    let authorization = authorization();
    let sleep = json!({"jsonrpc": "2.0", "id": 9, "method": "tools/call",
        "params": {"name": "run_command", "arguments": {"command": "sleep 60"}}})
    .to_string();
    let headers = |session: &'static str| {
        [
            ("Authorization".to_string(), authorization.clone()),
            ("Mcp-Session-Id".to_string(), session.to_string()),
            ("Accept".to_string(), "text/event-stream".to_string()),
        ]
    };
    let begin = async |session: &'static str| {
        let from = rig.position();
        let (headers, sleep) = (headers(session), sleep.clone());
        let call = tokio::spawn(async move {
            let headers: Vec<_> = headers.iter().map(|(a, b)| (a.as_str(), b.as_str())).collect();
            http(port, "POST", &headers, &sleep).await
        });
        let running = rig.event(from, |e| e["state"] == "running").await;
        (call, running["id"].clone(), from)
    };
    let cancel = json!({"jsonrpc": "2.0", "method": "notifications/cancelled",
        "params": {"requestId": 9}})
    .to_string();

    let (call, id, from) = begin("a").await;
    // The same request id of another client is another call.
    let other = [("Authorization", authorization.as_str()), ("Mcp-Session-Id", "b")];
    assert_eq!(http(port, "POST", &other, &cancel).await.0, 202);
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!call.is_finished());
    let same = [("Authorization", authorization.as_str()), ("Mcp-Session-Id", "a")];
    assert_eq!(http(port, "POST", &same, &cancel).await.0, 202);
    rig.event(from, |e| e["id"] == id && e["state"] == "stopped").await;
    assert!(!call.await.unwrap().1.contains("result"));

    // The caller hangs up.
    let (call, id, from) = begin("a").await;
    call.abort();
    rig.event(from, |e| e["id"] == id && e["state"] == "stopped").await;

    // The operator turns the endpoint off.
    let (_call, id, from) = begin("a").await;
    rig.core.request("mcp_stop", json!({})).await.unwrap();
    rig.event(from, |e| e["id"] == id && e["state"] == "stopped").await;
    assert!(TcpStream::connect(("127.0.0.1", port)).await.is_err());
}

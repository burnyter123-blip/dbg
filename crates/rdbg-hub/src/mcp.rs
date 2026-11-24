//! Minimal MCP server over stdio (newline-delimited JSON-RPC 2.0).

use crate::{Hub, tools};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::mpsc;

const DEFAULT_PROTOCOL: &str = "2025-06-18";

/// Serve MCP on stdin/stdout until stdin closes.
pub async fn serve_stdio(hub: Arc<Hub>) {
    let (out_tx, mut out_rx) = mpsc::channel::<Value>(64);
    let writer = tokio::spawn(async move {
        let mut stdout = tokio::io::stdout();
        while let Some(msg) = out_rx.recv().await {
            let mut line = msg.to_string();
            line.push('\n');
            if stdout.write_all(line.as_bytes()).await.is_err() || stdout.flush().await.is_err() {
                break;
            }
        }
    });
    // Running tool calls by request id, so they can be cancelled.
    let running: Arc<Mutex<HashMap<String, tokio::task::AbortHandle>>> = Arc::default();
    let mut lines = BufReader::new(tokio::io::stdin()).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        if line.trim().is_empty() {
            continue;
        }
        let msg: Value = match serde_json::from_str(&line) {
            Ok(v) => v,
            Err(e) => {
                let _ = out_tx
                    .send(json!({"jsonrpc": "2.0", "id": null,
                        "error": {"code": -32700, "message": format!("parse error: {e}")}}))
                    .await;
                continue;
            }
        };
        let method = msg.get("method").and_then(Value::as_str).unwrap_or("");
        let params = msg.get("params").cloned().unwrap_or(Value::Null);
        let Some(id) = msg.get("id").cloned() else {
            // Notification.
            if method == "notifications/cancelled"
                && let Some(request_id) = params.get("requestId")
                    && let Some(task) = running.lock().unwrap().remove(&request_id.to_string()) {
                        task.abort();
                    }
            continue;
        };
        let result = match method {
            "initialize" => {
                let version = params
                    .get("protocolVersion")
                    .and_then(Value::as_str)
                    .unwrap_or(DEFAULT_PROTOCOL);
                Ok(json!({
                    "protocolVersion": version,
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "rdbg", "version": env!("CARGO_PKG_VERSION")},
                    "instructions": tools::INSTRUCTIONS,
                }))
            }
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({"tools": tools::definitions()})),
            "tools/call" => {
                let hub = hub.clone();
                let out_tx = out_tx.clone();
                let running_done = running.clone();
                let key = id.to_string();
                let task_key = key.clone();
                let task = tokio::spawn(async move {
                    let name = params.get("name").and_then(Value::as_str).unwrap_or("");
                    let empty = json!({});
                    let args = params.get("arguments").unwrap_or(&empty);
                    let (text, is_error) = match tools::call(&hub, name, args).await {
                        Ok(text) => (text, false),
                        Err(text) => (text, true),
                    };
                    running_done.lock().unwrap().remove(&task_key);
                    let _ = out_tx
                        .send(json!({"jsonrpc": "2.0", "id": id, "result": {
                            "content": [{"type": "text", "text": text}],
                            "isError": is_error,
                        }}))
                        .await;
                });
                running.lock().unwrap().insert(key, task.abort_handle());
                continue;
            }
            "resources/list" => Ok(json!({"resources": []})),
            "prompts/list" => Ok(json!({"prompts": []})),
            other => Err(json!({"code": -32601, "message": format!("method not found: {other}")})),
        };
        let reply = match result {
            Ok(result) => json!({"jsonrpc": "2.0", "id": id, "result": result}),
            Err(error) => json!({"jsonrpc": "2.0", "id": id, "error": error}),
        };
        if out_tx.send(reply).await.is_err() {
            break;
        }
    }
    drop(out_tx);
    let _ = tokio::time::timeout(std::time::Duration::from_secs(2), writer).await;
}

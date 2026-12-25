//! Minimal MCP server: the JSON-RPC messages, without their transport.

use crate::Core;
use crate::tools::{self, INSTRUCTIONS, Output};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use tokio::sync::oneshot;

const DEFAULT_PROTOCOL: &str = "2025-06-18";

/// A connection and a request id on it. Two connections can use the same ids.
type CallKey = (String, String);
/// `None` when the request was cancelled and must not be answered.
pub type Reply = Pin<Box<dyn Future<Output = Option<Value>> + Send>>;

pub struct Server {
    core: Arc<Core>,
    /// Running tool calls. Dropping the sender cancels the call.
    running: Mutex<HashMap<CallKey, oneshot::Sender<()>>>,
}

/// Forgets the call when it ends in any way.
struct Running {
    server: Arc<Server>,
    key: CallKey,
}

impl Drop for Running {
    fn drop(&mut self) {
        self.server.running.lock().unwrap().remove(&self.key);
    }
}

pub fn parse_error(problem: impl std::fmt::Display) -> Value {
    json!({"jsonrpc": "2.0", "id": null,
        "error": {"code": -32700, "message": format!("parse error: {problem}")}})
}

impl Server {
    pub fn new(core: Arc<Core>) -> Arc<Server> {
        Arc::new(Server { core, running: Mutex::default() })
    }

    /// Take one message from `connection`. A request gives the future of its
    /// reply; a notification is handled at once and gives `None`.
    pub fn accept(self: &Arc<Self>, connection: &str, message: Value) -> Option<Reply> {
        let method = message.get("method").and_then(Value::as_str).unwrap_or("");
        let params = message.get("params").cloned().unwrap_or(Value::Null);
        let Some(id) = message.get("id").cloned() else {
            if method == "notifications/cancelled"
                && let Some(request_id) = params.get("requestId")
            {
                let key = (connection.to_string(), request_id.to_string());
                self.running.lock().unwrap().remove(&key);
            }
            return None;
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
                    "instructions": INSTRUCTIONS,
                }))
            }
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({"tools": tools::definitions()})),
            "tools/call" => return Some(self.call(connection, id, params)),
            "resources/list" => Ok(json!({"resources": []})),
            "prompts/list" => Ok(json!({"prompts": []})),
            other => Err(json!({"code": -32601, "message": format!("method not found: {other}")})),
        };
        let reply = match result {
            Ok(result) => json!({"jsonrpc": "2.0", "id": id, "result": result}),
            Err(error) => json!({"jsonrpc": "2.0", "id": id, "error": error}),
        };
        Some(Box::pin(std::future::ready(Some(reply))))
    }

    fn call(self: &Arc<Self>, connection: &str, id: Value, params: Value) -> Reply {
        let key = (connection.to_string(), id.to_string());
        let (cancel, cancelled) = oneshot::channel();
        self.running.lock().unwrap().insert(key.clone(), cancel);
        let running = Running {
            server: self.clone(),
            key,
        };
        Box::pin(async move {
            let name = params.get("name").and_then(Value::as_str).unwrap_or("");
            let empty = json!({});
            let args = params.get("arguments").unwrap_or(&empty);
            let result = tokio::select! {
                result = running.server.core.call_tool("mcp", name, args) => result,
                _ = cancelled => return None,
            };
            let (output, is_error) = match result {
                Ok(output) => (output, false),
                Err(problem) => (Output { text: problem, images: Vec::new() }, true),
            };
            let mut content = vec![json!({"type": "text", "text": output.text})];
            content.extend(output.images.into_iter().map(|image| {
                json!({"type": "image", "mimeType": image.media_type, "data": image.base64})
            }));
            Some(json!({"jsonrpc": "2.0", "id": id, "result": {
                "content": content,
                "isError": is_error,
            }}))
        })
    }
}

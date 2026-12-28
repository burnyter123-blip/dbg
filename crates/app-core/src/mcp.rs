use crate::Core;
use crate::tools::{self, INSTRUCTIONS, Output};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use tokio::sync::oneshot;

const DEFAULT_PROTOCOL: &str = "2025-06-18";

type CallKey = (String, String);
pub type Reply = Pin<Box<dyn Future<Output = Option<Value>> + Send>>;

pub struct Server {
    core: Arc<Core>,
    running: Mutex<HashMap<CallKey, oneshot::Sender<()>>>,
}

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

    pub fn accept(self: &Arc<Self>, connection: &str, message: Value) -> Option<Reply> {
        let method = message["method"].as_str().unwrap_or("");
        let params = message["params"].clone();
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
                Ok(json!({
                    "protocolVersion": params["protocolVersion"].as_str().unwrap_or(DEFAULT_PROTOCOL),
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
        let running = Running { server: self.clone(), key };
        Box::pin(async move {
            let name = params["name"].as_str().unwrap_or("");
            let result = tokio::select! {
                result = running.server.core.call_tool("mcp", name, &params["arguments"]) => result,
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

//! Minimal MCP server: JSON-RPC handling shared by every transport, and the
//! stdio transport (newline-delimited JSON-RPC 2.0).

use crate::{Hub, tools};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::{mpsc, oneshot};

const DEFAULT_PROTOCOL: &str = "2025-06-18";

/// The result of a tool.
#[derive(Debug, Default)]
pub struct Output {
    pub text: String,
    pub images: Vec<Image>,
}

#[derive(Debug)]
pub struct Image {
    pub media_type: &'static str,
    pub base64: String,
}

impl From<String> for Output {
    fn from(text: String) -> Output {
        Output { text, images: Vec::new() }
    }
}

/// The tools behind an MCP server.
pub trait ToolSet: Send + Sync + 'static {
    fn instructions(&self) -> String;
    fn definitions(&self) -> Value;
    /// Run a tool. `Err` becomes an MCP tool error. Dropping the future must
    /// stop the work.
    fn call(&self, name: &str, args: &Value)
    -> impl Future<Output = Result<Output, String>> + Send;
}

impl ToolSet for Arc<Hub> {
    fn instructions(&self) -> String {
        tools::INSTRUCTIONS.to_string()
    }

    fn definitions(&self) -> Value {
        tools::definitions()
    }

    async fn call(&self, name: &str, args: &Value) -> Result<Output, String> {
        tools::call(self, name, args).await.map(Output::from)
    }
}

/// A connection and a request id on it. Two connections can use the same ids.
type CallKey = (String, String);
/// `None` when the request was cancelled and must not be answered.
pub type Reply = Pin<Box<dyn Future<Output = Option<Value>> + Send>>;

pub struct Server<T> {
    tools: T,
    /// Running tool calls. Dropping the sender cancels the call.
    running: Mutex<HashMap<CallKey, oneshot::Sender<()>>>,
}

/// Forgets the call when it ends in any way.
struct Running<T: ToolSet> {
    server: Arc<Server<T>>,
    key: CallKey,
}

impl<T: ToolSet> Drop for Running<T> {
    fn drop(&mut self) {
        self.server.running.lock().unwrap().remove(&self.key);
    }
}

pub fn parse_error(problem: impl std::fmt::Display) -> Value {
    json!({"jsonrpc": "2.0", "id": null,
        "error": {"code": -32700, "message": format!("parse error: {problem}")}})
}

impl<T: ToolSet> Server<T> {
    pub fn new(tools: T) -> Arc<Server<T>> {
        Arc::new(Server {
            tools,
            running: Mutex::default(),
        })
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
                    "instructions": self.tools.instructions(),
                }))
            }
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({"tools": self.tools.definitions()})),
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
                result = running.server.tools.call(name, args) => result,
                _ = cancelled => return None,
            };
            let (output, is_error) = match result {
                Ok(output) => (output, false),
                Err(problem) => (Output::from(problem), true),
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

/// Serve MCP on stdin/stdout until stdin closes.
pub async fn serve_stdio(hub: Arc<Hub>) {
    let server = Server::new(hub);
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
    let mut calls = tokio::task::JoinSet::new();
    let mut lines = BufReader::new(tokio::io::stdin()).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        while calls.try_join_next().is_some() {}
        if line.trim().is_empty() {
            continue;
        }
        let reply = match serde_json::from_str(&line) {
            Ok(message) => server.accept("stdio", message),
            Err(e) => Some(Box::pin(std::future::ready(Some(parse_error(e)))) as Reply),
        };
        if let Some(reply) = reply {
            let out_tx = out_tx.clone();
            calls.spawn(async move {
                if let Some(reply) = reply.await {
                    let _ = out_tx.send(reply).await;
                }
            });
        }
    }
    // Replies that are ready still go out; running tool calls get no more time.
    drop(out_tx);
    let _ = tokio::time::timeout(std::time::Duration::from_secs(2), async {
        while calls.join_next().await.is_some() {}
        let _ = writer.await;
    })
    .await;
}

//! MCP over streamable HTTP on 127.0.0.1.
//!
//! This endpoint runs commands on the client's machine, so every request needs
//! the bearer token. Requests that a web page could have caused are refused
//! before that: any `Origin` other than our own, and a foreign `Host` (DNS
//! rebinding).

use crate::Core;
use crate::tools::McpTools;
use axum::Router;
use axum::body::Bytes;
use axum::extract::{DefaultBodyLimit, Request, State};
use axum::http::{HeaderMap, HeaderValue, Method, StatusCode, header};
use axum::middleware::{self, Next};
use axum::response::sse::{Event, KeepAlive, Sse};
use axum::response::{IntoResponse, Response};
use axum::routing::post;
use rdbg_hub::mcp::{Server, parse_error};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::convert::Infallible;
use std::net::Ipv4Addr;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;
use tokio::net::TcpListener;
use tokio::task::JoinHandle;

const SESSION_HEADER: &str = "mcp-session-id";
/// file_write takes its content in the request.
const MAX_BODY: usize = 8 * 1024 * 1024;

pub struct HttpServer {
    pub port: u16,
    core: Arc<Core>,
    stopped: Arc<AtomicBool>,
    task: JoinHandle<()>,
}

#[derive(Clone)]
struct Guard {
    port: u16,
    token_hash: [u8; 32],
    /// Connections outlive the listener; they must not outlive the permission.
    stopped: Arc<AtomicBool>,
}

fn hash(text: &str) -> [u8; 32] {
    Sha256::digest(text.as_bytes()).into()
}

impl HttpServer {
    pub async fn start(core: Arc<Core>, port: u16, token: &str) -> Result<HttpServer, String> {
        if token.len() < 32 {
            return Err("the access token is too short".to_string());
        }
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, port))
            .await
            .map_err(|e| format!("cannot listen on 127.0.0.1:{port}: {e}"))?;
        let port = listener.local_addr().map_err(|e| e.to_string())?.port();
        let stopped = Arc::new(AtomicBool::new(false));
        let guard = Guard { port, token_hash: hash(token), stopped: stopped.clone() };
        let router = Router::new()
            // Other methods get 405: there is no server-initiated stream.
            .route("/mcp", post(message))
            .layer(DefaultBodyLimit::max(MAX_BODY))
            .with_state(Server::new(McpTools(core.clone())))
            .layer(middleware::from_fn_with_state(guard, check));
        let task = tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        });
        Ok(HttpServer { port, core, stopped, task })
    }

    /// Stop listening, refuse everything on open connections and stop the
    /// calls that came through them.
    pub async fn stop(self) {
        self.stopped.store(true, Ordering::SeqCst);
        self.core.activity.stop_from("mcp");
        self.task.abort();
        let _ = self.task.await;
    }
}

async fn check(State(guard): State<Guard>, request: Request, next: Next) -> Response {
    let refuse = |status: StatusCode, text: &'static str| (status, text).into_response();
    if guard.stopped.load(Ordering::SeqCst) {
        return refuse(StatusCode::SERVICE_UNAVAILABLE, "turned off in the app");
    }
    let headers = request.headers();
    let ours = |value: &HeaderValue, prefix: &str| {
        ["127.0.0.1", "localhost"]
            .iter()
            .any(|host| value.as_bytes() == format!("{prefix}{host}:{}", guard.port).as_bytes())
    };
    if headers.get_all(header::ORIGIN).iter().any(|origin| !ours(origin, "http://")) {
        return refuse(StatusCode::FORBIDDEN, "origin not allowed");
    }
    if !headers.get(header::HOST).is_some_and(|host| ours(host, "")) {
        return refuse(StatusCode::FORBIDDEN, "host not allowed");
    }
    let token = headers
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "));
    // Comparing hashes: the time taken says nothing about the token.
    if !token.is_some_and(|token| hash(token) == guard.token_hash) {
        let mut response = refuse(StatusCode::UNAUTHORIZED, "missing or wrong token");
        response
            .headers_mut()
            .insert(header::WWW_AUTHENTICATE, HeaderValue::from_static("Bearer"));
        return response;
    }
    if request.method() == Method::DELETE {
        // End of a session. Nothing is kept for it.
        return StatusCode::NO_CONTENT.into_response();
    }
    next.run(request).await
}

async fn message(
    State(server): State<Arc<Server<McpTools>>>,
    headers: HeaderMap,
    body: Bytes,
) -> Response {
    let message: Value = match serde_json::from_slice(&body) {
        Ok(message @ Value::Object(_)) => message,
        Ok(_) => return json(StatusCode::BAD_REQUEST, parse_error("not a single message")),
        Err(e) => return json(StatusCode::BAD_REQUEST, parse_error(e)),
    };
    let method = message.get("method").and_then(Value::as_str).unwrap_or("").to_string();
    let header = |name: &str| headers.get(name).and_then(|value| value.to_str().ok());
    let session = header(SESSION_HEADER).unwrap_or("");
    let Some(reply) = server.accept(session, message) else {
        return StatusCode::ACCEPTED.into_response();
    };
    let streams = header("accept").is_some_and(|accept| accept.contains("text/event-stream"));
    if method == "tools/call" && streams {
        // A stream answers at once and keeps the connection alive during long
        // calls. When the caller goes away the call is dropped with it: there
        // is no way to fetch the result later.
        let events = futures_util::StreamExt::filter_map(
            futures_util::stream::once(reply),
            |reply| async move {
                Some(Ok::<_, Infallible>(Event::default().event("message").data(reply?.to_string())))
            },
        );
        return Sse::new(events)
            .keep_alive(KeepAlive::new().interval(Duration::from_secs(10)))
            .into_response();
    }
    let Some(reply) = reply.await else {
        return StatusCode::ACCEPTED.into_response();
    };
    let mut response = json(StatusCode::OK, reply);
    if method == "initialize"
        && let Ok(id) = crate::new_token()
        && let Ok(id) = HeaderValue::from_str(&id[..32])
    {
        // Only used to tell the request ids of several clients apart.
        response.headers_mut().insert(SESSION_HEADER, id);
    }
    response
}

fn json(status: StatusCode, body: Value) -> Response {
    let content_type = [(header::CONTENT_TYPE, "application/json")];
    (status, content_type, body.to_string()).into_response()
}

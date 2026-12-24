//! Download page for the agent, served on the hub's own TCP port.
//!
//! A browser on the client opens `http://<laptop>:47600/` and gets the agent
//! for its system, so no USB stick is needed. Agents and browsers share the
//! port: an agent starts with a Noise handshake frame, a browser with `GET`.
//!
//! The agent binaries are compiled into the hub by the `embed-agents`
//! feature (`build.sh` turns it on); without it the page says they are missing.

use anyhow::Result;
use std::net::{IpAddr, SocketAddr};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpStream;

pub struct Download {
    pub file: &'static str,
    pub system: &'static str,
    pub bytes: Option<&'static [u8]>,
}

#[cfg(feature = "embed-agents")]
pub const DOWNLOADS: [Download; 2] = [
    Download {
        file: "rdbg.exe",
        system: "Windows",
        bytes: Some(include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../dist/rdbg.exe"))),
    },
    Download {
        file: "rdbg",
        system: "Linux",
        bytes: Some(include_bytes!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../dist/rdbg"))),
    },
];

#[cfg(not(feature = "embed-agents"))]
pub const DOWNLOADS: [Download; 2] = [
    Download { file: "rdbg.exe", system: "Windows", bytes: None },
    Download { file: "rdbg", system: "Linux", bytes: None },
];

pub fn has_agents() -> bool {
    DOWNLOADS.iter().any(|d| d.bytes.is_some())
}

/// Addresses of the download page, one per IPv4 address of this machine.
pub fn urls(port: u16) -> Vec<String> {
    let mut urls: Vec<String> = if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter(|i| !i.is_loopback())
        .filter_map(|i| match i.ip() {
            IpAddr::V4(ip) => Some(format!("http://{ip}:{port}/")),
            IpAddr::V6(_) => None,
        })
        .collect();
    urls.sort();
    urls.dedup();
    urls
}

/// Wait for the first bytes of a new connection and tell whether a browser
/// sent them. The bytes stay in the socket for whoever handles it next.
pub async fn is_http(stream: &TcpStream) -> bool {
    let sniff = async {
        let mut first = [0u8; 4];
        loop {
            match stream.peek(&mut first).await {
                Ok(0) | Err(_) => return false,
                Ok(n) => {
                    let got = &first[..n];
                    if !b"GET ".starts_with(got) && !b"HEAD".starts_with(got) {
                        return false;
                    }
                    if n == first.len() {
                        return true;
                    }
                }
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    };
    tokio::time::timeout(Duration::from_secs(10), sniff)
        .await
        .unwrap_or(false)
}

/// Answer one HTTP request and close the connection.
pub async fn serve(mut stream: TcpStream, addr: SocketAddr) -> Result<()> {
    let mut head = Vec::new();
    let mut buf = [0u8; 1024];
    let read = async {
        while !head.windows(4).any(|w| w == b"\r\n\r\n") && head.len() < 8192 {
            match stream.read(&mut buf).await? {
                0 => break,
                n => head.extend_from_slice(&buf[..n]),
            }
        }
        std::io::Result::Ok(())
    };
    tokio::time::timeout(Duration::from_secs(10), read).await??;
    let head = String::from_utf8_lossy(&head).into_owned();
    let mut lines = head.lines();
    let mut request = lines.next().unwrap_or_default().split(' ');
    let head_only = request.next() == Some("HEAD");
    let path = request.next().unwrap_or("/");
    let path = path.split(['?', '#']).next().unwrap_or("/");
    let host = lines
        .find_map(|l| {
            let (name, value) = l.split_once(':')?;
            name.eq_ignore_ascii_case("host").then(|| value.trim().to_string())
        })
        // The value ends up in the page; keep only what an address can contain.
        .filter(|h| !h.is_empty() && h.chars().all(|c| c.is_ascii_alphanumeric() || ".-:[]".contains(c)));

    let download = DOWNLOADS.iter().find(|d| path.strip_prefix('/') == Some(d.file));
    let page;
    let (status, headers, body): (&str, String, &[u8]) = match (path, download) {
        ("/", _) => {
            page = index(host.as_deref());
            ("200 OK", "Content-Type: text/html; charset=utf-8\r\n".to_string(), page.as_bytes())
        }
        (_, Some(Download { file, bytes: Some(bytes), .. })) => {
            if !head_only {
                eprintln!("rdbg-hub: {addr} downloads {file}");
            }
            let headers = format!(
                "Content-Type: application/octet-stream\r\n\
                 Content-Disposition: attachment; filename=\"{file}\"\r\n"
            );
            ("200 OK", headers, bytes)
        }
        _ => (
            "404 Not Found",
            "Content-Type: text/plain; charset=utf-8\r\n".to_string(),
            b"Not found. The download page is at /\n",
        ),
    };
    let response = format!(
        "HTTP/1.1 {status}\r\n{headers}Content-Length: {}\r\nCache-Control: no-store\r\n\
         Connection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(response.as_bytes()).await?;
    if !head_only {
        stream.write_all(body).await?;
    }
    stream.shutdown().await?;
    Ok(())
}

fn index(host: Option<&str>) -> String {
    let laptop = escape(&rdbg_proto::hostname());
    let mut links = String::new();
    for d in &DOWNLOADS {
        if let Some(bytes) = d.bytes {
            links.push_str(&format!(
                "<a class=\"dl\" href=\"/{file}\" download><b>{system}</b>\
                 <span>{file} · {size:.1} MB</span></a>\n",
                file = d.file,
                system = d.system,
                size = bytes.len() as f64 / 1_048_576.0,
            ));
        }
    }
    let body = if links.is_empty() {
        "<p>This hub was built without the agent programs. Build it with \
         <code>./build.sh</code> to offer them here.</p>"
            .to_string()
    } else {
        let curl = host.map_or(String::new(), |host| {
            format!(
                "<p>Linux without a browser:</p>\n\
                 <pre>curl -O http://{host}/rdbg &amp;&amp; chmod +x rdbg &amp;&amp; ./rdbg</pre>\n"
            )
        });
        format!(
            "<p>Download the program for this computer and start it. It connects to \
             <b>{laptop}</b> by itself; nothing is installed.</p>\n\
             <div class=\"dls\">\n{links}</div>\n\
             <p>Windows may show “Windows protected your PC” when you start it: choose \
             <b>More info</b>, then <b>Run anyway</b>.</p>\n{curl}"
        )
    };
    let icon_address = ICON.replace('"', "'").replace('#', "%23").replace('<', "%3C").replace('>', "%3E");
    format!(
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n\
         <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n\
         <title>rdbg</title>\n<link rel=\"icon\" href=\"data:image/svg+xml,{icon_address}\">\n<style>{STYLE}</style>\n</head>\n<body>\n<main>\n\
         <h1>{ICON}rdbg <small>remote debug</small></h1>\n{body}</main>\n</body>\n</html>\n"
    )
}

/// Made by `brand/build.py`.
const ICON: &str = include_str!("icon.svg");

const STYLE: &str = "\
:root{color-scheme:light dark}\
body{margin:0;font:16px/1.5 system-ui,sans-serif}\
main{max-width:34rem;margin:0 auto;padding:2.5rem 1rem}\
h1{font-size:1.6rem;margin:0 0 1rem}\
h1 svg{width:2.4rem;vertical-align:middle;margin-right:.6rem}\
h1 small{font-size:1rem;font-weight:400;opacity:.6;margin-left:.4rem}\
.dls{display:flex;flex-wrap:wrap;gap:.75rem;margin:1.5rem 0}\
.dl{flex:1 1 12rem;padding:.9rem 1.1rem;border:1px solid;border-radius:.5rem;\
color:inherit;text-decoration:none}\
.dl:hover,.dl:focus{background:color-mix(in srgb,currentColor 10%,transparent)}\
.dl b{display:block;font-size:1.15rem}\
.dl span{opacity:.7;font-size:.9rem}\
pre{padding:.75rem;border:1px solid;border-radius:.5rem;overflow-x:auto;font-size:.9rem}";

fn escape(text: &str) -> String {
    text.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

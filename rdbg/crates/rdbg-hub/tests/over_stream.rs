//! Drives an agent over plain byte streams instead of TCP: an in-process pipe,
//! and a pseudo terminal that stands in for the USB device's serial port.
#![cfg(unix)]

use rdbg_agent::serial::{self, SerialTarget};
use rdbg_hub::client::Peer;
use rdbg_hub::{Hub, tools};
use serde_json::{Value, json};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt, DuplexStream};
use tokio::task::JoinHandle;
use tokio_serial::{SerialPort, SerialStream};

/// Small on purpose: the real device can only buffer a few kilobytes.
const PIPE_CAPACITY: usize = 512;

async fn ok(hub: &Arc<Hub>, tool: &str, args: Value) -> String {
    tools::call(hub, tool, &args)
        .await
        .unwrap_or_else(|e| panic!("{tool} failed: {e}"))
}

async fn wait_for_agent(hub: &Arc<Hub>) {
    hub.wait_for_client(Duration::from_secs(30)).await;
    assert_eq!(hub.clients().len(), 1, "agent did not connect");
}

/// Commands, a shell session and files, through the MCP tool functions.
async fn exercise(hub: &Arc<Hub>) {
    let out = ok(hub, "run_command", json!({"command": "echo hello; echo oops >&2; exit 3"})).await;
    assert!(out.contains("Exit code: 3"), "{out}");
    assert!(out.contains("hello\n--- stderr ---\noops"), "{out}");

    let opened = ok(hub, "session_open", json!({"shell": "bash", "cwd": "/"})).await;
    assert!(opened.starts_with("Session 1 opened."), "{opened}");
    ok(hub, "session_send", json!({"session": 1, "input": "cd /tmp && export RDBG_T=persist"})).await;
    let out = ok(hub, "session_send", json!({"session": 1, "input": "echo \"$PWD $RDBG_T\""})).await;
    assert!(out.contains("/tmp persist"), "{out}");
    let out = ok(hub, "session_send", json!({"session": 1, "input": "exit 4"})).await;
    assert!(out.contains("exited with code 4"), "{out}");

    let dir = tempfile::tempdir().unwrap();
    let path = |name: &str| dir.path().join(name).to_string_lossy().into_owned();
    ok(hub, "file_write", json!({"path": path("a.txt"), "content": "one\r\ntwo\r\n"})).await;
    let text = ok(hub, "file_read", json!({"path": path("a.txt")})).await;
    assert_eq!(text, "one\r\ntwo\r\n");

    // Every byte value, over several chunks and frames: a terminal that is not
    // in raw mode would change some of them.
    let data: Vec<u8> = (0..700_000u32).map(|i| (i.wrapping_mul(31) >> 3) as u8).collect();
    std::fs::write(dir.path().join("local.bin"), &data).unwrap();
    ok(hub, "upload", json!({"local_path": path("local.bin"), "remote_path": path("up.bin")})).await;
    ok(hub, "download", json!({"remote_path": path("up.bin"), "local_path": path("down.bin")})).await;
    assert_eq!(std::fs::read(dir.path().join("down.bin")).unwrap(), data);
}

#[tokio::test(flavor = "multi_thread")]
async fn over_a_pipe() {
    let hub = Hub::offline();
    let (hub_end, agent_end) = tokio::io::duplex(PIPE_CAPACITY);
    let serving = tokio::spawn(hub.clone().serve(hub_end, Peer::Stream("pipe".into())));
    let agent = tokio::spawn(async move {
        rdbg_agent::conn::serve(agent_end, "pipe".into(), &(Arc::new(|_| {}) as _)).await
    });
    wait_for_agent(&hub).await;
    let list = ok(&hub, "list_clients", json!({})).await;
    assert!(list.contains("Address: pipe"), "{list}");
    exercise(&hub).await;

    // Closing the client must reach the agent, which has no other way to
    // notice before its 20 s timeout.
    hub.clients()[0].close();
    let ended = tokio::time::timeout(Duration::from_secs(5), async {
        assert!(serving.await.unwrap().is_err());
        assert!(agent.await.unwrap().is_err());
    });
    ended.await.expect("link stayed open after close");
    assert!(hub.clients().is_empty());
}

/// The device: forwards bytes between its serial port and whichever stream is
/// attached, and understands none of them.
#[derive(Debug)]
struct FakeDevice {
    port: SerialStream,
    path: String,
    /// Keeps the terminal open while the agent is not connected to it.
    _keep_open: SerialStream,
}

impl FakeDevice {
    fn plug_in() -> FakeDevice {
        let (port, keep_open) = SerialStream::pair().unwrap();
        let path = keep_open.name().unwrap();
        FakeDevice { port, path, _keep_open: keep_open }
    }

    /// Forward until the attached side goes away.
    async fn forward(&mut self, mut attached: DuplexStream) {
        let mut from_port = [0u8; 256];
        let mut from_attached = [0u8; 256];
        loop {
            tokio::select! {
                read = self.port.read(&mut from_port) => {
                    let count = read.unwrap();
                    if attached.write_all(&from_port[..count]).await.is_err() {
                        return;
                    }
                }
                read = attached.read(&mut from_attached) => match read.unwrap() {
                    0 => return,
                    count => self.port.write_all(&from_attached[..count]).await.unwrap(),
                },
            }
        }
    }
}

/// The app: attach to the device, and again whenever an attempt fails.
async fn attach(hub: &Arc<Hub>, mut device: FakeDevice) -> JoinHandle<FakeDevice> {
    let serving = hub.clone();
    let forwarding = tokio::spawn(async move {
        loop {
            let (hub_end, device_end) = tokio::io::duplex(PIPE_CAPACITY);
            let peer = Peer::Stream("device".into());
            let serve = tokio::spawn(serving.clone().serve(hub_end, peer));
            device.forward(device_end).await;
            // An error before the agent said hello is a failed attempt.
            if serve.await.unwrap().unwrap_err().to_string() == "closed by the hub" {
                return device;
            }
        }
    });
    wait_for_agent(hub).await;
    forwarding
}

#[tokio::test(flavor = "multi_thread")]
async fn over_a_serial_port() {
    let device = FakeDevice::plug_in();
    let agent = tokio::spawn(serial::run(
        SerialTarget::Path(device.path.clone()),
        Arc::new(|event| eprintln!("agent: {event:?}")),
    ));
    // The agent is up first and its handshake waits in the device.
    tokio::time::sleep(Duration::from_secs(1)).await;

    let hub = Hub::offline();
    let forwarding = attach(&hub, device).await;
    exercise(&hub).await;

    // The app disconnects and comes back while the device stays plugged in.
    hub.clients()[0].close();
    let device = forwarding.await.unwrap();
    assert!(!agent.is_finished());
    let forwarding = attach(&hub, device).await;
    let out = ok(&hub, "run_command", json!({"command": "echo back again"})).await;
    assert!(out.contains("back again"), "{out}");

    // Unplugging ends the agent.
    forwarding.abort();
    assert!(forwarding.await.unwrap_err().is_cancelled());
    tokio::time::timeout(Duration::from_secs(5), agent)
        .await
        .expect("agent kept running after the device was unplugged")
        .unwrap();
}

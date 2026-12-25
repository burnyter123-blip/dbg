//! The hub's side of the agent protocol, and the agent that is connected.

use crate::client::Client;
use anyhow::{Context, Result, bail};
use rdbg_proto::stall::StallReader;
use rdbg_proto::{AgentMsg, DEAD_AFTER_SECS, HubMsg, PROTOCOL_VERSION, secure};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::watch;

const INTRODUCTION_TIMEOUT: Duration = Duration::from_secs(10);

/// Told to the caller of a tool when there is no client.
const NO_AGENT: &str = "The rdbg agent is not running on the client, or not connected through \
    the USB device yet. Fire the start payload for the client's OS (list_payloads, \
    fire_payload) or start it from the device's drive by hand: `rdbg.exe`, on Linux \
    `sh rdbg.sh`.";

#[derive(Default)]
pub struct Hub {
    client: watch::Sender<Option<Arc<Client>>>,
}

/// Forgets the client when its session ends in any way.
struct Connected<'a>(&'a Hub, Arc<Client>);

impl Drop for Connected<'_> {
    fn drop(&mut self) {
        self.0.client.send_replace(None);
        self.1.fail_requests();
    }
}

impl Hub {
    /// Serve one agent over a byte stream until the link drops. Dropping the
    /// future closes the stream.
    pub async fn serve<S>(&self, mut stream: S) -> Result<()>
    where
        S: AsyncRead + AsyncWrite + Unpin + Send,
    {
        let session =
            tokio::time::timeout(INTRODUCTION_TIMEOUT, secure::handshake(&mut stream, false))
                .await
                .context("handshake timed out")??;
        let (from_agent, to_agent) = tokio::io::split(stream);
        let mut reader =
            session.reader(StallReader::new(from_agent, Duration::from_secs(DEAD_AFTER_SECS)));
        let mut writer = session.writer(to_agent);
        writer
            .send(&HubMsg::Hello {
                hostname: rdbg_proto::hostname(),
                version: PROTOCOL_VERSION,
            })
            .await?;
        let hello = tokio::time::timeout(INTRODUCTION_TIMEOUT, reader.recv::<AgentMsg>())
            .await
            .context("no hello from agent")??;
        let AgentMsg::Hello(info) = hello else {
            bail!("agent did not introduce itself");
        };
        let (client, messages) = Client::new(info, session.fingerprint.clone());
        self.client.send_replace(Some(client.clone()));
        let connected = Connected(self, client);
        connected.1.run(reader, writer, messages).await
    }

    /// The connected client, or what to do to get one.
    pub fn client(&self) -> Result<Arc<Client>, String> {
        self.client.borrow().clone().ok_or_else(|| NO_AGENT.to_string())
    }

    /// Wait until a client is connected.
    pub async fn connected(&self) -> Arc<Client> {
        let mut client = self.client.subscribe();
        let client = client.wait_for(Option::is_some).await.expect("the sender is in self");
        client.clone().expect("just checked")
    }
}

/// An agent over the kinds of byte streams there are: an in-process pipe, and a
/// pseudo terminal that stands in for the USB device's serial port.
#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use crate::agent_tools;
    use rdbg_agent::serial::{self, SerialTarget};
    use serde_json::{Value, json};
    use std::sync::Mutex;
    use tokio::io::{AsyncReadExt, AsyncWriteExt, DuplexStream};
    use tokio::task::{AbortHandle, JoinHandle};
    use tokio_serial::{SerialPort, SerialStream};

    /// Small on purpose: the real device can only buffer a few kilobytes.
    const PIPE_CAPACITY: usize = 512;

    async fn ok(hub: &Hub, tool: &str, args: Value) -> String {
        agent_tools::call(hub, tool, &args)
            .await
            .unwrap_or_else(|e| panic!("{tool} failed: {e}"))
    }

    fn spawn_serve(hub: &Arc<Hub>, stream: DuplexStream) -> JoinHandle<Result<()>> {
        let hub = hub.clone();
        tokio::spawn(async move { hub.serve(stream).await })
    }

    async fn wait_for_agent(hub: &Hub) {
        let connected = tokio::time::timeout(Duration::from_secs(30), hub.connected()).await;
        connected.expect("agent did not connect");
    }

    /// Commands, a shell session and files, through the tool functions.
    async fn exercise(hub: &Hub) {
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
        let hub = Arc::new(Hub::default());
        let (hub_end, agent_end) = tokio::io::duplex(PIPE_CAPACITY);
        let serving = spawn_serve(&hub, hub_end);
        let agent = tokio::spawn(async move {
            rdbg_agent::conn::serve(agent_end, "pipe".into(), &(Arc::new(|_| {}) as _)).await
        });
        wait_for_agent(&hub).await;
        let list = ok(&hub, "list_clients", json!({})).await;
        assert!(list.contains("Address: USB device"), "{list}");
        exercise(&hub).await;

        // The end of the session must reach the agent, which has no other way to
        // notice before its 20 s timeout.
        serving.abort();
        let ended = tokio::time::timeout(Duration::from_secs(5), async {
            assert!(serving.await.unwrap_err().is_cancelled());
            assert!(agent.await.unwrap().is_err());
        });
        ended.await.expect("link stayed open");
        assert!(hub.client().is_err());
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

    /// The app, attached to the device.
    struct Attached {
        /// Gives the device back once the session has been aborted.
        forwarding: JoinHandle<FakeDevice>,
        session: Arc<Mutex<Option<AbortHandle>>>,
    }

    impl Attached {
        /// Attach, and again whenever an attempt fails.
        async fn attach(hub: &Arc<Hub>, mut device: FakeDevice) -> Attached {
            let session: Arc<Mutex<Option<AbortHandle>>> = Arc::default();
            let (serving, newest) = (hub.clone(), session.clone());
            let forwarding = tokio::spawn(async move {
                loop {
                    let (hub_end, device_end) = tokio::io::duplex(PIPE_CAPACITY);
                    let serve = spawn_serve(&serving, hub_end);
                    *newest.lock().unwrap() = Some(serve.abort_handle());
                    device.forward(device_end).await;
                    if serve.await.is_err_and(|error| error.is_cancelled()) {
                        return device;
                    }
                }
            });
            wait_for_agent(hub).await;
            Attached { forwarding, session }
        }

        async fn detach(self) -> FakeDevice {
            self.session.lock().unwrap().take().unwrap().abort();
            self.forwarding.await.unwrap()
        }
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

        let hub = Arc::new(Hub::default());
        let attached = Attached::attach(&hub, device).await;
        exercise(&hub).await;

        // The app disconnects and comes back while the device stays plugged in.
        let device = attached.detach().await;
        assert!(!agent.is_finished());
        let attached = Attached::attach(&hub, device).await;
        let out = ok(&hub, "run_command", json!({"command": "echo back again"})).await;
        assert!(out.contains("back again"), "{out}");

        // Unplugging ends the agent.
        attached.forwarding.abort();
        assert!(attached.forwarding.await.unwrap_err().is_cancelled());
        tokio::time::timeout(Duration::from_secs(5), agent)
            .await
            .expect("agent kept running after the device was unplugged")
            .unwrap();
    }
}

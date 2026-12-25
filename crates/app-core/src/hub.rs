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

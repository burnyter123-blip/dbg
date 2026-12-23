//! Noise NN handshake and encrypted message framing.
//!
//! Wire format after the handshake: `u16 BE length | ciphertext`. Each
//! plaintext starts with one flag byte (1 = more fragments follow, 0 = last
//! fragment); the remaining bytes of all fragments form one postcard message.

use anyhow::{Context, Result, bail};
use serde::{Serialize, de::DeserializeOwned};
use snow::StatelessTransportState;
use std::sync::Arc;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

const NOISE_PARAMS: &str = "Noise_NN_25519_ChaChaPoly_BLAKE2s";
const PROLOGUE: &[u8] = b"rdbg/1";
const MAX_FRAME: usize = 65535;
const TAG_LEN: usize = 16;
/// Payload bytes per fragment (frame minus tag minus flag byte).
const FRAGMENT: usize = MAX_FRAME - TAG_LEN - 1;
/// Upper bound for one reassembled message.
const MAX_MESSAGE: usize = 16 * 1024 * 1024;

pub struct Handshake {
    noise: Arc<StatelessTransportState>,
    /// Short code derived from the handshake hash. It is identical on both
    /// ends unless someone sits in the middle of the connection.
    pub fingerprint: String,
}

impl Handshake {
    pub fn reader<R: AsyncRead + Unpin>(&self, r: R) -> FrameReader<R> {
        FrameReader {
            r,
            noise: self.noise.clone(),
            nonce: 0,
            buf: vec![0; MAX_FRAME],
        }
    }

    pub fn writer<W: AsyncWrite + Unpin>(&self, w: W) -> FrameWriter<W> {
        FrameWriter {
            w,
            noise: self.noise.clone(),
            nonce: 0,
        }
    }
}

/// Run the handshake. The agent (TCP client) is the initiator.
pub async fn handshake<S>(stream: &mut S, initiator: bool) -> Result<Handshake>
where
    S: AsyncRead + AsyncWrite + Unpin,
{
    let builder = snow::Builder::new(NOISE_PARAMS.parse()?).prologue(PROLOGUE)?;
    let mut hs = if initiator {
        builder.build_initiator()?
    } else {
        builder.build_responder()?
    };
    let mut buf = vec![0u8; MAX_FRAME];
    let mut scratch = vec![0u8; MAX_FRAME];
    let mut my_turn = initiator;
    while !hs.is_handshake_finished() {
        if my_turn {
            let n = hs.write_message(&[], &mut buf)?;
            stream.write_u16(n as u16).await?;
            stream.write_all(&buf[..n]).await?;
            stream.flush().await?;
        } else {
            let n = stream.read_u16().await.context("handshake read")? as usize;
            stream.read_exact(&mut buf[..n]).await.context("handshake read")?;
            hs.read_message(&buf[..n], &mut scratch)
                .context("not an rdbg peer")?;
        }
        my_turn = !my_turn;
    }
    let h = hs.get_handshake_hash();
    let fingerprint = format!("{:02X}{:02X}-{:02X}{:02X}", h[0], h[1], h[2], h[3]);
    Ok(Handshake {
        noise: Arc::new(hs.into_stateless_transport_mode()?),
        fingerprint,
    })
}

pub struct FrameReader<R> {
    r: R,
    noise: Arc<StatelessTransportState>,
    nonce: u64,
    buf: Vec<u8>,
}

impl<R: AsyncRead + Unpin> FrameReader<R> {
    /// Receive one message. Not cancellation safe: dropping the future in the
    /// middle of a read loses the connection's framing.
    pub async fn recv<T: DeserializeOwned>(&mut self) -> Result<T> {
        let mut msg = Vec::new();
        let mut plain = vec![0u8; MAX_FRAME];
        loop {
            let n = self.r.read_u16().await? as usize;
            self.r.read_exact(&mut self.buf[..n]).await?;
            let p = self
                .noise
                .read_message(self.nonce, &self.buf[..n], &mut plain)
                .context("decrypt")?;
            self.nonce += 1;
            if p == 0 {
                bail!("empty frame");
            }
            msg.extend_from_slice(&plain[1..p]);
            if msg.len() > MAX_MESSAGE {
                bail!("message too large");
            }
            if plain[0] == 0 {
                break;
            }
        }
        Ok(postcard::from_bytes(&msg)?)
    }
}

pub struct FrameWriter<W> {
    w: W,
    noise: Arc<StatelessTransportState>,
    nonce: u64,
}

impl<W: AsyncWrite + Unpin> FrameWriter<W> {
    pub async fn send<T: Serialize>(&mut self, msg: &T) -> Result<()> {
        let bytes = postcard::to_allocvec(msg)?;
        if bytes.len() > MAX_MESSAGE {
            bail!("message too large");
        }
        let mut out = Vec::with_capacity(bytes.len() + (bytes.len() / FRAGMENT + 1) * 19);
        let mut plain = Vec::with_capacity(FRAGMENT + 1);
        let mut cipher = vec![0u8; MAX_FRAME];
        let mut chunks = bytes.chunks(FRAGMENT).peekable();
        // An empty message still needs one (empty) fragment.
        let mut first = true;
        while first || chunks.peek().is_some() {
            first = false;
            let chunk = chunks.next().unwrap_or(&[]);
            plain.clear();
            plain.push(chunks.peek().is_some() as u8);
            plain.extend_from_slice(chunk);
            let n = self.noise.write_message(self.nonce, &plain, &mut cipher)?;
            self.nonce += 1;
            out.extend_from_slice(&(n as u16).to_be_bytes());
            out.extend_from_slice(&cipher[..n]);
        }
        self.w.write_all(&out).await?;
        self.w.flush().await?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{AgentMsg, HubMsg, Request};

    #[tokio::test]
    async fn handshake_and_frames() {
        let (mut a, mut b) = tokio::io::duplex(1 << 20);
        let (ha, hb) = tokio::join!(handshake(&mut a, true), handshake(&mut b, false));
        let (ha, hb) = (ha.unwrap(), hb.unwrap());
        assert_eq!(ha.fingerprint, hb.fingerprint);

        let (ar, aw) = tokio::io::split(a);
        let (br, bw) = tokio::io::split(b);
        let (mut ar, mut aw) = (ha.reader(ar), ha.writer(aw));
        let (mut br, mut bw) = (hb.reader(br), hb.writer(bw));

        // Small message.
        bw.send(&HubMsg::Ping(42)).await.unwrap();
        assert!(matches!(ar.recv::<HubMsg>().await.unwrap(), HubMsg::Ping(42)));

        // Message spanning several fragments, including an exact multiple.
        for size in [300_000usize, FRAGMENT * 2, 0] {
            let data: Vec<u8> = (0..size).map(|i| (i % 251) as u8).collect();
            bw.send(&HubMsg::Req {
                id: 1,
                body: Request::SessionWrite {
                    session: 3,
                    data: data.clone(),
                },
            })
            .await
            .unwrap();
            match ar.recv::<HubMsg>().await.unwrap() {
                HubMsg::Req {
                    body: Request::SessionWrite { data: d, .. },
                    ..
                } => assert_eq!(d, data),
                other => panic!("unexpected {other:?}"),
            }
        }

        aw.send(&AgentMsg::Pong(1)).await.unwrap();
        assert!(matches!(br.recv::<AgentMsg>().await.unwrap(), AgentMsg::Pong(1)));
    }

    #[tokio::test]
    async fn garbage_is_rejected() {
        let (mut a, mut b) = tokio::io::duplex(4096);
        tokio::spawn(async move {
            let _ = a.write_all(&[0, 5, 1, 2, 3, 4, 5]).await;
        });
        assert!(handshake(&mut b, false).await.is_err());
    }
}

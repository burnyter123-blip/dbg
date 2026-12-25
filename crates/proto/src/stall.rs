//! Dead-link detection by bytes instead of by messages.
//!
//! On a slow link one large message can take longer than [`DEAD_AFTER_SECS`].
//! The link is alive as long as parts of it keep arriving.
//!
//! [`DEAD_AFTER_SECS`]: crate::DEAD_AFTER_SECS

use std::io;
use std::pin::Pin;
use std::task::{Context, Poll};
use std::time::Duration;
use tokio::io::{AsyncRead, ReadBuf};
use tokio::time::{Instant, Sleep, sleep};

/// Fails a read with [`io::ErrorKind::TimedOut`] when no byte arrives for `limit`.
/// Only time spent waiting in a read counts.
pub struct StallReader<R> {
    inner: R,
    limit: Duration,
    deadline: Pin<Box<Sleep>>,
    waiting: bool,
}

impl<R> StallReader<R> {
    pub fn new(inner: R, limit: Duration) -> StallReader<R> {
        StallReader {
            inner,
            limit,
            deadline: Box::pin(sleep(limit)),
            waiting: false,
        }
    }
}

impl<R: AsyncRead + Unpin> AsyncRead for StallReader<R> {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        let this = &mut *self;
        if let Poll::Ready(result) = Pin::new(&mut this.inner).poll_read(cx, buf) {
            this.waiting = false;
            return Poll::Ready(result);
        }
        if !this.waiting {
            this.waiting = true;
            this.deadline.as_mut().reset(Instant::now() + this.limit);
        }
        match this.deadline.as_mut().poll(cx) {
            Poll::Ready(()) => Poll::Ready(Err(io::Error::new(
                io::ErrorKind::TimedOut,
                format!("nothing received for {} s", this.limit.as_secs()),
            ))),
            Poll::Pending => Poll::Pending,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt, duplex};

    #[tokio::test(start_paused = true)]
    async fn slow_bytes_are_alive_and_silence_is_not() {
        let (mut tx, rx) = duplex(64);
        let mut reader = StallReader::new(rx, Duration::from_secs(20));
        let writer = tokio::spawn(async move {
            for byte in 0..5u8 {
                sleep(Duration::from_secs(15)).await;
                tx.write_all(&[byte]).await.unwrap();
            }
            tx
        });
        let mut message = [0u8; 5];
        reader.read_exact(&mut message).await.unwrap();
        assert_eq!(message, [0, 1, 2, 3, 4]);

        let _open = writer.await.unwrap();
        // Time between reads does not count, only silence during one.
        sleep(Duration::from_secs(60)).await;
        let before = Instant::now();
        let error = reader.read_u8().await.unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::TimedOut);
        assert_eq!(before.elapsed().as_secs(), 20);
    }
}

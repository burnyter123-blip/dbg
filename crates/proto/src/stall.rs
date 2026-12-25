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

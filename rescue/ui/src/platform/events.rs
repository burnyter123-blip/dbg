use std::ffi::CString;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::linux::net::SocketAddrExt;
use std::os::unix::net::{SocketAddr, UnixDatagram};
use std::time::Duration;

pub struct Signals {
    file: OwnedFd,
}

impl Signals {
    pub fn take(signals: &[libc::c_int]) -> Signals {
        unsafe {
            let mut set = std::mem::zeroed();
            libc::sigemptyset(&mut set);
            for signal in signals {
                libc::sigaddset(&mut set, *signal);
            }
            libc::sigprocmask(libc::SIG_BLOCK, &set, std::ptr::null_mut());
            Signals {
                file: OwnedFd::from_raw_fd(libc::signalfd(-1, &set, libc::SFD_CLOEXEC | libc::SFD_NONBLOCK)),
            }
        }
    }

    pub fn descriptor(&self) -> RawFd {
        self.file.as_raw_fd()
    }

    pub fn next(&self) -> Option<libc::c_int> {
        let mut signal: libc::signalfd_siginfo = unsafe { std::mem::zeroed() };
        let size = size_of::<libc::signalfd_siginfo>();
        let length = unsafe { libc::read(self.descriptor(), (&raw mut signal).cast(), size) };
        (length == size as isize).then_some(signal.ssi_signo as libc::c_int)
    }
}

pub struct Netlink {
    socket: OwnedFd,
}

impl Netlink {
    pub const DEVICES: libc::c_int = libc::NETLINK_KOBJECT_UEVENT;
    pub const UDEV: u32 = 2;
    pub const NETWORK: libc::c_int = libc::NETLINK_ROUTE;
    pub const LINKS_ADDRESSES_ROUTES: u32 =
        (libc::RTMGRP_LINK | libc::RTMGRP_IPV4_IFADDR | libc::RTMGRP_IPV4_ROUTE) as u32;

    pub fn open(protocol: libc::c_int, groups: u32) -> Netlink {
        unsafe {
            let kind = libc::SOCK_RAW | libc::SOCK_CLOEXEC | libc::SOCK_NONBLOCK;
            let socket = OwnedFd::from_raw_fd(libc::socket(libc::AF_NETLINK, kind, protocol));
            let mut address: libc::sockaddr_nl = std::mem::zeroed();
            address.nl_family = libc::AF_NETLINK as libc::sa_family_t;
            address.nl_groups = groups;
            libc::bind(
                socket.as_raw_fd(),
                (&raw const address).cast(),
                size_of::<libc::sockaddr_nl>() as libc::socklen_t,
            );
            Netlink { socket }
        }
    }

    pub fn descriptor(&self) -> RawFd {
        self.socket.as_raw_fd()
    }

    pub fn next<'a>(&self, room: &'a mut [u8]) -> Option<&'a [u8]> {
        let length = unsafe { libc::read(self.descriptor(), room.as_mut_ptr().cast(), room.len()) };
        (length > 0).then(|| &room[..length as usize])
    }
}

pub fn wait(descriptors: impl Iterator<Item = RawFd>, time: Duration) {
    let mut sources: Vec<libc::pollfd> = descriptors
        .map(|fd| libc::pollfd {
            fd,
            events: libc::POLLIN,
            revents: 0,
        })
        .collect();
    unsafe {
        libc::poll(
            sources.as_mut_ptr(),
            sources.len() as libc::nfds_t,
            time.as_millis() as libc::c_int,
        )
    };
}

pub fn tell_systemd(words: &str) {
    let Ok(path) = std::env::var("NOTIFY_SOCKET") else {
        return;
    };
    let address = match path.strip_prefix('@') {
        Some(name) => SocketAddr::from_abstract_name(name),
        None => SocketAddr::from_pathname(&path),
    };
    if let (Ok(address), Ok(socket)) = (address, UnixDatagram::unbound()) {
        let _ = socket.send_to_addr(words.as_bytes(), &address);
    }
}

pub fn size_in(directory: RawFd, path: &str) -> Option<u64> {
    let path = CString::new(path).unwrap();
    let mut status: libc::stat = unsafe { std::mem::zeroed() };
    let found = unsafe { libc::fstatat(directory, path.as_ptr(), &mut status, 0) == 0 };
    found.then_some(status.st_size as u64)
}

use std::ffi::c_char;

#[cfg(target_os = "linux")]
mod port {
    use std::ffi::c_char;
    use std::mem::MaybeUninit;

    const WRITE_TIME_MS: i32 = 3000;

    fn failed() -> i32 {
        -std::io::Error::last_os_error().raw_os_error().unwrap_or(libc::EIO)
    }

    pub unsafe fn open(path: *const c_char) -> i32 {
        let port = unsafe { libc::open(path, libc::O_RDWR | libc::O_NOCTTY | libc::O_NONBLOCK | libc::O_CLOEXEC) };
        if port < 0 {
            return failed();
        }
        let mut settings = MaybeUninit::<libc::termios>::uninit();
        let is_set = unsafe {
            libc::ioctl(port, libc::TIOCEXCL) == 0
                && libc::tcgetattr(port, settings.as_mut_ptr()) == 0
                && {
                    let settings = settings.assume_init_mut();
                    libc::cfmakeraw(settings);
                    settings.c_cflag |= libc::CLOCAL | libc::CREAD;
                    libc::cfsetspeed(settings, libc::B115200);
                    libc::tcsetattr(port, libc::TCSANOW, settings) == 0
                }
                && libc::tcflush(port, libc::TCIOFLUSH) == 0
        };
        if !is_set {
            let problem = failed();
            unsafe { libc::close(port) };
            return problem;
        }
        port
    }

    pub unsafe fn read(port: i32, into: *mut u8, capacity: usize) -> isize {
        let count = unsafe { libc::read(port, into.cast(), capacity) };
        if count > 0 {
            return count;
        }
        let problem = std::io::Error::last_os_error().raw_os_error();
        if count < 0 && matches!(problem, Some(libc::EAGAIN) | Some(libc::EINTR)) {
            return 0;
        }
        -1
    }

    pub unsafe fn write(port: i32, data: *const u8, length: usize) -> isize {
        let mut sent = 0;
        while sent < length {
            let count = unsafe { libc::write(port, data.add(sent).cast(), length - sent) };
            if count > 0 {
                sent += count as usize;
                continue;
            }
            let problem = std::io::Error::last_os_error().raw_os_error();
            if !matches!(problem, Some(libc::EAGAIN) | Some(libc::EINTR)) {
                return -1;
            }
            let mut waiting = libc::pollfd { fd: port, events: libc::POLLOUT, revents: 0 };
            if unsafe { libc::poll(&mut waiting, 1, WRITE_TIME_MS) } <= 0 {
                return -1;
            }
        }
        sent as isize
    }

    pub unsafe fn close(port: i32) {
        unsafe { libc::close(port) };
    }
}

#[cfg(not(target_os = "linux"))]
mod port {
    use std::ffi::c_char;

    pub unsafe fn open(_: *const c_char) -> i32 {
        -1
    }

    pub unsafe fn read(_: i32, _: *mut u8, _: usize) -> isize {
        -1
    }

    pub unsafe fn write(_: i32, _: *const u8, _: usize) -> isize {
        -1
    }

    pub unsafe fn close(_: i32) {}
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_serial_open(path: *const c_char) -> i32 {
    unsafe { port::open(path) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_serial_read(port: i32, into: *mut u8, capacity: usize) -> isize {
    unsafe { port::read(port, into, capacity) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_serial_write(port: i32, data: *const u8, length: usize) -> isize {
    unsafe { port::write(port, data, length) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn rdbg_serial_close(port: i32) {
    unsafe { port::close(port) }
}

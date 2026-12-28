use std::io::{Error, Result};
use std::os::fd::RawFd;
use std::ptr::null_mut;

pub struct Mapping {
    pub address: *const u8,
    pub length: usize,
}

impl Mapping {
    pub fn new(file: RawFd, length: usize) -> Result<Self> {
        let address = unsafe { libc::mmap(null_mut(), length, libc::PROT_READ, libc::MAP_SHARED, file, 0) };
        if address == libc::MAP_FAILED {
            return Err(Error::last_os_error());
        }
        Ok(Self { address: address.cast(), length })
    }
}

impl Drop for Mapping {
    fn drop(&mut self) {
        unsafe { libc::munmap(self.address.cast_mut().cast(), self.length) };
    }
}

pub fn is_elevated() -> bool {
    unsafe { libc::geteuid() == 0 }
}

pub(crate) fn kill_tree(pid: u32) {
    unsafe { libc::kill(-(pid as i32), libc::SIGKILL) };
}

//! Shares the screen of a Wayland desktop with the rdbg agent, after the
//! person at the PC has agreed in the desktop's own permission dialog. With
//! `--root` it reads all screens from the kernel instead.
//!
//! The agent is a static binary and cannot load the PipeWire library, so it
//! starts this program and talks to it over stdin and stdout, see `protocol`.

#[cfg(target_os = "linux")]
mod card;
#[cfg(target_os = "linux")]
mod desktop;
#[cfg(target_os = "linux")]
mod events;
#[cfg(target_os = "linux")]
mod geometry;
#[cfg(target_os = "linux")]
mod gpu;
#[cfg(target_os = "linux")]
mod helper;
#[cfg(target_os = "linux")]
mod pipewire;
#[cfg(target_os = "linux")]
mod pod;
#[cfg(target_os = "linux")]
mod portal;
#[cfg(target_os = "linux")]
mod protocol;
#[cfg(target_os = "linux")]
mod root;
#[cfg(target_os = "linux")]
mod screen;
#[cfg(target_os = "linux")]
mod software;

#[cfg(target_os = "linux")]
fn main() -> std::process::ExitCode {
    helper::main()
}

#[cfg(not(target_os = "linux"))]
fn main() {
    panic!("rdbg-wayland only runs on Linux");
}

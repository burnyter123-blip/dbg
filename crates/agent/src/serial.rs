//! Serial transport: reach the hub through the USB device's CDC port.

use crate::{Kind, UiEvent, UiSink, conn};
use anyhow::{Context, Result, bail};
use std::time::Duration;
use tokio_serial::{SerialPortBuilderExt, SerialPortType, SerialStream};

const ESPRESSIF_VENDOR_ID: u16 = 0x303a;
/// The debug port built into the ESP32-S3 itself. Development boards show it;
/// the device's own firmware does not.
const USB_JTAG_SERIAL_PRODUCT_ID: u16 = 0x1001;
/// USB CDC ignores the baud rate, but opening a port requires one.
const BAUD_RATE: u32 = 115_200;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SerialTarget {
    /// Find the device by its USB vendor and product id.
    Detect,
    /// "/dev/ttyACM0", "COM3", or a pseudo terminal.
    Path(String),
}

/// Serve the hub over the serial port, reconnecting when the link drops.
/// Returns once a port that was in use is gone: the device was unplugged.
pub async fn run(target: SerialTarget, ui: UiSink) {
    let mut opened: Option<String> = None;
    let mut waiting = false;
    loop {
        let path = match &opened {
            Some(path) if is_present(path) => path.clone(),
            Some(path) => {
                ui(UiEvent::Log(Kind::Note, format!("{path} was unplugged")));
                return;
            }
            None => {
                ui(UiEvent::Searching);
                match &target {
                    SerialTarget::Path(path) => path.clone(),
                    SerialTarget::Detect => wait_for_device(&ui).await,
                }
            }
        };
        if !waiting {
            ui(UiEvent::Connecting(path.clone()));
        }
        let result = match open(&path) {
            Ok(stream) => {
                opened = Some(path.clone());
                conn::serve(stream, path, &ui).await
            }
            Err(e) => Err(e),
        };
        // Nobody has connected to the device yet, which is no problem.
        waiting = result.as_ref().is_err_and(|e| e.is::<conn::NoHandshake>());
        if !waiting {
            let reason = match result {
                Ok(()) => "connection closed".to_string(),
                Err(e) => format!("{e:#}"),
            };
            ui(UiEvent::Disconnected(reason));
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

fn open(path: &str) -> Result<SerialStream> {
    #[cfg_attr(unix, expect(unused_mut))]
    let mut port = tokio_serial::new(path, BAUD_RATE)
        .open_native_async()
        .with_context(|| format!("cannot open {path}"))?;
    // DTR tells the device that the agent is there. Linux raises it by itself.
    // `dtr_on_open` is no help: on Windows the port is opened twice, and the
    // second time drops DTR again.
    #[cfg(windows)]
    tokio_serial::SerialPort::write_data_terminal_ready(&mut port, true)
        .with_context(|| format!("cannot signal the device on {path}"))?;
    Ok(port)
}

async fn wait_for_device(ui: &UiSink) -> String {
    let mut reported = String::new();
    loop {
        match detect() {
            Ok(Some(path)) => return path,
            Ok(None) => {}
            Err(e) => {
                let problem = format!("{e:#}");
                if problem != reported {
                    ui(UiEvent::Log(Kind::Problem, problem.clone()));
                    reported = problem;
                }
            }
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
}

fn detect() -> Result<Option<String>> {
    let ports = tokio_serial::available_ports().context("cannot list serial ports")?;
    let mut candidates: Vec<String> = ports
        .into_iter()
        .filter(|port| is_device(&port.port_type))
        .map(|port| port.port_name)
        .collect();
    if candidates.len() > 1 {
        bail!(
            "several matching serial ports ({}); choose one with --serial PATH",
            candidates.join(", ")
        );
    }
    Ok(candidates.pop())
}

fn is_device(port_type: &SerialPortType) -> bool {
    matches!(port_type, SerialPortType::UsbPort(usb)
        if usb.vid == ESPRESSIF_VENDOR_ID && usb.pid != USB_JTAG_SERIAL_PRODUCT_ID)
}

#[cfg(unix)]
fn is_present(path: &str) -> bool {
    std::path::Path::new(path).exists()
}

#[cfg(windows)]
fn is_present(path: &str) -> bool {
    tokio_serial::available_ports().map_or(true, |ports| {
        ports.iter().any(|port| port.port_name.eq_ignore_ascii_case(path))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio_serial::UsbPortInfo;

    fn usb(vid: u16, pid: u16) -> SerialPortType {
        SerialPortType::UsbPort(UsbPortInfo {
            vid,
            pid,
            serial_number: None,
            manufacturer: None,
            product: None,
        })
    }

    #[test]
    fn device_is_recognised_by_usb_id() {
        assert!(is_device(&usb(0x303a, 0x4001)));
        assert!(!is_device(&usb(0x303a, 0x1001)));
        assert!(!is_device(&usb(0x1a86, 0x7523)));
        assert!(!is_device(&SerialPortType::PciPort));
    }
}

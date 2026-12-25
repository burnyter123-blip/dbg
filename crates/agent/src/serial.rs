use crate::{Kind, UiEvent, UiSink, conn};
use anyhow::{Context, Result, bail};
use std::time::Duration;
use tokio_serial::{SerialPortBuilderExt, SerialPortType, SerialStream};

const ESPRESSIF_VENDOR_ID: u16 = 0x303a;
const USB_JTAG_SERIAL_PRODUCT_ID: u16 = 0x1001;
const BAUD_RATE: u32 = 115_200;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SerialTarget {
    Detect,
    Path(String),
}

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

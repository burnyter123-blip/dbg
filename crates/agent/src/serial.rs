use crate::{Kind, UiEvent, UiSink, conn};
use anyhow::{Context, Result, bail};
use std::fmt;
use std::net::{Ipv4Addr, SocketAddrV4, UdpSocket};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;
use tokio::net::TcpStream;
use tokio_serial::{SerialPortBuilderExt, SerialPortType, SerialStream};

const ESPRESSIF_VENDOR_ID: u16 = 0x303a;
const USB_JTAG_SERIAL_PRODUCT_ID: u16 = 0x1001;
const BAUD_RATE: u32 = 115_200;
const NETWORK_DEVICE: SocketAddrV4 = SocketAddrV4::new(Ipv4Addr::new(10, 87, 162, 1), 4007);
const NETWORK_PATIENCE: Duration = Duration::from_secs(3);
const MOVE_PATIENCE_HALF_SECONDS: u32 = 24;
const BUSY_PATIENCE_TRIES: u32 = 5;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SerialTarget {
    Detect,
    Path(String),
}

#[derive(Clone)]
enum Place {
    Serial(String),
    Network,
}

impl Place {
    fn is_present(&self) -> bool {
        match self {
            Place::Serial(path) => is_present(path),
            Place::Network => is_on_network(),
        }
    }
}

impl fmt::Display for Place {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Place::Serial(path) => f.write_str(path),
            Place::Network => f.write_str("its network"),
        }
    }
}

pub async fn run(target: SerialTarget, ui: UiSink) {
    let mut opened: Option<Place> = None;
    let mut waiting = false;
    loop {
        let place = match &opened {
            Some(place) if place.is_present() => place.clone(),
            Some(place) => match moved(&target).await {
                Some(other) => other,
                None => {
                    ui(UiEvent::Log(Kind::Note, format!("{place} was unplugged")));
                    return;
                }
            },
            None => {
                ui(UiEvent::Searching);
                match &target {
                    SerialTarget::Path(path) => Place::Serial(path.clone()),
                    SerialTarget::Detect => wait_for_device(&ui).await,
                }
            }
        };
        if !waiting {
            ui(UiEvent::Connecting(place.to_string()));
        }
        let result = serve(&place, &mut opened, &ui).await;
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

async fn serve(place: &Place, opened: &mut Option<Place>, ui: &UiSink) -> Result<()> {
    match place {
        Place::Serial(path) => {
            let stream = open(path)?;
            *opened = Some(place.clone());
            conn::serve(stream, place.to_string(), ui).await
        }
        Place::Network => {
            let stream = tokio::time::timeout(NETWORK_PATIENCE, TcpStream::connect(NETWORK_DEVICE))
                .await
                .context("the device does not answer on its network")?
                .context("cannot reach the device on its network")?;
            stream.set_nodelay(true)?;
            *opened = Some(place.clone());
            tokio::select! {
                result = conn::serve(stream, place.to_string(), ui) => result,
                () = left_network() => bail!("the network of the device is gone"),
            }
        }
    }
}

fn find() -> Result<Option<Place>> {
    let network = || is_on_network().then_some(Place::Network);
    Ok(detect()?.map(Place::Serial).or_else(network))
}

async fn moved(target: &SerialTarget) -> Option<Place> {
    for _ in 0..MOVE_PATIENCE_HALF_SECONDS {
        if *target != SerialTarget::Detect {
            break;
        }
        if let Ok(Some(place)) = find() {
            return Some(place);
        }
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    None
}

fn is_on_network() -> bool {
    let near = |own: Ipv4Addr| own.octets()[..3] == NETWORK_DEVICE.ip().octets()[..3];
    UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))
        .and_then(|socket| socket.connect(NETWORK_DEVICE).and_then(|()| socket.local_addr()))
        .is_ok_and(|own| matches!(own, std::net::SocketAddr::V4(own) if near(*own.ip())))
}

async fn left_network() {
    while is_on_network() {
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

fn open(path: &str) -> Result<SerialStream> {
    #[cfg_attr(unix, expect(unused_mut))]
    let mut port = tokio_serial::new(path, BAUD_RATE)
        .open_native_async()
        .map_err(|problem| {
            if problem.description.contains("exclusive lock") {
                anyhow::anyhow!("{}", busy(path))
            } else {
                anyhow::Error::new(problem).context(format!("cannot open {path}"))
            }
        })?;
    #[cfg(windows)]
    tokio_serial::SerialPort::write_data_terminal_ready(&mut port, true)
        .with_context(|| format!("cannot signal the device on {path}"))?;
    Ok(port)
}

fn busy(path: &str) -> String {
    static TRIES: AtomicU32 = AtomicU32::new(0);
    let holders = holders(path);
    if holders.is_empty() {
        return format!("another program on this PC has {path} open; close it first");
    }
    let names: Vec<&str> = holders.iter().map(|(_, name)| name.as_str()).collect();
    let names = names.join(", ");
    if TRIES.fetch_add(1, Ordering::Relaxed) < BUSY_PATIENCE_TRIES {
        return format!("{names} has {path} open, the port of the dongle; waiting for it to let go");
    }
    TRIES.store(0, Ordering::Relaxed);
    #[cfg(target_os = "linux")]
    for (process, _) in &holders {
        unsafe { libc::kill(*process, libc::SIGTERM) };
    }
    format!("asked {names} to end, because it kept {path} open, the port of the dongle")
}

#[cfg(target_os = "linux")]
fn holders(path: &str) -> Vec<(i32, String)> {
    let own = std::process::id() as i32;
    let has_open = |process: i32| {
        std::fs::read_dir(format!("/proc/{process}/fd")).is_ok_and(|files| {
            files.flatten().any(|file| std::fs::read_link(file.path()).is_ok_and(|to| to.as_os_str() == path))
        })
    };
    let name = |process: i32| {
        std::fs::read_to_string(format!("/proc/{process}/comm"))
            .map_or_else(|_| process.to_string(), |name| name.trim().to_string())
    };
    std::fs::read_dir("/proc")
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| entry.file_name().to_str()?.parse().ok())
        .filter(|process| *process != own && *process > 1 && has_open(*process))
        .map(|process| (process, name(process)))
        .collect()
}

#[cfg(not(target_os = "linux"))]
fn holders(_path: &str) -> Vec<(i32, String)> {
    Vec::new()
}

async fn wait_for_device(ui: &UiSink) -> Place {
    let mut reported = String::new();
    loop {
        match find() {
            Ok(Some(place)) => return place,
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

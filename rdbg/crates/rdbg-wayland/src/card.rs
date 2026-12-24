//! What a graphics card shows right now, as the kernel knows it. Only root may
//! read the pictures of other programs.

use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::os::fd::{AsFd, BorrowedFd, OwnedFd};
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use drm::control::{Device as _, GetPlanarFramebufferError, PlaneType, connector, crtc, framebuffer, plane};
use drm::{ClientCapability, Device as _};

use crate::geometry::{PlaneRotation, Rectangle};

struct Node(File);

impl AsFd for Node {
    fn as_fd(&self) -> BorrowedFd<'_> {
        self.0.as_fd()
    }
}

impl drm::Device for Node {}
impl drm::control::Device for Node {}

pub struct Card {
    node: Node,
    pub path: PathBuf,
}

/// A monitor that is switched on.
#[derive(Clone, Debug, PartialEq)]
pub struct Monitor {
    /// The name that compositors use too, such as `DP-1`.
    pub name: String,
    pub size: (u32, u32),
    crtc: crtc::Handle,
}

pub struct ImagePlane {
    pub memory: OwnedFd,
    pub offset: u32,
    pub pitch: u32,
}

pub struct Image {
    pub format: u32,
    pub modifier: Option<u64>,
    pub size: (u32, u32),
    pub planes: Vec<ImagePlane>,
}

/// An image on a monitor: the desktop, a video or the mouse cursor.
pub struct Layer {
    pub image: Image,
    /// The shown part of the image, in pixels.
    pub source: Rectangle,
    pub place: Rectangle,
    pub rotation: PlaneRotation,
}

pub fn cards() -> Result<Vec<Card>> {
    let mut paths: Vec<PathBuf> = std::fs::read_dir("/dev/dri")
        .context("this PC has no graphics driver that shows its screens (/dev/dri)")?
        .filter_map(|entry| Some(entry.ok()?.path()))
        .filter(|path| path.file_name().is_some_and(|name| name.to_string_lossy().starts_with("card")))
        .collect();
    paths.sort();
    paths.iter().map(|path| Card::open(path)).collect()
}

impl Card {
    fn open(path: &Path) -> Result<Self> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .open(path)
            .with_context(|| format!("opening {}", path.display()))?;
        let node = Node(file);
        // Whoever opens a card first gets control over it. That belongs to the
        // desktop; it fails if this program does not have it.
        let _ = node.release_master_lock();
        Ok(Self { node, path: path.to_owned() })
    }

    /// Empty for a card without outputs, such as the second one of a laptop.
    pub fn monitors(&self) -> Result<Vec<Monitor>> {
        let Ok(resources) = self.node.resource_handles() else {
            return Ok(Vec::new());
        };
        // Without these the kernel hides the cursor and the places of planes.
        for capability in [ClientCapability::UniversalPlanes, ClientCapability::Atomic] {
            self.node
                .set_client_capability(capability, true)
                .context("the graphics driver of this PC is too old to read the screen")?;
        }
        let mut monitors = Vec::new();
        for &handle in resources.connectors() {
            if let Some(monitor) = self.monitor(handle)? {
                monitors.push(monitor);
            }
        }
        Ok(monitors)
    }

    fn monitor(&self, handle: connector::Handle) -> Result<Option<Monitor>> {
        let connector = self.node.get_connector(handle, false).context("reading a monitor")?;
        let crtc = self
            .properties(handle)?
            .get("CRTC_ID")
            .and_then(|&id| drm::control::from_u32::<crtc::Handle>(id as u32));
        let Some(crtc) = crtc else {
            return Ok(None);
        };
        Ok(self.mode_size(crtc)?.map(|size| Monitor {
            name: format!("{}-{}", connector.interface().as_str(), connector.interface_id()),
            size,
            crtc,
        }))
    }

    fn mode_size(&self, crtc: crtc::Handle) -> Result<Option<(u32, u32)>> {
        let mode = self.node.get_crtc(crtc).context("reading a monitor")?.mode();
        Ok(mode.map(|mode| (mode.size().0.into(), mode.size().1.into())))
    }

    fn properties<T: drm::control::ResourceHandle>(&self, handle: T) -> Result<HashMap<String, u64>> {
        let set = self.node.get_properties(handle).context("reading the graphics card")?;
        set.iter()
            .map(|(&property, &value)| {
                let info = self.node.get_property(property)?;
                Ok((info.name().to_string_lossy().into_owned(), value))
            })
            .collect()
    }

    /// From the bottom to the top. Empty while the monitor is asleep.
    pub fn layers(&self, monitor: &Monitor) -> Result<Vec<Layer>> {
        let mut layers = Vec::new();
        for handle in self.node.plane_handles().context("reading the graphics card")? {
            let plane = self.node.get_plane(handle).context("reading the graphics card")?;
            if plane.crtc() != Some(monitor.crtc) {
                continue;
            }
            // The desktop may replace the image right now.
            let Some(image) = plane.framebuffer().and_then(|image| self.image(image).transpose()) else {
                continue;
            };
            layers.push(self.layer(handle, image?)?);
        }
        layers.sort_by_key(|(height, _)| *height);
        Ok(layers.into_iter().map(|(_, layer)| layer).collect())
    }

    fn layer(&self, handle: plane::Handle, image: Image) -> Result<((u64, u64), Layer)> {
        let properties = self.properties(handle)?;
        let value = |name: &str| properties.get(name).copied().unwrap_or(0);
        // Source places have 16 bits after the point, others may be negative.
        let fraction = |name: &str| value(name) as f64 / 65536.0;
        let kind = match value("type") {
            kind if kind == PlaneType::Primary as u64 => 0,
            kind if kind == PlaneType::Overlay as u64 => 1,
            _ => 2,
        };
        let layer = Layer {
            image,
            source: Rectangle {
                x: fraction("SRC_X"),
                y: fraction("SRC_Y"),
                width: fraction("SRC_W"),
                height: fraction("SRC_H"),
            },
            place: Rectangle {
                x: value("CRTC_X") as i64 as f64,
                y: value("CRTC_Y") as i64 as f64,
                width: value("CRTC_W") as f64,
                height: value("CRTC_H") as f64,
            },
            rotation: properties.get("rotation").map_or(PlaneRotation::NONE, |&bits| PlaneRotation(bits)),
        };
        Ok(((properties.get("zpos").copied().unwrap_or(kind), kind), layer))
    }

    /// None if the image does not exist any more.
    fn image(&self, handle: framebuffer::Handle) -> Result<Option<Image>> {
        let info = match self.node.get_planar_framebuffer(handle) {
            Err(GetPlanarFramebufferError::Io(error)) if error.raw_os_error() == Some(libc::ENOENT) => {
                return Ok(None);
            }
            info => info.context("the graphics driver does not let this program read the screen")?,
        };
        let mut owned = Vec::new();
        let mut planes = Vec::new();
        for ((buffer, offset), pitch) in info.buffers().into_iter().zip(info.offsets()).zip(info.pitches()) {
            let Some(buffer) = buffer else {
                continue;
            };
            if !owned.contains(&buffer) {
                owned.push(buffer);
            }
            planes.push(
                self.node
                    .buffer_to_prime_fd(buffer, (libc::O_CLOEXEC | libc::O_RDONLY) as u32)
                    .map(|memory| ImagePlane { memory, offset, pitch }),
            );
        }
        for buffer in owned {
            self.node.close_buffer(buffer).context("releasing a picture of the screen")?;
        }
        let planes: std::io::Result<Vec<_>> = planes.into_iter().collect();
        Ok(Some(Image {
            format: info.pixel_format() as u32,
            modifier: info.modifier().map(u64::from),
            size: info.size(),
            planes: planes.context("the graphics driver does not share the screen")?,
        }))
    }
}

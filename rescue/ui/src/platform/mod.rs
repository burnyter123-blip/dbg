pub mod console;
pub mod events;
pub mod framebuffer;
pub mod keys;
pub mod picture;
pub mod pointer;

use picture::Picture;
use slint::PhysicalSize;
use slint::fontique_012::{fontique, set_shared_collection};
use slint::platform::software_renderer::{MinimalSoftwareWindow, RepaintBufferType};
use slint::platform::{Platform, PlatformError, WindowAdapter, WindowEvent};
use std::rc::Rc;
use std::time::{Duration, Instant};

struct InMemory {
    window: Rc<MinimalSoftwareWindow>,
    started: Instant,
}

impl Platform for InMemory {
    fn create_window_adapter(&self) -> Result<Rc<dyn WindowAdapter>, PlatformError> {
        Ok(self.window.clone())
    }

    fn duration_since_start(&self) -> Duration {
        self.started.elapsed()
    }
}

pub struct Window {
    window: Rc<MinimalSoftwareWindow>,
}

impl Window {
    pub fn open() -> Window {
        let fonts = fontique::Collection::new(fontique::CollectionOptions {
            shared: false,
            system_fonts: false,
        });
        set_shared_collection(fonts).unwrap();
        let window = MinimalSoftwareWindow::new(RepaintBufferType::ReusedBuffer);
        slint::platform::set_platform(Box::new(InMemory {
            window: window.clone(),
            started: Instant::now(),
        }))
        .unwrap();
        Window { window }
    }

    pub fn resize(&self, width: usize, height: usize, scale: usize) {
        self.window.dispatch_event(WindowEvent::ScaleFactorChanged {
            scale_factor: scale as f32,
        });
        self.window.set_size(PhysicalSize::new(width as u32, height as u32));
    }

    pub fn draw(&self, picture: &mut Picture) -> bool {
        slint::platform::update_timers_and_animations();
        self.window.draw_if_needed(|renderer| {
            renderer.render(&mut picture.pixels, picture.width);
        })
    }
}

pub fn scale_of(height: usize) -> usize {
    if height >= 1300 { 2 } else { 1 }
}

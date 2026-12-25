use crate::platform::Window;
use crate::platform::picture::Picture;
use crate::{Loading, SplashWindow, loading};
use slint::ComponentHandle;
use std::io::{BufWriter, Write};
use std::path::Path;

const MODES: [(usize, usize); 6] = [
    (1920, 1080),
    (1280, 1024),
    (1280, 800),
    (1280, 720),
    (1024, 768),
    (800, 600),
];
pub const STEPS: [f32; 3] = [0.0, 11.0, 20.0];

pub fn write(directory: &Path) -> std::io::Result<()> {
    let window = Window::open();
    let splash = SplashWindow::new().unwrap();
    splash.set_with_hint(false);
    splash.show().unwrap();
    for (width, height) in MODES {
        window.resize(width, height, 1);
        loading::set_logo(&splash, 1);
        let mut picture = Picture::new(width, height);
        splash.set_with_bar(false);
        window.draw(&mut picture);
        write_ppm(&picture, &directory.join(format!("{width}x{height}-menu.ppm")))?;
        splash.set_with_bar(true);
        for (step, percent) in STEPS.iter().enumerate() {
            splash.global::<Loading>().set_percent(*percent);
            window.draw(&mut picture);
            write_ppm(&picture, &directory.join(format!("{width}x{height}-{step}.ppm")))?;
        }
    }
    Ok(())
}

fn write_ppm(picture: &Picture, path: &Path) -> std::io::Result<()> {
    let mut file = BufWriter::new(std::fs::File::create(path)?);
    write!(file, "P6\n{} {}\n255\n", picture.width, picture.height)?;
    for pixel in &picture.pixels {
        file.write_all(&[pixel.red(), pixel.green(), pixel.blue()])?;
    }
    file.flush()
}

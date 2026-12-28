use std::collections::HashMap;
use std::fmt::Write;
use std::path::{Path, PathBuf};

const LOGO: &str = "logo.png";
const LOGO_WIDTHS: [u32; 2] = [230, 92];
const SCALES: [u32; 2] = [1, 2];

fn main() {
    let out = PathBuf::from(std::env::var_os("OUT_DIR").unwrap());
    write_logos(&out);
    let libraries = HashMap::from([("lucide".to_string(), PathBuf::from(lucide_slint::lib()))]);
    let config = slint_build::CompilerConfiguration::new()
        .with_library_paths(libraries)
        .embed_resources(slint_build::EmbedResourcesKind::EmbedFiles);
    slint_build::compile_with_config("ui/main.slint", config).unwrap();
}

fn write_logos(out: &Path) {
    println!("cargo::rerun-if-changed={LOGO}");
    let picture = image::open(LOGO).unwrap().to_rgba8();
    let alpha = image::GrayImage::from_fn(picture.width(), picture.height(), |x, y| {
        image::Luma([picture.get_pixel(x, y).0[3]])
    });
    let inked = alpha.enumerate_pixels().filter(|(_, _, pixel)| pixel.0[0] > 0);
    let (left, top, right, bottom) = inked.fold((u32::MAX, u32::MAX, 0, 0), |(left, top, right, bottom), (x, y, _)| {
        (left.min(x), top.min(y), right.max(x + 1), bottom.max(y + 1))
    });
    let cropped = image::imageops::crop_imm(&alpha, left, top, right - left, bottom - top).to_image();
    let mut code = "type Logo = (u32, u32, &'static [u8]);\n".to_string();
    for layout_width in LOGO_WIDTHS {
        writeln!(code, "const LOGO_{layout_width}: [Logo; {}] = [", SCALES.len()).unwrap();
        for scale in SCALES {
            let width = layout_width * scale;
            let height = (cropped.height() as f64 * width as f64 / cropped.width() as f64).round() as u32;
            let name = format!("logo-{layout_width}-{scale}.alpha");
            let resized = image::imageops::resize(&cropped, width, height, image::imageops::FilterType::Lanczos3);
            std::fs::write(out.join(&name), resized.as_raw()).unwrap();
            writeln!(code, "({width}, {height}, include_bytes!(concat!(env!(\"OUT_DIR\"), \"/{name}\"))),").unwrap();
        }
        writeln!(code, "];").unwrap();
    }
    std::fs::write(out.join("logos.rs"), code).unwrap();
}

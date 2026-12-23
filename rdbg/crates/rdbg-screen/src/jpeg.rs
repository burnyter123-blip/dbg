//! JPEG images with and without their headers.

use jpeg_encoder::{ColorType, Encoder, EncodingError, SamplingFactor};
use zune_jpeg::JpegDecoder;
use zune_jpeg::zune_core::bytestream::ZCursor;
use zune_jpeg::zune_core::colorspace::ColorSpace;
use zune_jpeg::zune_core::options::DecoderOptions;

fn encode_with(
    rgb: &[u8],
    width: usize,
    height: usize,
    quality: u8,
    halved_colour: bool,
) -> Result<Vec<u8>, EncodingError> {
    let mut out = Vec::new();
    let mut encoder = Encoder::new(&mut out, quality);
    encoder.set_sampling_factor(if halved_colour {
        SamplingFactor::F_2_2
    } else {
        SamplingFactor::F_1_1
    });
    encoder.encode(rgb, width as u16, height as u16, ColorType::Rgb)?;
    Ok(out)
}

/// A complete JPEG file.
pub fn encode(rgb: &[u8], width: usize, height: usize, quality: u8) -> Result<Vec<u8>, String> {
    encode_with(rgb, width, height, quality, true).map_err(|e| format!("cannot encode the picture: {e}"))
}

/// Where the compressed pixels start: after the "start of scan" segment.
fn header_length(jpeg: &[u8]) -> usize {
    let mut at = 2;
    loop {
        let marker = jpeg[at + 1];
        at += 2 + usize::from(u16::from_be_bytes([jpeg[at + 2], jpeg[at + 3]]));
        if marker == 0xda {
            return at;
        }
    }
}

/// Only the compressed pixels.
pub fn encode_bare(
    rgb: &[u8],
    width: usize,
    height: usize,
    quality: u8,
    halved_colour: bool,
) -> Vec<u8> {
    let mut jpeg = encode_with(rgb, width, height, quality, halved_colour)
        .expect("sizes are within the limits of JPEG");
    let header = header_length(&jpeg);
    jpeg.drain(..header);
    jpeg
}

/// Undo [`encode_bare`]. Gives red, green and blue.
pub fn decode_bare(
    data: &[u8],
    width: usize,
    height: usize,
    quality: u8,
    halved_colour: bool,
) -> Result<Vec<u8>, String> {
    // The headers depend on the settings and the size, not on the pixels.
    let mut jpeg = encode_with(&vec![0; width * height * 3], width, height, quality, halved_colour)
        .map_err(|e| e.to_string())?;
    jpeg.truncate(header_length(&jpeg));
    jpeg.extend_from_slice(data);
    let options = DecoderOptions::default()
        .set_strict_mode(true)
        .jpeg_set_out_colorspace(ColorSpace::RGB);
    let rgb = JpegDecoder::new_with_options(ZCursor::new(&jpeg), options)
        .decode()
        .map_err(|e| format!("bad picture data: {e:?}"))?;
    if rgb.len() != width * height * 3 {
        return Err("bad picture size".to_string());
    }
    Ok(rgb)
}

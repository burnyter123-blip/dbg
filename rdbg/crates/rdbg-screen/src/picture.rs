//! Scaling of captured pixels.

use rdbg_proto::{Area, Size};

/// Captured pixels: blue, green, red and an unused byte.
pub struct Pixels {
    pub width: usize,
    pub height: usize,
    pub bytes: Vec<u8>,
}

/// The largest size with the proportions of `area` that fits into `limit`,
/// never larger than `area` itself.
pub fn fit(area: Area, limit: Size) -> Size {
    let (width, height) = (u64::from(area.width), u64::from(area.height));
    let (most_wide, most_high) = (u64::from(limit.width.max(1)), u64::from(limit.height.max(1)));
    if width <= most_wide && height <= most_high {
        return Size { width: area.width, height: area.height };
    }
    let (wide, high) = if width * most_high > height * most_wide {
        (most_wide, height * most_wide / width)
    } else {
        (width * most_high / height, most_high)
    };
    Size { width: wide.max(1) as u32, height: high.max(1) as u32 }
}

/// Which source pixels one target pixel covers, and how much of the first and
/// last, in 256ths.
struct Cover {
    first: usize,
    weights: Vec<u32>,
}

fn covers(from: usize, start: usize, length: usize, target: usize) -> Vec<Cover> {
    (0..target)
        .map(|index| {
            let begin = index * length * 256 / target;
            let end = ((index + 1) * length * 256 / target).max(begin + 1);
            let (first, last) = (begin / 256, (end - 1) / 256);
            let weights = (first..=last)
                .map(|pixel| (end.min((pixel + 1) * 256) - begin.max(pixel * 256)) as u32)
                .collect();
            Cover { first: (start + first).min(from - 1), weights }
        })
        .collect()
}

/// `area` of `pixels` as red, green and blue in the given size. Every source
/// pixel counts, so thin lines and small text stay visible.
pub fn scale(pixels: &Pixels, area: Area, size: Size) -> Vec<u8> {
    let (width, height) = (size.width as usize, size.height as usize);
    let left = area.x as usize;
    let mut out = vec![0u8; width * height * 3];
    let stride = pixels.width * 4;
    if area.width == size.width && area.height == size.height {
        for (row, out) in out.chunks_exact_mut(width * 3).enumerate() {
            let start = (area.y as usize + row) * stride + left * 4;
            let source = &pixels.bytes[start..start + width * 4];
            for (from, to) in source.as_chunks::<4>().0.iter().zip(out.as_chunks_mut::<3>().0) {
                *to = [from[2], from[1], from[0]];
            }
        }
        return out;
    }
    let columns = covers(pixels.width, left, area.width as usize, width);
    let rows = covers(pixels.height, area.y as usize, area.height as usize, height);
    let mut sums = vec![0u32; width * 3];
    for (row, out) in rows.iter().zip(out.chunks_exact_mut(width * 3)) {
        sums.fill(0);
        let mut total_height = 0;
        for (offset, &row_weight) in row.weights.iter().enumerate() {
            total_height += row_weight;
            let line = &pixels.bytes[(row.first + offset) * stride..][..stride];
            for (column, sum) in columns.iter().zip(sums.as_chunks_mut::<3>().0) {
                let covered = &line[column.first * 4..][..column.weights.len() * 4];
                let mut colour = [0u32; 3];
                let mut total = 0;
                for (from, &weight) in covered.as_chunks::<4>().0.iter().zip(&column.weights) {
                    total += weight;
                    colour[0] += u32::from(from[2]) * weight;
                    colour[1] += u32::from(from[1]) * weight;
                    colour[2] += u32::from(from[0]) * weight;
                }
                for (sum, colour) in sum.iter_mut().zip(colour) {
                    // Four extra bits against rounding errors.
                    *sum += colour * 16 / total * row_weight;
                }
            }
        }
        for (sum, out) in sums.iter().zip(out) {
            *out = (sum / total_height / 16) as u8;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn area(x: u32, y: u32, width: u32, height: u32) -> Area {
        Area { x, y, width, height }
    }

    #[test]
    fn keeps_the_proportions() {
        let limit = Size { width: 1280, height: 800 };
        assert_eq!(fit(area(0, 0, 1920, 1080), limit), Size { width: 1280, height: 720 });
        assert_eq!(fit(area(0, 0, 1080, 1920), limit), Size { width: 450, height: 800 });
        assert_eq!(fit(area(0, 0, 640, 480), limit), Size { width: 640, height: 480 });
    }

    #[test]
    fn averages_and_reorders_colours() {
        // Left half blue, right half red; one black row in four.
        let (width, height) = (8, 8);
        let mut bytes = Vec::new();
        for y in 0..height {
            for x in 0..width {
                let on = if y % 4 == 0 { 0 } else { 200 };
                bytes.extend_from_slice(&if x < 4 { [on, 0, 0, 9] } else { [0, 0, on, 9] });
            }
        }
        let pixels = Pixels { width, height, bytes };
        let small = scale(&pixels, area(0, 0, 8, 8), Size { width: 2, height: 2 });
        assert_eq!(small, [0, 0, 150, 150, 0, 0, 0, 0, 150, 150, 0, 0]);
        let part = scale(&pixels, area(3, 1, 2, 1), Size { width: 2, height: 1 });
        assert_eq!(part, [0, 0, 200, 200, 0, 0]);
    }

    #[test]
    fn uneven_sizes_reach_the_edges() {
        let pixels = Pixels { width: 1366, height: 768, bytes: vec![77; 1366 * 768 * 4] };
        for (width, height) in [(1280, 719), (333, 187), (1, 1), (1365, 767)] {
            let out = scale(&pixels, area(0, 0, 1366, 768), Size { width, height });
            assert!(out.iter().all(|&value| (76..=77).contains(&value)));
        }
    }
}

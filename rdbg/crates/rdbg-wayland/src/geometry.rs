//! Where the pixels of a plane end up in the upright picture of a monitor.

pub type Point = (f64, f64);

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rectangle {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// How the compositor turns the desktop for a monitor, `wl_output.transform`:
/// the lower two bits are quarter turns counter-clockwise, after mirroring if
/// the third bit is set.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Transform(pub u32);

impl Transform {
    pub fn upright_size(self, (width, height): (u32, u32)) -> (u32, u32) {
        if self.0 & 1 == 1 { (height, width) } else { (width, height) }
    }

    fn to_upright(self, panel: (u32, u32), (x, y): Point) -> Point {
        let (width, height) = (f64::from(panel.0), f64::from(panel.1));
        let (upright_x, upright_y) = match self.0 & 3 {
            0 => (x, y),
            1 => (height - y, x),
            2 => (width - x, height - y),
            _ => (y, width - x),
        };
        if self.0 & 4 == 0 {
            (upright_x, upright_y)
        } else {
            (f64::from(self.upright_size(panel).0) - upright_x, upright_y)
        }
    }
}

/// The `rotation` property of a plane: mirrored, then turned counter-clockwise.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PlaneRotation(pub u64);

impl PlaneRotation {
    pub const NONE: Self = Self(1);

    fn apply(self, (mut x, mut y): Point) -> Point {
        if self.0 & 1 << 4 != 0 {
            x = 1.0 - x;
        }
        if self.0 & 1 << 5 != 0 {
            y = 1.0 - y;
        }
        match self.0 & 0b1111 {
            0b0010 => (y, 1.0 - x),
            0b0100 => (1.0 - x, 1.0 - y),
            0b1000 => (1.0 - y, x),
            _ => (x, y),
        }
    }
}

/// The places of the top left, top right and bottom left corner of the image of
/// a plane in the upright picture.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Corners {
    pub origin: Point,
    pub right: Point,
    pub down: Point,
}

impl Corners {
    pub fn new(place: Rectangle, rotation: PlaneRotation, transform: Transform, panel: (u32, u32)) -> Self {
        let corner = |point: Point| {
            let (x, y) = rotation.apply(point);
            transform.to_upright(panel, (place.x + x * place.width, place.y + y * place.height))
        };
        Self {
            origin: corner((0.0, 0.0)),
            right: corner((1.0, 0.0)),
            down: corner((0.0, 1.0)),
        }
    }

    /// Which part of the image, from 0 to 1, is at a point of the picture.
    pub fn image_position(&self, point: Point) -> Point {
        let along = |end: Point| {
            let axis = (end.0 - self.origin.0, end.1 - self.origin.1);
            let offset = (point.0 - self.origin.0, point.1 - self.origin.1);
            (offset.0 * axis.0 + offset.1 * axis.1) / (axis.0 * axis.0 + axis.1 * axis.1)
        };
        (along(self.right), along(self.down))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PANEL: (u32, u32) = (1920, 1080);
    const WHOLE: Rectangle = Rectangle { x: 0.0, y: 0.0, width: 1920.0, height: 1080.0 };

    /// The compositor draws the top right corner of the desktop at the top left
    /// of a panel that it turns by 90 degrees counter-clockwise.
    #[test]
    fn turned_monitor_becomes_upright() {
        let corners = Corners::new(WHOLE, PlaneRotation::NONE, Transform(1), PANEL);
        assert_eq!(
            corners,
            Corners { origin: (1080.0, 0.0), right: (1080.0, 1920.0), down: (0.0, 0.0) }
        );
    }

    /// Compositors may leave the turning to the plane. The picture is the same.
    #[test]
    fn turning_by_the_plane_cancels_out() {
        for (transform, rotation) in [(0, 1), (1, 2), (2, 4), (3, 8), (4, 1 | 1 << 4), (5, 2 | 1 << 4)] {
            let transform = Transform(transform);
            let (width, height) = transform.upright_size(PANEL);
            assert_eq!(
                Corners::new(WHOLE, PlaneRotation(rotation), transform, PANEL),
                Corners {
                    origin: (0.0, 0.0),
                    right: (f64::from(width), 0.0),
                    down: (0.0, f64::from(height)),
                },
                "{transform:?}"
            );
        }
    }

    #[test]
    fn finds_the_pixel_of_a_turned_image() {
        let corners = Corners::new(WHOLE, PlaneRotation::NONE, Transform(1), PANEL);
        assert_eq!(corners.image_position((1080.0, 960.0)), (0.5, 0.0));
        assert_eq!(corners.image_position((540.0, 0.0)), (0.0, 0.5));
    }
}

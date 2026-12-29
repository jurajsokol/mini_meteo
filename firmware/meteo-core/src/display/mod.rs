//! Native orientation, as used by the Arduino dashboard (rotation 0).
mod dashboard;
pub use dashboard::{Dashboard, Forecast};

use core::convert::Infallible;
use embedded_graphics::{pixelcolor::raw::RawU2, prelude::*};

pub const SIDE: usize = 200;
pub const FRAME_BYTES: usize = SIDE * SIDE / 4;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum Color {
    Black = 0,
    White = 1,
    Yellow = 2,
    Red = 3,
}

impl PixelColor for Color {
    type Raw = RawU2;
}

pub struct Frame(Vec<u8>);

impl Frame {
    pub fn allocate() -> Result<Self, std::collections::TryReserveError> {
        let mut bytes = Vec::new();
        bytes.try_reserve_exact(FRAME_BYTES)?;
        bytes.resize(FRAME_BYTES, 0);
        Ok(Self(bytes))
    }

    pub fn bytes(&self) -> &[u8] {
        &self.0
    }

    fn pixel(&mut self, x: i32, y: i32, color: Color) {
        if !(0..SIDE as i32).contains(&x) || !(0..SIDE as i32).contains(&y) {
            return;
        }
        let offset = y as usize * SIDE + x as usize;
        let shift = 6 - 2 * (offset % 4);
        let b = &mut self.0[offset / 4];
        *b = (*b & !(3 << shift)) | ((color as u8) << shift);
    }
}

impl OriginDimensions for Frame {
    fn size(&self) -> Size {
        Size::new(SIDE as u32, SIDE as u32)
    }
}

impl DrawTarget for Frame {
    type Color = Color;
    type Error = Infallible;
    fn draw_iter<I: IntoIterator<Item = Pixel<Color>>>(
        &mut self,
        pixels: I,
    ) -> Result<(), Infallible> {
        for Pixel(p, c) in pixels {
            self.pixel(p.x, p.y, c);
        }
        Ok(())
    }
    fn clear(&mut self, color: Color) -> Result<(), Infallible> {
        self.0.fill(color as u8 * 0x55);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{Color::*, *};
    #[test]
    fn packing_and_clipping() {
        let mut f = Frame::allocate().unwrap();
        f.draw_iter(
            [Black, White, Red, Yellow]
                .into_iter()
                .enumerate()
                .map(|(x, c)| Pixel(Point::new(x as i32, 0), c)),
        )
        .unwrap();
        assert_eq!(f.bytes()[0], 0x1e);
        f.pixel(2, 0, Black);
        assert_eq!(f.bytes()[0], 0x12);
        for (x, y) in [(0, 0), (199, 0), (0, 1), (0, 199), (199, 199)] {
            f.pixel(x, y, Red);
        }
        for (x, y) in [(-1, 1), (200, 0), (0, -1), (0, 200)] {
            f.pixel(x, y, White);
        }
        assert_eq!(f.bytes().len(), 10000);
        for (index, value) in [(0, 0xd2), (49, 3), (50, 0xc0), (9950, 0xc0), (9999, 3)] {
            assert_eq!(f.bytes()[index], value);
        }
    }
}

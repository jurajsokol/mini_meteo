//! Render the offline panel in both themes with the same sample values.
use meteo_core::{
    display::{Dashboard, Frame, SIDE},
    station::IndoorReading,
};
use std::io;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    const SCALE: usize = 3;
    const SIZE: usize = SIDE * SCALE;
    const WIDTH: usize = 2 * SIZE + 24;
    let palette = [[12, 12, 12], [250, 249, 244], [255, 190, 0], [227, 29, 18]];
    let mut image = vec![153; WIDTH * SIZE * 3];
    let mut frame = Frame::allocate()?;
    for (dark, left) in [(false, 0), (true, WIDTH - SIZE)] {
        frame.render(&Dashboard {
            location: "Brno",
            dark,
            indoor: IndoorReading::new(25.27, 53.61, 98568.0),
            voltage: Some(4.070),
            percent: Some(88.0),
            change_hpa: Some(0.12),
            forecast: None,
        });
        for y in 0..SIZE {
            for x in 0..SIZE {
                let i = (y / SCALE) * SIDE + x / SCALE;
                let color = (frame.bytes()[i / 4] >> (6 - 2 * (i % 4))) & 3;
                let start = (y * WIDTH + left + x) * 3;
                image[start..start + 3].copy_from_slice(&palette[color as usize]);
            }
        }
    }
    let mut encoder = png::Encoder::new(io::stdout().lock(), WIDTH as u32, SIZE as u32);
    encoder.set_color(png::ColorType::Rgb);
    let mut writer = encoder.write_header()?;
    writer.write_image_data(&image)?;
    writer.finish()?;
    Ok(())
}

use meteo_core::{
    display::{Dashboard, Forecast, Frame},
    station::IndoorReading,
};

#[test]
fn matches_dashboard_preview() {
    let png = include_bytes!("../../../docs/dashboard-preview.png");
    let mut reader = png::Decoder::new(&png[..]).read_info().unwrap();
    let mut pixels = vec![0; reader.output_buffer_size()];
    let info = reader.next_frame(&mut pixels).unwrap();
    assert_eq!((info.width, info.height), (1224, 600));
    let forecast = Forecast {
        temperature_c: 5.2,
        minimum_c: Some(4.4),
        maximum_c: Some(9.1),
        weather_code: 2,
        day: Some(true),
        precipitation_pct: Some(0.0),
        precipitation_mm: Some(0.0),
        age_minutes: 0,
    };
    let mut frame = Frame::allocate().unwrap();
    for (dark, offset) in [(false, 0), (true, 624)] {
        frame.render(&Dashboard {
            dark,
            location: "Brno",
            voltage: Some(3.94),
            percent: Some(70.0),
            indoor: IndoorReading::new(25.0, 53.0, 96800.0),
            change_hpa: Some(-0.2),
            forecast: Some(&forecast),
        });
        let mut diff = vec![];
        for i in 0..40000 {
            let (x, y) = (i % 200, i / 200);
            let start = (y * 3 * 1224 + offset + x * 3) * 3;
            let expected = match &pixels[start..start + 3] {
                [12, 12, 12] => 0,
                [250, 249, 244] => 1,
                [255, 190, 0] => 2,
                [227, 29, 18] => 3,
                _ => panic!("unknown preview color"),
            };
            let actual = (frame.bytes()[i / 4] >> (6 - 2 * (i % 4))) & 3;
            if actual != expected {
                diff.push((x, y, actual, expected));
            }
        }
        assert!(
            diff.is_empty(),
            "dark={dark}, {} differences: {:?}",
            diff.len(),
            &diff[..diff.len().min(30)]
        );
    }
}

#[test]
fn offline_frame_replaces_old_content_and_warns_below_twenty_percent() {
    use meteo_core::display::Color;
    let mut frame = Frame::allocate().unwrap();
    let mut data = Dashboard {
        location: "LongLocation",
        voltage: Some(3.723),
        percent: Some(19.0),
        ..Default::default()
    };
    let pixel = |frame: &Frame, x: usize, y: usize| {
        (frame.bytes()[y * 50 + x / 4] >> (6 - 2 * (x % 4))) & 3
    };
    frame.render(&data);
    assert_eq!(pixel(&frame, 172, 8), Color::Red as u8);
    assert_eq!(pixel(&frame, 174, 10), Color::Red as u8);
    assert!((14..92).any(|x| pixel(&frame, x, 71) == Color::Red as u8));
    data.dark = true;
    data.indoor = IndoorReading::new(-18.5, 50.0, 100000.0);
    data.percent = Some(20.0);
    frame.render(&data);
    assert_eq!(pixel(&frame, 172, 8), Color::White as u8);
    assert_eq!(pixel(&frame, 174, 10), Color::Yellow as u8);
    assert!((14..92).all(|x| pixel(&frame, x, 71) != Color::Red as u8));
    let mut fresh = Frame::allocate().unwrap();
    fresh.render(&data);
    assert_eq!(frame.bytes(), fresh.bytes());
}

#[test]
fn condition_icons_use_the_original_pixels_in_both_themes() {
    let source = include_bytes!("../assets/icons.bin");
    let mut frame = Frame::allocate().unwrap();
    // WMO code, daytime flag and original WeatherIcons index. Wind has no WMO mapping.
    for (code, day, index) in [
        (0, true, 0),
        (1, false, 1),
        (2, true, 2),
        (2, false, 3),
        (3, true, 4),
        (48, true, 5),
        (53, true, 7),
        (61, false, 8),
        (80, false, 8),
        (82, true, 9),
        (81, true, 10),
        (95, true, 11),
        (75, true, 12),
        (69, true, 13),
        (99, true, 14),
        (67, true, 15),
    ] {
        let forecast = Forecast {
            temperature_c: -18.5,
            minimum_c: None,
            maximum_c: None,
            weather_code: code,
            day: Some(day),
            precipitation_pct: None,
            precipitation_mm: None,
            age_minutes: 60,
        };
        for dark in [false, true] {
            frame.render(&Dashboard {
                dark,
                forecast: Some(&forecast),
                ..Default::default()
            });
            let palette = if dark { [0, 1, 2, 3] } else { [1, 0, 2, 3] };
            for i in 0..784 {
                let pos = (140 + i / 28) * 200 + 8 + i % 28;
                let actual = (frame.bytes()[pos / 4] >> (6 - 2 * (pos % 4))) & 3;
                let original = (source[index * 196 + i / 4] >> (6 - 2 * (i % 4))) & 3;
                assert_eq!(
                    actual, palette[original as usize],
                    "code={code}, day={day}, dark={dark}, pixel={i}"
                );
            }
        }
    }
}

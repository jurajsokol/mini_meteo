use super::{
    Color::{self, *},
    Frame,
};
use crate::station::IndoorReading;
use embedded_graphics::{
    prelude::*,
    primitives::{Line, PrimitiveStyle, Rectangle},
};

// Generated from the same classic Adafruit GFX font and 28x28 icons as Flutter.
const FONT: &[u8; 1280] = include_bytes!("../../assets/font.bin");
const ICONS: &[u8; 3136] = include_bytes!("../../assets/icons.bin");

pub struct Forecast {
    pub temperature_c: f32,
    pub minimum_c: Option<f32>,
    pub maximum_c: Option<f32>,
    pub weather_code: i16,
    pub day: Option<bool>,
    pub precipitation_pct: Option<f32>,
    pub precipitation_mm: Option<f32>,
    pub age_minutes: u32,
}

#[derive(Default)]
pub struct Dashboard<'a> {
    pub dark: bool,
    pub location: &'a str,
    pub voltage: Option<f32>,
    pub percent: Option<f32>,
    pub indoor: Option<IndoorReading>,
    pub change_hpa: Option<f32>,
    pub forecast: Option<&'a Forecast>,
}

fn value(n: Option<f32>, decimals: usize) -> String {
    n.filter(|v| v.is_finite())
        .map_or_else(|| "--".into(), |v| format!("{v:.decimals$}"))
}

struct Canvas<'a> {
    frame: &'a mut Frame,
    ink: Color,
    paper: Color,
}

impl Frame {
    pub fn render(&mut self, data: &Dashboard<'_>) {
        let (ink, paper) = if data.dark {
            (White, Black)
        } else {
            (Black, White)
        };
        let _ = self.clear(paper);
        let mut c = Canvas {
            frame: self,
            ink,
            paper,
        };
        c.status(data);
        c.rect(106, 29, 1, 151, ink);
        c.rect(8, 81, 92, 1, ink);
        c.temperature(29, true, data.indoor.map(IndoorReading::temperature_c));
        c.outdoor(data);
        c.label(32, "VLHKOST");
        c.line(157, 29, 159, 31, ink);
        c.line(159, 31, 161, 29, ink);
        c.reading(
            114,
            45,
            value(data.indoor.map(IndoorReading::humidity_pct), 0),
            "%",
        );
        c.label(72, "ROSNY BOD");
        c.acute(145, 72, ink);
        c.reading(
            114,
            85,
            value(data.indoor.and_then(IndoorReading::dew_point_c), 1),
            "°C",
        );
        c.label(112, "TLAK");
        c.reading(
            114,
            125,
            value(data.indoor.map(IndoorReading::pressure_hpa), 0),
            "hPa",
        );
        c.label(151, "TREND");
        let delta = data
            .change_hpa
            .filter(|v| v.is_finite() && data.indoor.is_some());
        let mut x = 114;
        if let Some(d) = delta.filter(|d| *d != 0.0) {
            let (start, tip, offset) = if d > 0.0 {
                (174, 167, -1)
            } else {
                (167, 174, 1)
            };
            c.line(x, start, x + 7, tip, Red);
            c.line(x, start + offset, x + 7, tip + offset, Red);
            c.rect(x + 3, tip, 5, 1, Red);
            c.rect(x + 7, if d > 0.0 { tip } else { tip - 4 }, 1, 5, Red);
            x += 12;
        }
        c.reading(x, 164, value(delta.map(f32::abs), 1), "hPa");
    }
}

impl Canvas<'_> {
    fn rect(&mut self, x: i32, y: i32, w: u32, h: u32, color: Color) {
        let _ = self
            .frame
            .fill_solid(&Rectangle::new(Point::new(x, y), Size::new(w, h)), color);
    }
    fn line(&mut self, x: i32, y: i32, u: i32, v: i32, color: Color) {
        let _ = Line::new(Point::new(x, y), Point::new(u, v))
            .into_styled(PrimitiveStyle::with_stroke(color, 1))
            .draw(self.frame);
    }
    fn text(&mut self, mut x: i32, y: i32, size: i32, text: &str, color: Color) {
        for ch in text.chars() {
            let index = match ch {
                '°' => 248,
                ' '..='~' => ch as usize,
                _ => 63,
            };
            for col in 0..5 {
                let bits = FONT[index * 5 + col];
                for row in 0..8 {
                    if bits & (1 << row) != 0 {
                        self.rect(
                            x + col as i32 * size,
                            y + row * size,
                            size as u32,
                            size as u32,
                            color,
                        );
                    }
                }
            }
            x += 6 * size;
        }
    }
    fn acute(&mut self, x: i32, y: i32, color: Color) {
        self.line(x + 2, y - 2, x + 3, y - 3, color);
    }
    fn label(&mut self, y: i32, label: &str) {
        self.rect(114, y - 1, 3, 9, Yellow);
        self.text(121, y, 1, label, self.ink);
    }
    fn reading(&mut self, x: i32, y: i32, label: String, unit: &str) {
        let width = label.len() as i32 * 6;
        let scale = if x + width * 2 + 2 + unit.chars().count() as i32 * 6 <= 192 {
            2
        } else {
            1
        };
        self.text(x, y, scale, &label, self.ink);
        if label != "--" {
            self.text(
                x + width * scale + 2,
                y + 6 * (scale - 1),
                1,
                unit,
                self.ink,
            );
        }
    }
    fn status(&mut self, d: &Dashboard<'_>) {
        self.rect(10, 7, 4, 7, Red);
        self.rect(9, 8, 6, 5, Red);
        self.rect(11, 14, 2, 2, Red);
        self.rect(11, 9, 2, 2, self.paper);
        let location = if d.location.is_empty() {
            "--".into()
        } else {
            d.location.chars().take(12).collect::<String>()
        };
        self.text(19, 9, 1, &location, self.ink);
        let pct = d
            .percent
            .filter(|p| (0.0..=100.0).contains(p))
            .map(f32::round);
        let low = pct.is_some_and(|p| p < 20.0);
        let color = if low { Red } else { self.ink };
        let label = pct.map_or_else(|| "--".into(), |p| format!("~{p:.0}%"));
        let volts = format!("{}V", value(d.voltage, 2));
        let px = 168 - 6 * label.len() as i32;
        let town_end = 19 + 6 * location.chars().count() as i32;
        let width = 6 * volts.len() as i32;
        let inline = px - 5 - width;
        let stack = inline - town_end < 39;
        let vx = if stack { 168 - width } else { inline };
        let x = (town_end + vx - 31) / 2;
        for (dy, dx) in [1, 3, 3, 4, 4, 4, 3, 3, 1].into_iter().enumerate() {
            for sign in [-1, 1] {
                self.frame.pixel(x + 4 + sign * dx, 8 + dy as i32, self.ink);
                self.frame.pixel(x + dy as i32, 12 + sign * dx, self.ink);
            }
        }
        self.rect(x + 6, 9, 4, 4, self.paper);
        self.rect(x + 5, 10, 4, 1, self.ink);
        self.rect(x + 8, 7, 1, 4, self.ink);
        self.text(x + 13, 9, 1, "15m", self.ink);
        self.text(vx, if stack { 3 } else { 9 }, 1, &volts, self.ink);
        self.text(px, if stack { 14 } else { 9 }, 1, &label, color);
        self.rect(172, 8, 17, 9, color);
        self.rect(173, 9, 15, 7, self.paper);
        self.rect(190, 11, 2, 3, color);
        if let Some(p) = pct.filter(|p| *p > 0.0) {
            self.rect(
                174,
                10,
                ((p * 13.0 / 100.0).round() as u32).max(1),
                5,
                if low { Red } else { Yellow },
            );
        }
        self.rect(8, 23, 184, 1, self.ink);
    }
    fn temperature(&mut self, y: i32, indoor: bool, temp: Option<f32>) {
        let (w, title) = if indoor {
            (44, "VNUTRI")
        } else {
            (38, "VONKU")
        };
        self.rect(9, y, w - 2, 14, Yellow);
        self.rect(8, y + 1, w, 12, Yellow);
        self.text(12, y + 4, 1, title, Black);
        if indoor {
            self.acute(24, y + 4, Black);
        }
        self.text(87, y + 4, 1, "°C", self.ink);
        let Some(t) = temp.filter(|v| v.abs() <= 99.9) else {
            self.text(36, y + 20, 3, "--", self.ink);
            if indoor {
                self.text(14, y + 42, 1, "CHYBA SNIMACA", Red);
            }
            return;
        };
        let digits = format!("{:.1}", t.abs());
        let Some((whole, fraction)) = digits.split_once('.') else {
            return;
        };
        let sign = if t <= -0.05 { 16 } else { 0 };
        let width = whole.len() as i32 * 24;
        let x = 54 - (sign + width + 28) / 2;
        let top = y + 19;
        if sign > 0 {
            self.rect(x, top + 12, 12, 4, self.ink);
        }
        self.text(x + sign, top, 4, whole, self.ink);
        self.rect(x + sign + width, top + 24, 4, 4, self.ink);
        self.text(x + sign + width + 8, top, 4, fraction, self.ink);
    }
    fn outdoor(&mut self, d: &Dashboard<'_>) {
        let forecast = d.forecast.filter(|f| f.temperature_c.is_finite());
        self.temperature(85, false, forecast.map(|f| f.temperature_c));
        let Some(f) = forecast else {
            self.text(
                8,
                150,
                1,
                if d.location.is_empty() {
                    "NASTAV WI-FI"
                } else {
                    "BEZ DAT"
                },
                self.ink,
            );
            return;
        };
        self.condition(f.weather_code, f.day);
        self.text(40, 144, 1, "ZRAZKY", self.ink);
        self.acute(52, 144, self.ink);
        let prob = format!("{}%", value(f.precipitation_pct, 0));
        self.text(102 - 6 * prob.len() as i32, 144, 1, &prob, self.ink);
        self.text(
            40,
            156,
            1,
            &format!("{} mm", value(f.precipitation_mm, 1)),
            self.ink,
        );
        for (x, v, tip, dir, c) in [
            (8, f.minimum_c, 178, -3, self.ink),
            (56, f.maximum_c, 171, 3, Red),
        ] {
            self.rect(x + 3, 171, 1, 8, c);
            self.line(x, tip + dir, x + 3, tip, c);
            self.line(x + 6, tip + dir, x + 3, tip, c);
            self.text(x + 9, 171, 1, &format!("{}°", value(v, 1)), c);
        }
        let age = match f.age_minutes {
            m @ 0..60 => format!("{m} min"),
            5940.. => "99h+".into(),
            m => format!("{}h {}m", m / 60, m % 60),
        };
        self.text(
            8,
            187,
            1,
            &format!("pred {age}"),
            if f.age_minutes >= 60 { Red } else { self.ink },
        );
        self.text(114, 187, 1, "Open-Meteo", self.ink);
    }
    fn condition(&mut self, code: i16, day: Option<bool>) {
        // Indices follow the image order in firmware/meteo-core/assets/icons.bin.
        let icon = match code {
            0 | 1 => usize::from(day == Some(false)),
            2 => 2 + usize::from(day == Some(false)),
            3 => 4,
            45 | 48 => 5,
            51 | 53 | 55 => 7,
            56 | 57 | 66 | 67 => 15,
            61 | 63 => 8,
            65 | 82 => 9,
            68 | 69 | 83 | 84 => 13,
            71 | 73 | 75 | 77 | 85 | 86 => 12,
            80 | 81 if day == Some(true) => 10,
            80 | 81 => 8,
            95 | 97 => 11,
            96 | 99 => 14,
            _ => {
                self.text(17, 147, 2, "?", self.ink);
                return;
            }
        };
        for i in 0..784 {
            let color = match (ICONS[icon * 196 + i / 4] >> (6 - 2 * (i % 4))) & 3 {
                1 => self.ink,
                2 => Yellow,
                3 => Red,
                _ => continue,
            };
            self.frame
                .pixel(8 + (i % 28) as i32, 140 + (i / 28) as i32, color);
        }
    }
}

impl Frame {
    pub fn render_setup(&mut self, network: &str, password: &str, host: &str) {
        let _ = self.clear(White);
        let mut c = Canvas {
            frame: self,
            ink: Black,
            paper: White,
        };
        c.text(8, 9, 2, "Mini Meteo", Black);
        c.rect(8, 32, 184, 1, Black);
        for (y, label) in [(46, "1. Join this Wi-Fi"), (129, "2. Open in your browser")] {
            c.rect(8, y - 1, 3, 9, Yellow);
            c.text(15, y, 1, label, Black);
        }
        c.text(8, 60, 2, network, Black);
        c.text(8, 86, 1, "Wi-Fi password", Black);
        c.text(8, 98, 2, password, Black);
        c.text(8, 143, 1, &format!("http://{host}"), Black);
        c.text(8, 173, 1, "Stay connected if your phone", Black);
        c.text(8, 185, 1, "says there is no internet.", Black);
    }
}

impl Frame {
    pub fn render_pairing(&mut self, code: Option<&str>, message: &str) {
        let _ = self.clear(White);
        let mut c = Canvas {
            frame: self,
            ink: Black,
            paper: White,
        };
        c.text(8, 12, 2, "Mini Meteo", Black);
        c.rect(8, 36, 184, 1, Black);
        c.text(8, 56, 1, message, Black);
        if let Some(code) = code {
            c.text(8, 88, 3, code, Black);
            c.text(8, 140, 1, "Enter in the Mini Meteo app", Black);
            c.text(8, 160, 1, "Code expires in 5 minutes", Black);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn setup_and_dashboard_replace_each_other() {
        let mut frame = Frame::allocate().unwrap();
        frame.render_setup("Mini-Meteo-DEMO", "AAAAAAAAAAAA", "example.test");
        let setup = frame.bytes().to_vec();
        frame.render_setup("Mini-Meteo-DEMO", "BBBBBBBBBBBB", "example.test");
        assert_ne!(setup, frame.bytes());
        frame.render(&Dashboard::default());
        let mut clean = Frame::allocate().unwrap();
        clean.render(&Dashboard::default());
        assert_eq!(frame.bytes(), clean.bytes());
    }
}

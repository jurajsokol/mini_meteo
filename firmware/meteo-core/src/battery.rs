//! Battery gauge compatible with the PlatformIO firmware.

pub const DEFAULT_FULL_VOLTS: f32 = 4.171;

// DS2786 default open-circuit voltage curve, Figure 15 (volts, percent).
const CURVE: [(f32, f32); 9] = [
    (3.186, 0.0),
    (3.619, 5.0),
    (3.673, 10.0),
    (3.752, 25.0),
    (3.831, 52.5),
    (4.005, 80.0),
    (4.042, 85.0),
    (4.087, 90.5),
    (DEFAULT_FULL_VOLTS, 100.0),
];

pub fn valid_full_reference(volts: f32) -> bool {
    (3.90..=4.25).contains(&volts)
}

/// Returns the unrounded percentage, or None for an invalid voltage.
/// Out-of-range calibration readings fall back to the default curve.
pub fn estimate_battery_percent(mut volts: f32, full_volts: f32) -> Option<f32> {
    if !(2.5..=4.35).contains(&volts) {
        return None;
    }

    // Only stretch the curve above 25% to preserve low-battery warnings.
    let anchor = CURVE[3].0;
    if valid_full_reference(full_volts) && full_volts != DEFAULT_FULL_VOLTS && volts > anchor {
        if volts >= full_volts {
            return Some(100.0);
        }
        volts = anchor + (volts - anchor) * (DEFAULT_FULL_VOLTS - anchor) / (full_volts - anchor);
    }
    if volts <= CURVE[0].0 {
        return Some(0.0);
    }
    for (&(low_v, low_pct), &(high_v, high_pct)) in CURVE.iter().zip(&CURVE[1..]) {
        if volts <= high_v {
            let fraction = (volts - low_v) / (high_v - low_v);
            return Some(low_pct + fraction * (high_pct - low_pct));
        }
    }
    Some(100.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn invalid_measurements_and_calibration() {
        for volts in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, 2.4, 4.4] {
            assert_eq!(estimate_battery_percent(volts, DEFAULT_FULL_VOLTS), None);
        }
        for full in [3.7, 4.3, f32::NAN, f32::INFINITY] {
            assert!(!valid_full_reference(full));
            assert_eq!(
                estimate_battery_percent(3.942, full).map(f32::round),
                Some(70.0)
            );
        }
    }

    #[test]
    fn matches_display_rounding() {
        for (volts, full, expected) in [
            (3.942, DEFAULT_FULL_VOLTS, 70.0),
            (3.942, 3.942, 100.0),
            (3.699, 3.942, 15.0),
            (3.723, DEFAULT_FULL_VOLTS, 19.0),
            (3.724, DEFAULT_FULL_VOLTS, 20.0),
        ] {
            assert_eq!(
                estimate_battery_percent(volts, full).map(f32::round),
                Some(expected)
            );
        }
    }

    #[test]
    fn calibration_preserves_low_range_and_monotonicity() {
        for full in [3.90, 3.942, DEFAULT_FULL_VOLTS, 4.25] {
            assert!(valid_full_reference(full));
            let mut previous = 0.0;
            for mv in 2500..=4350 {
                let volts = mv as f32 / 1000.0;
                let percent = estimate_battery_percent(volts, full).unwrap();
                assert!((previous..=100.0).contains(&percent));
                if mv <= 3752 {
                    assert_eq!(
                        Some(percent),
                        estimate_battery_percent(volts, DEFAULT_FULL_VOLTS)
                    );
                }
                if volts >= full {
                    assert_eq!(percent, 100.0);
                }
                previous = percent;
            }
        }
    }
}

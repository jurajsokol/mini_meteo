//! Light sleep while the e-paper controller drives the final dashboard refresh.
use esp_idf_svc::sys;
use std::time::{Duration, Instant};

const BUSY: sys::gpio_num_t = sys::gpio_num_t_GPIO_NUM_38;
// ESP-IDF isolates GPIO by default in light sleep. Preserve the active
// levels on CS, MOSI, SCK, RESET, peripheral power and D/C until BUSY rises.
const OUTPUTS: [sys::gpio_num_t; 6] = [10, 11, 12, 45, 47, 48];

pub fn panel_idle(remaining: Duration) -> Duration {
    // SAFETY: Only the final dashboard uses this path. The current task owns
    // all panel pins and the rail, SPI transactions have completed and the
    // radio has been dropped. The deep-sleep timer is armed later in main.
    unsafe {
        let mut preserved = 0;
        for pin in OUTPUTS {
            if sys::gpio_sleep_sel_dis(pin) != sys::ESP_OK {
                break;
            }
            preserved += 1;
        }
        let mut slept = Duration::ZERO;
        if preserved == OUTPUTS.len()
            && sys::gpio_wakeup_enable(BUSY, sys::gpio_int_type_t_GPIO_INTR_HIGH_LEVEL)
                == sys::ESP_OK
        {
            if sys::esp_sleep_enable_gpio_wakeup() == sys::ESP_OK
                && sys::esp_sleep_enable_timer_wakeup(remaining.as_micros() as u64) == sys::ESP_OK
                && sys::gpio_get_level(BUSY) == 0
            {
                let start = Instant::now();
                if sys::esp_light_sleep_start() == sys::ESP_OK {
                    slept = start.elapsed();
                }
            }
            // Clear both temporary triggers, including on rejected sleep.
            sys::esp_sleep_disable_wakeup_source(sys::esp_sleep_source_t_ESP_SLEEP_WAKEUP_ALL);
            sys::gpio_wakeup_disable(BUSY);
        }
        for pin in &OUTPUTS[..preserved] {
            sys::gpio_sleep_sel_en(*pin);
        }
        slept
    }
}

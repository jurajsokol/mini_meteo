//! GDEM0154F51H full refresh. Keep each command and data block in separate CS windows.
use crate::display::Frame;
use embedded_hal::{
    digital::{InputPin, OutputPin},
    spi::SpiDevice,
};
use std::time::{Duration, Instant};

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Spi,
    Pin,
    Timeout(u8),
}

pub struct Panel<S, O, I> {
    pub spi: S,
    pub dc: O,
    pub reset: O,
    pub busy: I,
}

impl<S: SpiDevice, O: OutputPin, I: InputPin> Panel<S, O, I> {
    fn send(&mut self, cmd: u8, data: &[u8]) -> Result<(), Error> {
        self.dc.set_low().map_err(|_| Error::Pin)?;
        self.spi.write(&[cmd]).map_err(|_| Error::Spi)?;
        if !data.is_empty() {
            self.dc.set_high().map_err(|_| Error::Pin)?;
            self.spi.write(data).map_err(|_| Error::Spi)?;
        }
        Ok(())
    }

    pub fn refresh(&mut self, frame: &Frame) -> Result<(), Error> {
        self.refresh_with_idle(frame, |_| {})
    }

    /// The radio must be idle before entering light sleep. The device may
    /// sleep once during the long refresh, then BUSY is always checked again.
    pub fn refresh_with_idle(
        &mut self,
        frame: &Frame,
        idle: impl FnOnce(Duration),
    ) -> Result<(), Error> {
        let start = Instant::now();
        self.update(frame, || start.elapsed(), std::thread::sleep, idle)
    }

    fn update(
        &mut self,
        frame: &Frame,
        now: impl Fn() -> Duration,
        delay: impl Fn(Duration),
        idle: impl FnOnce(Duration),
    ) -> Result<(), Error> {
        let mut idle = Some(idle);
        let mut wait = |pin: &mut I, cmd| {
            let deadline = now() + Duration::from_secs(if cmd == 0x12 { 60 } else { 5 });
            while !pin.is_high().map_err(|_| Error::Pin)? {
                let remaining = deadline.saturating_sub(now());
                if remaining.is_zero() {
                    return Err(Error::Timeout(cmd));
                }
                if cmd == 0x12
                    && let Some(sleep) = idle.take()
                {
                    sleep(remaining);
                    continue;
                }
                // Below a 10 ms FreeRTOS tick ESP-IDF spins and starves the idle task.
                delay(Duration::from_millis(20));
            }
            Ok(())
        };
        self.reset.set_low().map_err(|_| Error::Pin)?;
        delay(Duration::from_millis(20));
        self.reset.set_high().map_err(|_| Error::Pin)?;
        delay(Duration::from_millis(40));
        wait(&mut self.busy, 0)?;
        self.send(0x4d, &[0x78])?;
        self.send(0x00, &[0x0f, 0x29])?;
        self.send(0x06, &[0x0d, 0x12, 0x30, 0x20, 0x19, 0x2a, 0x22])?;
        self.send(0x50, &[0x37])?;
        self.send(0x61, &[0, 200, 0, 200])?;
        self.send(0xe9, &[1])?;
        self.send(0x30, &[8])?;
        self.send(0x04, &[])?;
        wait(&mut self.busy, 0x04)?;
        self.send(0x10, frame.bytes())?;
        self.send(0x12, &[0])?;
        wait(&mut self.busy, 0x12)?;
        self.send(0x50, &[0x17])?;
        self.send(0x02, &[0])?;
        wait(&mut self.busy, 0x02)?;
        self.send(0x07, &[0xa5])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use embedded_hal::{
        digital,
        spi::{self, Operation},
    };
    use std::{cell::Cell, convert::Infallible, rc::Rc};

    #[derive(Default)]
    struct Pin {
        high: Rc<Cell<bool>>,
        transitions: Vec<bool>,
        ready_count: usize,
    }
    impl digital::ErrorType for Pin {
        type Error = Infallible;
    }
    impl OutputPin for Pin {
        fn set_low(&mut self) -> Result<(), Infallible> {
            self.transitions.push(false);
            self.high.set(false);
            Ok(())
        }
        fn set_high(&mut self) -> Result<(), Infallible> {
            self.transitions.push(true);
            self.high.set(true);
            Ok(())
        }
    }
    impl InputPin for Pin {
        fn is_high(&mut self) -> Result<bool, Infallible> {
            let ready = self.ready_count > 0;
            self.ready_count = self.ready_count.saturating_sub(1);
            Ok(ready)
        }
        fn is_low(&mut self) -> Result<bool, Infallible> {
            Ok(!self.is_high()?)
        }
    }

    struct Recorder {
        dc: Rc<Cell<bool>>,
        writes: Vec<(bool, Vec<u8>)>,
        fail_at: Option<usize>,
    }
    impl spi::ErrorType for Recorder {
        type Error = spi::ErrorKind;
    }
    impl SpiDevice for Recorder {
        fn transaction(&mut self, ops: &mut [Operation<'_, u8>]) -> Result<(), Self::Error> {
            if self.fail_at == Some(self.writes.len()) {
                return Err(spi::ErrorKind::Other);
            }
            let [Operation::Write(bytes)] = ops else {
                panic!("expected a single write")
            };
            self.writes.push((self.dc.get(), bytes.to_vec()));
            Ok(())
        }
    }

    fn panel(ready_count: usize) -> Panel<Recorder, Pin, Pin> {
        let dc = Pin::default();
        Panel {
            spi: Recorder {
                dc: dc.high.clone(),
                writes: vec![],
                fail_at: None,
            },
            dc,
            reset: Pin::default(),
            busy: Pin {
                ready_count,
                ..Pin::default()
            },
        }
    }

    #[test]
    fn full_update_transactions() {
        let mut p = panel(4);
        let mut f = Frame::allocate().unwrap();
        f.render(&Default::default());
        let delays = std::cell::RefCell::new(Vec::new());
        p.update(
            &f,
            || Duration::ZERO,
            |d| delays.borrow_mut().push(d.as_millis()),
            |_| panic!("panel already ready"),
        )
        .unwrap();
        assert_eq!(delays.take(), [20, 40]);
        assert_eq!(p.reset.transitions, [false, true]);
        assert_eq!(p.busy.ready_count, 0);
        let mut writes = p.spi.writes.into_iter();
        for (command, payload) in [
            (0x4d, &[0x78][..]),
            (0, &[15, 41]),
            (6, &[13, 18, 48, 32, 25, 42, 34]),
            (0x50, &[0x37]),
            (0x61, &[0, 200, 0, 200]),
            (0xe9, &[1]),
            (0x30, &[8]),
            (4, &[]),
            (0x10, f.bytes()),
            (0x12, &[0]),
            (0x50, &[0x17]),
            (2, &[0]),
            (7, &[0xa5]),
        ] {
            assert_eq!(writes.next(), Some((false, vec![command])));
            if !payload.is_empty() {
                assert_eq!(writes.next(), Some((true, payload.to_vec())));
            }
        }
        assert!(writes.next().is_none());
    }

    #[test]
    fn busy_low_stops_at_each_deadline() {
        for (ready, cmd, ms, writes) in [
            (0, 0, 5000, 0),
            (1, 4, 5000, 15),
            (2, 0x12, 60000, 19),
            (3, 2, 5000, 23),
        ] {
            let time = Cell::new(Duration::ZERO);
            let mut p = panel(ready);
            let result = p.update(
                &Frame::allocate().unwrap(),
                || time.get(),
                |d| {
                    assert!(d >= Duration::from_millis(10));
                    time.set(time.get() + d)
                },
                |_| {},
            );
            assert_eq!(result, Err(Error::Timeout(cmd)));
            assert_eq!(time.get().as_millis(), ms + 60);
            assert_eq!(p.spi.writes.len(), writes);
        }
    }

    #[test]
    fn frame_write_failure_prevents_refresh() {
        let mut p = panel(4);
        p.spi.fail_at = Some(16);
        assert_eq!(
            p.update(
                &Frame::allocate().unwrap(),
                || Duration::ZERO,
                |_| {},
                |_| {}
            ),
            Err(Error::Spi)
        );
        assert_eq!(p.spi.writes.last(), Some(&(false, vec![0x10])));
    }

    #[test]
    fn early_wake_polls_until_original_deadline() {
        for slept in [0, 22, 60] {
            let time = Cell::new(Duration::ZERO);
            let calls = Cell::new(0);
            let mut p = panel(2);
            let result = p.update(
                &Frame::allocate().unwrap(),
                || time.get(),
                |d| time.set(time.get() + d),
                |remaining| {
                    assert_eq!(remaining, Duration::from_secs(60));
                    calls.set(calls.get() + 1);
                    time.set(time.get() + Duration::from_secs(slept));
                },
            );
            assert_eq!(result, Err(Error::Timeout(0x12)));
            assert_eq!(time.get().as_millis(), 60060);
            assert_eq!(calls.get(), 1);
        }
    }
}

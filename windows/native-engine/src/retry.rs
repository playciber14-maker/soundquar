//! The retry ladder and the timeouts. Same numbers as the Mac player (`RetryPolicy` in `NativePlayer.swift`), whose
//! ladder follows the idea of SoundCloud-Desktop's `engine.rs` (MIT): three retries after 0.3 / 0.8 / 2.0 seconds.
use crate::error::{EngineError, Result};
use std::time::Duration;

#[derive(Debug, Clone, PartialEq)]
pub struct RetryPolicy {
    /// Pauses before the 2nd, 3rd, 4th try (seconds).
    pub delays: Vec<f64>,
    /// How long one stream may take to open before that try counts as failed.
    pub open_timeout: f64,
    /// A track that has not started playing this long after it was chosen fails (the caller hands it to the site).
    pub start_timeout: f64,
    /// A playing track that makes no progress this long (buffering) is loaded again from where it stood.
    pub stall_timeout: f64,
    /// After a pause this long the signed stream address may have expired.
    pub stale_after: f64,
    /// Reloads of a broken or stalled stream in a row, before the track fails.
    pub max_recoveries: u32,
    /// Connection and read timeouts of one download (SoundCloud-Desktop uses 5 s and 20 s).
    pub connect_timeout: f64,
    pub read_timeout: f64,
}

impl Default for RetryPolicy {
    fn default() -> Self {
        RetryPolicy {
            delays: vec![0.3, 0.8, 2.0],
            open_timeout: 15.0,
            start_timeout: 30.0,
            stall_timeout: 30.0,
            stale_after: 600.0,
            max_recoveries: 3,
            connect_timeout: 5.0,
            read_timeout: 20.0,
        }
    }
}

impl RetryPolicy {
    /// Pause before attempt number `attempt` (0 = the first try, no pause), or None when the tries are used up.
    pub fn delay(&self, attempt: usize) -> Option<f64> {
        if attempt == 0 {
            return Some(0.0);
        }
        self.delays.get(attempt - 1).copied()
    }

    /// True when a pause of this length may have let a signed address expire.
    pub fn is_stale(&self, paused_for: f64) -> bool {
        paused_for > self.stale_after
    }
}

/// Runs `op` up to `1 + delays.len()` times. A permanent error (see `EngineError::is_permanent`) ends it at once.
/// `sleep` and `cancelled` are given by the caller, so tests need no real waiting. `cancelled` is asked before every try
/// and after every pause; when it is true the result is `Cancelled`.
pub fn run<T>(
    policy: &RetryPolicy,
    sleep: &mut dyn FnMut(Duration),
    cancelled: &dyn Fn() -> bool,
    op: &mut dyn FnMut(usize) -> Result<T>,
) -> Result<T> {
    let mut attempt = 0;
    let mut last = EngineError::Network("no attempt".into());
    while let Some(wait) = policy.delay(attempt) {
        if wait > 0.0 {
            sleep(Duration::from_secs_f64(wait));
        }
        if cancelled() {
            return Err(EngineError::Cancelled);
        }
        match op(attempt) {
            Ok(v) => return Ok(v),
            Err(EngineError::Cancelled) => return Err(EngineError::Cancelled),
            Err(e) if e.is_permanent() => return Err(e),
            Err(e) => last = e,
        }
        attempt += 1;
    }
    Err(last)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::{Cell, RefCell};

    #[test]
    fn the_ladder_is_the_mac_one() {
        let p = RetryPolicy::default();
        assert_eq!(p.delay(0), Some(0.0));
        assert_eq!(p.delay(1), Some(0.3));
        assert_eq!(p.delay(2), Some(0.8));
        assert_eq!(p.delay(3), Some(2.0));
        assert_eq!(p.delay(4), None);
        assert_eq!((p.open_timeout, p.start_timeout, p.stall_timeout, p.stale_after, p.max_recoveries), (15.0, 30.0, 30.0, 600.0, 3));
    }

    #[test]
    fn staleness_threshold() {
        let p = RetryPolicy::default();
        assert!(!p.is_stale(600.0));
        assert!(p.is_stale(600.1));
        assert!(!p.is_stale(5.0));
    }

    fn drive(errors: Vec<EngineError>, cancel_after_sleeps: Option<usize>) -> (Result<u32>, Vec<f64>, usize) {
        let sleeps = RefCell::new(Vec::new());
        let tries = Cell::new(0usize);
        let mut sleep = |d: Duration| sleeps.borrow_mut().push(d.as_secs_f64());
        let cancelled = || cancel_after_sleeps.map(|n| sleeps.borrow().len() >= n).unwrap_or(false);
        let mut errs = errors.into_iter();
        let mut op = |_a: usize| -> Result<u32> {
            tries.set(tries.get() + 1);
            match errs.next() { Some(e) => Err(e), None => Ok(7) }
        };
        let r = run(&RetryPolicy::default(), &mut sleep, &cancelled, &mut op);
        (r, sleeps.into_inner(), tries.get())
    }

    #[test]
    fn success_at_once_makes_no_pause() {
        let (r, sleeps, tries) = drive(vec![], None);
        assert_eq!(r, Ok(7));
        assert!(sleeps.is_empty());
        assert_eq!(tries, 1);
    }

    #[test]
    fn temporary_errors_are_retried_with_the_pauses() {
        let (r, sleeps, tries) = drive(vec![EngineError::Network("x".into()), EngineError::Http(500)], None);
        assert_eq!(r, Ok(7));
        assert_eq!(sleeps, vec![0.3, 0.8]);
        assert_eq!(tries, 3);
    }

    #[test]
    fn four_tries_then_the_last_error() {
        let (r, sleeps, tries) = drive(vec![EngineError::Http(500), EngineError::Http(502), EngineError::Http(503), EngineError::Http(504), EngineError::Http(505)], None);
        assert_eq!(r, Err(EngineError::Http(504)));
        assert_eq!(sleeps, vec![0.3, 0.8, 2.0]);
        assert_eq!(tries, 4);
    }

    #[test]
    fn permanent_errors_are_tried_once() {
        for e in [EngineError::Http(403), EngineError::Http(404), EngineError::Http(451), EngineError::Unsupported("enc".into())] {
            let (r, sleeps, tries) = drive(vec![e.clone(), e.clone()], None);
            assert_eq!(r, Err(e));
            assert!(sleeps.is_empty());
            assert_eq!(tries, 1);
        }
    }

    #[test]
    fn cancellation_stops_between_tries() {
        let (r, sleeps, tries) = drive(vec![EngineError::Http(500), EngineError::Http(500), EngineError::Http(500)], Some(1));
        assert_eq!(r, Err(EngineError::Cancelled));
        assert_eq!(sleeps, vec![0.3]);
        assert_eq!(tries, 1);
        let (r, _, tries) = drive(vec![EngineError::Cancelled], None);
        assert_eq!(r, Err(EngineError::Cancelled));
        assert_eq!(tries, 1);
    }
}

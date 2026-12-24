//! Several tries at once, the first that succeeds wins.
use std::sync::mpsc;
use std::time::Duration;

pub type Job<T> = Box<dyn FnOnce() -> Option<T> + Send>;
/// Waiting for one silent server before asking the next made pages stand still for four seconds (seen in the trial).
pub const NEXT_AFTER: Duration = Duration::from_millis(250);

/// Starts the jobs in order: the next one after `gap`, or at once when one before it has failed.
pub fn race<T: Send + 'static>(jobs: Vec<Job<T>>, gap: Duration) -> Option<T> {
    let (tx, rx) = mpsc::channel();
    let mut tx = Some(tx);
    let mut jobs = jobs.into_iter();
    loop {
        let got = match jobs.next() {
            Some(job) => {
                let tx = tx.clone();
                std::thread::spawn(move || {
                    let out = job();
                    if let Some(tx) = tx {
                        let _ = tx.send(out);
                    }
                });
                rx.recv_timeout(gap).ok()
            }
            None => {
                tx = None; // from here on the channel closes by itself when the last job is over, even if it panicked
                match rx.recv() {
                    Ok(x) => Some(x),
                    Err(_) => return None,
                }
            }
        };
        if let Some(Some(winner)) = got {
            return Some(winner);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;
    fn job(ms: u64, out: Option<u8>) -> Job<u8> {
        Box::new(move || { std::thread::sleep(Duration::from_millis(ms)); out })
    }
    #[test]
    fn a_silent_first_one_costs_only_the_gap() {
        let t = Instant::now();
        assert_eq!(race(vec![job(3000, Some(1)), job(10, Some(2))], Duration::from_millis(100)), Some(2));
        assert!(t.elapsed() < Duration::from_millis(1000), "{:?}", t.elapsed());
    }
    #[test]
    fn a_failed_one_hands_over_at_once_and_a_late_one_still_counts() {
        let t = Instant::now();
        assert_eq!(race(vec![job(0, None), job(0, None), job(0, Some(3))], Duration::from_secs(5)), Some(3));
        assert!(t.elapsed() < Duration::from_secs(2));
        assert_eq!(race(vec![job(200, Some(1)), job(0, None)], Duration::from_millis(20)), Some(1));
    }
    #[test]
    fn nobody_wins() {
        assert_eq!(race(vec![job(0, None), job(50, None)], Duration::from_millis(10)), None);
        assert_eq!(race::<u8>(vec![], Duration::from_millis(10)), None);
        assert_eq!(race::<u8>(vec![Box::new(|| panic!("a test panic, expected"))], Duration::from_millis(10)), None);
    }
}

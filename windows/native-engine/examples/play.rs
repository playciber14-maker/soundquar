//! `cargo run --release --example play -- <m3u8 address or file:// is NOT supported> [start_seconds]`
//! Plays one HLS stream through the default sound device until it ends. For hand tests (needs a real device).
use native_engine::engine::{Engine, Status};
use native_engine::fetch::HttpFetcher;
use native_engine::retry::RetryPolicy;
use native_engine::sink::CpalSink;
use std::sync::{mpsc, Arc};

fn main() {
    let mut args = std::env::args().skip(1);
    let Some(url) = args.next() else { eprintln!("usage: play <m3u8 address> [start seconds]"); std::process::exit(2) };
    let start: f64 = args.next().and_then(|s| s.parse().ok()).unwrap_or(0.0);
    let policy = RetryPolicy::default();
    let sink = CpalSink::open().unwrap_or_else(|e| { eprintln!("no sound device: {e}"); std::process::exit(1) });
    let (tx, rx) = mpsc::channel();
    let engine = Engine::new(Arc::new(HttpFetcher::new(&policy)), Box::new(sink), policy, move |e| { let _ = tx.send(e); });
    engine.load(&url, start, true);
    let mut last = -10.0;
    for e in rx {
        if e.position - last >= 5.0 || e.status != Status::Playing { println!("{:?} {:.1}/{:.1} s {:?}", e.status, e.position, e.duration, e.error); last = e.position; }
        if matches!(e.status, Status::Ended | Status::Failed) { break; }
    }
}

//! A crossfade end to end: two engines with two fake sound outputs, a fake downloader serving the sine fixture, and a fake
//! device that pulls from both outputs and keeps what each one played.
use native_engine::duo::Duo;
use native_engine::engine::{Event, Status};
use native_engine::eq::Setting;
use native_engine::error::{EngineError, Result};
use native_engine::fetch::Fetcher;
use native_engine::retry::RetryPolicy;
use native_engine::sink::{RingPuller, RingSink, Sink};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const RATE: u32 = 44100;
const A: &str = "https://test.example/a/";
const B: &str = "https://test.example/b/";
const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/sine/");

#[derive(Default)]
struct Mem {
    files: Mutex<HashMap<String, Vec<u8>>>,
    delay: Mutex<HashMap<String, Duration>>,
}

impl Mem {
    fn new() -> Arc<Mem> {
        let m = Mem::default();
        for base in [A, B] {
            for name in ["index.m3u8", "init.mp4", "seg0.m4s", "seg1.m4s", "seg2.m4s", "seg3.m4s"] {
                m.files.lock().unwrap().insert(format!("{base}{name}"), std::fs::read(format!("{FIXTURE}{name}")).unwrap());
            }
        }
        Arc::new(m)
    }
}

impl Fetcher for Mem {
    fn get(&self, url: &str) -> Result<Vec<u8>> {
        if let Some(d) = self.delay.lock().unwrap().get(url) { std::thread::sleep(*d); }
        self.files.lock().unwrap().get(url).cloned().ok_or(EngineError::Http(404))
    }
}

/// What the fake device heard: per output, the samples it played; and the loudness of output 0 at the moment output 1 first made sound.
#[derive(Default)]
struct Heard {
    pcm: [Vec<f32>; 2],
    out0_when_in_starts: Option<f32>,
}

struct Rig {
    duo: Duo,
    events: Arc<Mutex<Vec<Event>>>,
    heard: Arc<Mutex<Heard>>,
    stop: Arc<AtomicBool>,
    device: Option<std::thread::JoinHandle<()>>,
}

impl Drop for Rig {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(d) = self.device.take() { let _ = d.join(); }
    }
}

fn rig(fetcher: Arc<dyn Fetcher>, second_output_fails: bool) -> Rig {
    let pullers: Arc<Mutex<Vec<RingPuller>>> = Arc::new(Mutex::new(Vec::new()));
    let made = Arc::new(Mutex::new(0usize));
    let (pl, mc) = (pullers.clone(), made.clone());
    let factory: native_engine::duo::SinkFactory = Box::new(move || {
        let mut n = mc.lock().unwrap();
        *n += 1;
        if second_output_fails && *n == 2 { return Err("no second device".to_string()); }
        let (sink, puller) = RingSink::new(RATE);
        pl.lock().unwrap().push(puller);
        Ok(Box::new(sink) as Box<dyn Sink>)
    });
    let events = Arc::new(Mutex::new(Vec::new()));
    let ev = events.clone();
    let policy = RetryPolicy { delays: vec![0.001, 0.001, 0.001], ..RetryPolicy::default() };
    let duo = Duo::new(fetcher, policy, factory, move |e| ev.lock().unwrap().push(e));
    let heard = Arc::new(Mutex::new(Heard::default()));
    let stop = Arc::new(AtomicBool::new(false));
    let (h, s2, ps) = (heard.clone(), stop.clone(), pullers);
    let frames_per_ms = RATE as usize * 4 / 1000;                  // the device runs 4 times faster than real time
    let device = std::thread::spawn(move || {
        let mut buf = vec![0f32; frames_per_ms * 2];
        while !s2.load(Ordering::Relaxed) {
            let list = ps.lock().unwrap().clone();
            for (i, p) in list.iter().enumerate().take(2) {
                let n = p.pull(&mut buf);
                if n > 0 {
                    let mut g = h.lock().unwrap();
                    if i == 1 && g.out0_when_in_starts.is_none() && buf[..n * 2].iter().any(|x| x.abs() > 1e-4) {
                        let tail = &g.pcm[0];
                        let from = tail.len().saturating_sub(8820);       // the last 0.1 s: longer than a period of the fixture's tone
                        let lvl = tail[from..].iter().fold(0f32, |m, x| m.max(x.abs()));
                        let frames0 = tail.len() / 2;
                        g.out0_when_in_starts = Some(lvl);
                    }
                    g.pcm[i].extend_from_slice(&buf[..n * 2]);
                }
            }
            std::thread::sleep(Duration::from_millis(1));
        }
    });
    Rig { duo, events, heard, stop, device: Some(device) }
}

impl Rig {
    fn wait(&self, what: &str, f: impl Fn(&[Event]) -> bool) -> Vec<Event> {
        let t0 = Instant::now();
        loop {
            let ev = self.events.lock().unwrap().clone();
            if f(&ev) { return ev; }
            assert!(t0.elapsed() < Duration::from_secs(20), "timeout waiting for {what}; events: {:?}", ev.iter().map(|e| (e.status, e.position as i64)).collect::<Vec<_>>());
            std::thread::sleep(Duration::from_millis(5));
        }
    }
    fn pcm(&self, i: usize) -> Vec<f32> { self.heard.lock().unwrap().pcm[i].clone() }
}

fn rms(s: &[f32]) -> f64 { (s.iter().map(|x| (*x as f64).powi(2)).sum::<f64>() / s.len().max(1) as f64).sqrt() }
fn peak(s: &[f32]) -> f32 { s.iter().fold(0f32, |m, x| m.max(x.abs())) }

#[test]
fn the_old_track_fades_out_and_the_new_one_fades_in_while_the_app_hears_only_the_new_one() {
    let mut r = rig(Mem::new(), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s of the first track", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    let before = r.events.lock().unwrap().len();
    r.duo.crossfade(&format!("{B}index.m3u8"), 1.5).unwrap();
    let ev = r.wait("the new track to end", |ev| ev.len() > before && ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));

    let after: Vec<&Event> = ev[before..].iter().collect();
    assert!(after.iter().all(|e| e.status != Status::Idle), "the stop of the old engine must not reach the app: {:?}", after.iter().map(|e| e.status).collect::<Vec<_>>());
    let playing: Vec<&&Event> = after.iter().filter(|e| e.status == Status::Playing).collect();
    assert!(playing.first().map(|e| e.position < 1.0).unwrap_or(false), "the first sound the app hears of is the NEW track's start");

    std::thread::sleep(Duration::from_millis(150));
    let (old, new) = (r.pcm(0), r.pcm(1));
    let rate = RATE as usize;
    // the old track: cut well before its 6 s end, and silent at its end
    assert!(old.len() / 2 > rate && old.len() / 2 < rate * 5, "old track played {} frames", old.len() / 2);
    let first_second = rms(&old[..rate]);
    assert!(first_second > 0.01, "the first track was audible");
    assert!(rms(&old[old.len() - 400..]) < first_second * 0.1, "the old track ends in silence");
    // the new track: starts from silence and plays to its end at full level
    assert!(rms(&new[..22050]) < rms(&new[new.len() / 2..]) * 0.4, "the new track rises from silence (its first quarter second is far below its steady level)");
    assert!(new.len() / 2 > rate * 5, "the new track played whole: {} frames", new.len() / 2);
    assert!(rms(&new[new.len() / 2..]) > rms(&new) * 0.8, "and then at full level");
    // equal power: while both play, the sum is not much louder than one of them
    assert!(peak(&old) <= 1.05 && peak(&new) <= 1.05);
}

#[test]
fn the_old_track_keeps_its_level_until_the_new_one_really_makes_sound() {
    let mem = Mem::new();
    mem.delay.lock().unwrap().insert(format!("{B}seg0.m4s"), Duration::from_millis(700));    // a slow start of the new track
    let mut r = rig(mem, false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s of the first track", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    let before = r.events.lock().unwrap().len();
    r.duo.crossfade(&format!("{B}index.m3u8"), 2.0).unwrap();
    r.wait("the new track playing", |ev| ev.len() > before && ev[before..].iter().any(|e| e.status == Status::Playing));
    std::thread::sleep(Duration::from_millis(100));
    let level = r.heard.lock().unwrap().out0_when_in_starts.expect("the new track started");
    let full = peak(&r.pcm(0)[RATE as usize..RATE as usize * 2]);      // the steady tone (the first 0.2 s of the fixture has a louder start)
    assert!(level > full * 0.8, "the old track was already faded ({level} of {full}) before the new one made a sound");
}

#[test]
fn without_a_second_sound_output_the_error_comes_back_and_the_first_track_plays_on() {
    let mut r = rig(Mem::new(), true);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("playing", |ev| ev.last().map(|e| e.status == Status::Playing).unwrap_or(false));
    assert!(r.duo.crossfade(&format!("{B}index.m3u8"), 1.0).is_err());
    r.wait("the first track to end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    let old = r.pcm(0);
    assert!(old.len() / 2 > RATE as usize * 5, "not cut: {} frames", old.len() / 2);
    assert!(rms(&old[old.len() / 2..]) > 0.01, "and not faded");
}

#[test]
fn a_crossfade_with_nothing_playing_is_a_plain_start() {
    let mut r = rig(Mem::new(), false);
    r.duo.crossfade(&format!("{A}index.m3u8"), 1.0).unwrap();
    r.wait("the track to end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    let pcm = r.pcm(0);
    assert!(pcm.len() / 2 > RATE as usize * 5);
    assert!(rms(&pcm[..4410]) > rms(&pcm) * 0.5, "a plain start has no fade-in (the first 0.1 s is already at level)");
}

#[test]
fn pause_pauses_both_and_play_brings_back_only_the_new_one() {
    let mut r = rig(Mem::new(), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    let before = r.events.lock().unwrap().len();
    r.duo.crossfade(&format!("{B}index.m3u8"), 3.0).unwrap();
    r.wait("new track playing", |ev| ev.len() > before && ev[before..].iter().any(|e| e.status == Status::Playing));
    r.duo.pause();
    std::thread::sleep(Duration::from_millis(100));
    let (n0, n1) = (r.pcm(0).len(), r.pcm(1).len());
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!((r.pcm(0).len(), r.pcm(1).len()), (n0, n1), "both are paused");
    r.duo.play();
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(r.pcm(0).len(), n0, "the old track, which was fading out, does not come back");
    assert!(r.pcm(1).len() > n1, "the new one plays on");
}

#[test]
fn a_plain_load_during_a_fade_silences_the_old_track_at_once() {
    let mut r = rig(Mem::new(), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    let before = r.events.lock().unwrap().len();
    r.duo.crossfade(&format!("{B}index.m3u8"), 4.0).unwrap();
    r.wait("new track playing", |ev| ev.len() > before && ev[before..].iter().any(|e| e.status == Status::Playing));
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    std::thread::sleep(Duration::from_millis(100));
    let n0 = r.pcm(0).len();
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(r.pcm(0).len(), n0, "the old engine stopped, it does not go on fading");
}

/// The next track's playlist comes only after `ms`: the seconds in which it is loading and the old one is heard alone.
fn slow_next(ms: u64) -> Arc<Mem> {
    let m = Mem::new();
    m.delay.lock().unwrap().insert(format!("{B}index.m3u8"), Duration::from_millis(ms));
    m
}

#[test]
fn a_pause_while_the_next_track_is_loading_gives_the_old_one_back_and_then_the_transition_goes_on() {
    let mut r = rig(slow_next(400), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    r.duo.crossfade(&format!("{B}index.m3u8"), 1.0).unwrap();
    r.duo.pause();
    std::thread::sleep(Duration::from_millis(100));
    let n0 = r.pcm(0).len();
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(r.pcm(0).len(), n0, "paused");
    r.duo.play();
    std::thread::sleep(Duration::from_millis(100));
    let back = r.pcm(0);
    assert!(back.len() > n0 + 4410, "the old track plays on: {} after {n0}", back.len());
    assert!(rms(&back[back.len() - 4410..]) > rms(&back[..n0]) * 0.7, "at its loudness");
    let before = r.events.lock().unwrap().len();
    r.wait("the new track to play to its end", |ev| ev[before..].last().map(|e| e.status == Status::Ended).unwrap_or(false));
    assert!(r.pcm(1).len() / 2 > RATE as usize * 5, "the whole new track was played");
}

#[test]
fn stay_drops_a_next_track_nobody_has_heard_and_the_old_one_plays_to_its_end() {
    let mut r = rig(slow_next(300), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    assert!(!r.duo.stay(), "nothing is on its way");
    r.duo.crossfade(&format!("{B}index.m3u8"), 1.0).unwrap();
    assert!(r.duo.stay());
    let before = r.events.lock().unwrap().len();
    r.duo.seek(2.0);
    r.wait("the old track to end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    let ev = r.events.lock().unwrap()[before..].to_vec();
    assert!(ev.iter().filter(|e| e.status == Status::Playing).all(|e| e.position >= 1.9), "commands and events are the old track's: {ev:?}");
    let old = r.pcm(0);
    assert!(rms(&old[old.len() * 3 / 4..old.len() * 7 / 8]) > 0.01, "not faded");
    assert!(r.pcm(1).iter().all(|x| x.abs() < 0.001), "the next track was never heard");
}

#[test]
fn stay_comes_too_late_when_the_next_track_sounds() {
    let mut r = rig(Mem::new(), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("1 s", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 1.0).unwrap_or(false));
    let before = r.events.lock().unwrap().len();
    r.duo.crossfade(&format!("{B}index.m3u8"), 1.0).unwrap();
    r.wait("new track playing", |ev| ev.len() > before && ev[before..].iter().any(|e| e.status == Status::Playing));
    assert!(!r.duo.stay());
    r.wait("the new track to end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    assert!(r.pcm(1).len() / 2 > RATE as usize * 5);
}

#[test]
fn an_old_track_that_ended_under_a_late_next_one_is_not_started_again_and_stay_tells_about_its_end() {
    let mut r = rig(slow_next(2500), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("4 s", |ev| ev.last().map(|e| e.status == Status::Playing && e.position > 4.0).unwrap_or(false));
    r.duo.crossfade(&format!("{B}index.m3u8"), 1.0).unwrap();
    std::thread::sleep(Duration::from_millis(1200));               // it ends (the device runs 4 times faster)
    let n0 = r.pcm(0).len();
    r.duo.pause();
    r.duo.play();
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!(r.pcm(0).len(), n0, "it does not play again from the start");
    let before = r.events.lock().unwrap().len();
    assert!(r.duo.stay());
    let ev = r.events.lock().unwrap()[before..].to_vec();
    assert_eq!(ev.first().map(|e| e.status), Some(Status::Ended), "the end nobody was told about: {ev:?}");
}

#[test]
fn the_equalizer_reaches_both_players_whenever_they_are_made() {
    let quiet = Setting::of(Some(&[-6.0; 10])).unwrap();
    let second = |pcm: &[f32], n: usize| rms(&pcm[RATE as usize * 2 * n..RATE as usize * 2 * (n + 1)]);
    // without it
    let mut r = rig(Mem::new(), false);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("the end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    let plain = r.pcm(0);
    // set before anything plays, then the second player is made by the crossfade
    let mut r = rig(Mem::new(), false);
    r.duo.set_equalizer(quiet);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("2 s", |ev| ev.last().map(|e| e.position > 2.3).unwrap_or(false));
    r.duo.crossfade(&format!("{B}index.m3u8"), 0.5).unwrap();
    r.wait("the new track to end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    for i in 0..2 {
        let db = 20.0 * (second(&r.pcm(i), 1) / second(&plain, 1)).log10();
        assert!((db + 6.0).abs() < 0.5, "player {i}: {db} dB instead of -6");
    }
    // switched off while it plays: as loud as without it from then on
    let mut r = rig(Mem::new(), false);
    r.duo.set_equalizer(quiet);
    r.duo.load(&format!("{A}index.m3u8"), 0.0, true).unwrap();
    r.wait("0.5 s", |ev| ev.last().map(|e| e.position > 0.4).unwrap_or(false));
    r.duo.set_equalizer(Setting::FLAT);
    r.wait("the end", |ev| ev.last().map(|e| e.status == Status::Ended).unwrap_or(false));
    let db = 20.0 * (second(&r.pcm(0), 4) / second(&plain, 4)).log10();
    assert!(db.abs() < 0.1, "off: {db} dB");
}

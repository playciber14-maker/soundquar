//! The engine end to end, without a network and without a sound card: a fake downloader serves the sine fixture
//! (a real HLS fMP4 made with ffmpeg, 6 s, 4 segments) and a fake device pulls the sound from the ring buffer.
use native_engine::decode::AacDecoder;
use native_engine::demux::{parse_init, parse_segment};
use native_engine::engine::{Engine, Event, Status};
use native_engine::error::{EngineError, Result};
use native_engine::fetch::Fetcher;
use native_engine::retry::RetryPolicy;
use native_engine::sink::RingSink;
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const BASE: &str = "https://test.example/sine/";
const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/sine/");

#[derive(Default)]
struct Mem {
    files: Mutex<HashMap<String, Vec<u8>>>,
    /// Errors to give (in order) before the real answer; an entry of `None` repeats forever.
    fail: Mutex<HashMap<String, (Vec<EngineError>, bool)>>,
    delay: Mutex<HashMap<String, Duration>>,
    hits: Mutex<HashMap<String, usize>>,
}

impl Mem {
    fn fixture() -> Arc<Mem> {
        let m = Mem::default();
        for name in ["index.m3u8", "init.mp4", "seg0.m4s", "seg1.m4s", "seg2.m4s", "seg3.m4s"] {
            m.files.lock().unwrap().insert(format!("{BASE}{name}"), std::fs::read(format!("{FIXTURE}{name}")).unwrap());
        }
        Arc::new(m)
    }
    fn hits(&self, name: &str) -> usize { *self.hits.lock().unwrap().get(&format!("{BASE}{name}")).unwrap_or(&0) }
}

impl Fetcher for Mem {
    fn get(&self, url: &str) -> Result<Vec<u8>> {
        *self.hits.lock().unwrap().entry(url.to_string()).or_insert(0) += 1;
        if let Some(d) = self.delay.lock().unwrap().get(url) { std::thread::sleep(*d); }
        if let Some((errs, forever)) = self.fail.lock().unwrap().get_mut(url) {
            if *forever { return Err(errs[0].clone()); }
            if !errs.is_empty() { return Err(errs.remove(0)); }
        }
        self.files.lock().unwrap().get(url).cloned().ok_or(EngineError::Http(404))
    }
}

struct Rig {
    engine: Engine,
    events: Arc<Mutex<Vec<Event>>>,
    pcm: Arc<Mutex<Vec<f32>>>,
    stop: Arc<AtomicBool>,
    device: Option<std::thread::JoinHandle<()>>,
}

impl Drop for Rig {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(d) = self.device.take() { let _ = d.join(); }
    }
}

fn fast_policy() -> RetryPolicy {
    RetryPolicy { delays: vec![0.001, 0.001, 0.001], ..RetryPolicy::default() }
}

/// `speed`: how many times faster than real time the fake device runs.
fn rig(fetcher: Arc<dyn Fetcher>, rate: u32, speed: usize) -> Rig {
    let (sink, puller) = RingSink::new(rate);
    let events = Arc::new(Mutex::new(Vec::new()));
    let ev = events.clone();
    let engine = Engine::new(fetcher, Box::new(sink), fast_policy(), move |e| ev.lock().unwrap().push(e));
    let pcm = Arc::new(Mutex::new(Vec::new()));
    let stop = Arc::new(AtomicBool::new(false));
    let (p, s2, out) = (pcm.clone(), stop.clone(), puller);
    let frames_per_ms = rate as usize * speed / 1000;
    let device = std::thread::spawn(move || {
        let mut buf = vec![0f32; frames_per_ms * 2];
        while !s2.load(Ordering::Relaxed) {
            let n = out.pull(&mut buf);
            if n > 0 { p.lock().unwrap().extend_from_slice(&buf[..n * 2]); }
            std::thread::sleep(Duration::from_millis(1));
        }
    });
    Rig { engine, events, pcm, stop, device: Some(device) }
}

impl Rig {
    fn wait(&self, what: &str, f: impl Fn(&[Event]) -> bool) -> Vec<Event> {
        let t0 = Instant::now();
        loop {
            let ev = self.events.lock().unwrap().clone();
            if f(&ev) { return ev; }
            assert!(t0.elapsed() < Duration::from_secs(15), "timeout waiting for {what}; events: {:?}", ev.iter().map(|e| e.status).collect::<Vec<_>>());
            std::thread::sleep(Duration::from_millis(5));
        }
    }
    fn wait_status(&self, s: Status) -> Vec<Event> { self.wait(&format!("{s:?}"), |ev| ev.last().map(|e| e.status) == Some(s)) }
    fn statuses(&self) -> Vec<Status> {
        let mut v: Vec<Status> = self.events.lock().unwrap().iter().map(|e| e.status).collect();
        v.dedup();
        v
    }
    fn pcm(&self) -> Vec<f32> { self.pcm.lock().unwrap().clone() }
}

/// The reference: the same segments decoded straight through the library.
fn reference() -> Vec<f32> {
    let init = parse_init(&std::fs::read(format!("{FIXTURE}init.mp4")).unwrap()).unwrap();
    let mut dec = AacDecoder::new(&init.asc).unwrap();
    let mut pcm = Vec::new();
    for i in 0..4 {
        let seg = std::fs::read(format!("{FIXTURE}seg{i}.m4s")).unwrap();
        let f = parse_segment(&seg, &init).unwrap();
        for fr in &f.frames { pcm.extend_from_slice(dec.decode(f.bytes(&seg, fr), fr.ts).unwrap()); }
    }
    pcm
}

fn url() -> String { format!("{BASE}index.m3u8") }

/// Power of the left channel at `hz` (a single DFT bin).
fn power(stereo: &[f32], rate: f64, hz: f64) -> f64 {
    let (mut re, mut im) = (0f64, 0f64);
    for (i, f) in stereo.chunks(2).enumerate() {
        let a = 2.0 * std::f64::consts::PI * hz * i as f64 / rate;
        re += f[0] as f64 * a.cos();
        im += f[0] as f64 * a.sin();
    }
    (re * re + im * im).sqrt() / (stereo.len() / 2) as f64
}

fn max_diff(a: &[f32], b: &[f32]) -> f32 { a.iter().zip(b).map(|(x, y)| (x - y).abs()).fold(0.0, f32::max) }

#[test]
fn plays_the_whole_stream_like_the_reference() {
    let r = rig(Mem::fixture(), 44100, 20);
    r.engine.load(&url(), 0.0, true);
    let ev = r.wait_status(Status::Ended);
    let want = reference();
    let got = r.pcm();
    assert_eq!(got.len(), want.len(), "sound length");
    assert_eq!(max_diff(&got, &want), 0.0, "same decoder, same samples");
    assert!(power(&got, 44100.0, 440.0) > 0.05 && power(&got, 44100.0, 1000.0) < 0.001, "a 440 Hz tone");
    let st = r.statuses();
    assert_eq!(st.first(), Some(&Status::Loading));
    assert!(st.contains(&Status::Playing));
    assert_eq!(st.last(), Some(&Status::Ended));
    let last = ev.last().unwrap();
    let want_dur = want.len() as f64 / 2.0 / 44100.0;
    assert!((last.duration - want_dur).abs() < 0.01, "{} vs {}", last.duration, want_dur);
    assert!((last.position - last.duration).abs() < 0.001);
    let pos: Vec<f64> = ev.iter().map(|e| e.position).collect();
    assert!(pos.windows(2).all(|w| w[1] + 1e-9 >= w[0]), "position never goes back: {pos:?}");
}

#[test]
fn a_master_playlist_is_followed() {
    let m = Mem::fixture();
    m.files.lock().unwrap().insert(format!("{BASE}master.m3u8"), b"#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=64000\nindex.m3u8\n".to_vec());
    let r = rig(m, 44100, 20);
    r.engine.load(&format!("{BASE}master.m3u8"), 0.0, true);
    r.wait_status(Status::Ended);
    assert_eq!(r.pcm().len(), reference().len());
}

#[test]
fn loaded_paused_stays_silent_until_play() {
    let r = rig(Mem::fixture(), 44100, 20);
    r.engine.load(&url(), 0.0, false);
    r.wait_status(Status::Paused);
    std::thread::sleep(Duration::from_millis(300));
    assert!(r.pcm().is_empty(), "no sound while paused");
    r.engine.play();
    r.wait_status(Status::Ended);
    assert_eq!(r.pcm().len(), reference().len());
}

#[test]
fn pause_in_the_middle_stops_the_sound_and_play_goes_on() {
    let r = rig(Mem::fixture(), 44100, 2);        // slow device so there is time to pause
    r.engine.load(&url(), 0.0, true);
    r.wait("some sound", |_| r.pcm().len() > 20_000);
    r.engine.pause();
    r.wait_status(Status::Paused);
    std::thread::sleep(Duration::from_millis(60));
    let n = r.pcm().len();
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!(r.pcm().len(), n, "no sound while paused");
    r.engine.play();
    r.wait_status(Status::Ended);
    assert_eq!(max_diff(&r.pcm(), &reference()), 0.0, "nothing lost or repeated around the pause");
}

#[test]
fn seek_lands_on_the_right_sample() {
    let want = reference();
    for t in [4.0f64, 0.5, 2.0, 5.9] {
        let r = rig(Mem::fixture(), 44100, 20);
        r.engine.load(&url(), 0.0, false);
        r.wait_status(Status::Paused);
        r.engine.seek(t);
        r.engine.play();
        r.wait_status(Status::Ended);
        let from = (t * 44100.0) as usize * 2;
        let got = r.pcm();
        assert_eq!(got.len(), want.len() - from, "length after seek to {t}");
        let d = max_diff(&got, &want[from..]);
        assert!(d < 1e-3, "seek to {t}: max difference {d}");
    }
}

#[test]
fn start_at_is_the_same_as_seeking() {
    let r = rig(Mem::fixture(), 44100, 20);
    r.engine.load(&url(), 4.0, true);
    r.wait_status(Status::Ended);
    let want = reference();
    let from = 4 * 44100 * 2;
    assert_eq!(r.pcm().len(), want.len() - from);
    assert!(max_diff(&r.pcm(), &want[from..]) < 1e-3);
}

#[test]
fn seek_while_playing_flushes_and_reports_the_new_place() {
    let r = rig(Mem::fixture(), 44100, 2);
    r.engine.load(&url(), 0.0, true);
    r.wait("sound", |_| r.pcm().len() > 40_000);
    let before = r.pcm().len();
    r.engine.seek(5.0);
    r.wait("a position near 5 s", |ev| ev.last().map(|e| e.position >= 5.0 && e.position < 5.5).unwrap_or(false));
    r.wait_status(Status::Ended);
    let tail = r.pcm().len() - before;
    assert!(tail < (1.2 * 44100.0) as usize * 2, "after a seek to 5 s about one second is left, got {tail} samples");
}

#[test]
fn seek_past_the_end_ends_the_track_and_play_restarts_it() {
    let r = rig(Mem::fixture(), 44100, 20);
    r.engine.load(&url(), 0.0, false);
    r.wait_status(Status::Paused);
    r.engine.seek(1000.0);
    r.engine.play();
    r.wait_status(Status::Ended);
    let first = r.pcm().len();
    assert!(first < 44100 * 2, "only the last bit plays, got {first}");
    r.events.lock().unwrap().clear();
    r.engine.play();                             // play after the end: from the start
    r.wait_status(Status::Ended);
    assert!(r.pcm().len() - first >= reference().len() - 2 * 1024 * 2, "the whole track plays again");
}

#[test]
fn volume_scales_the_sound() {
    let r = rig(Mem::fixture(), 44100, 20);
    r.engine.load(&url(), 0.0, false);
    r.wait_status(Status::Paused);
    r.engine.set_volume(0.5);
    std::thread::sleep(Duration::from_millis(20));
    r.engine.play();
    r.wait_status(Status::Ended);
    let want: Vec<f32> = reference().iter().map(|x| x * 0.5).collect();
    assert!(max_diff(&r.pcm(), &want) < 1e-6);
}

#[test]
fn a_sound_card_at_48000_gets_resampled_sound_of_the_same_pitch() {
    let r = rig(Mem::fixture(), 48000, 20);
    r.engine.load(&url(), 0.0, true);
    r.wait_status(Status::Ended);
    let got = r.pcm();
    let frames = got.len() / 2;
    let want_frames = reference().len() as f64 / 2.0 / 44100.0 * 48000.0;
    assert!((frames as f64 - want_frames).abs() < 1500.0, "{frames} vs {want_frames}");
    assert!(power(&got, 48000.0, 440.0) > 0.05 && power(&got, 48000.0, 1000.0) < 0.002);
}

#[test]
fn a_missing_stream_fails_at_once_without_retries() {
    let m = Mem::fixture();
    let r = rig(m.clone(), 44100, 20);
    r.engine.load(&format!("{BASE}nope.m3u8"), 0.0, true);
    let ev = r.wait_status(Status::Failed);
    let e = ev.last().unwrap().error.clone().expect("error info");
    assert!(e.permanent, "{e:?}");
    assert_eq!(m.hits("nope.m3u8"), 1);
}

#[test]
fn temporary_errors_are_retried_and_the_track_plays() {
    let m = Mem::fixture();
    m.fail.lock().unwrap().insert(url(), (vec![EngineError::Http(500), EngineError::Network("reset".into())], false));
    m.fail.lock().unwrap().insert(format!("{BASE}seg1.m4s"), (vec![EngineError::Http(503)], false));
    let r = rig(m.clone(), 44100, 20);
    r.engine.load(&url(), 0.0, true);
    r.wait_status(Status::Ended);
    assert_eq!(m.hits("index.m3u8"), 3);
    assert_eq!(m.hits("seg1.m4s"), 2);
    assert_eq!(r.pcm().len(), reference().len());
}

#[test]
fn a_segment_that_never_comes_fails_after_four_tries_and_is_not_permanent() {
    let m = Mem::fixture();
    m.fail.lock().unwrap().insert(format!("{BASE}seg2.m4s"), (vec![EngineError::Http(500)], true));
    let r = rig(m.clone(), 44100, 20);
    r.engine.load(&url(), 0.0, true);
    let ev = r.wait_status(Status::Failed);
    assert_eq!(m.hits("seg2.m4s"), 4);
    let e = ev.last().unwrap().error.clone().unwrap();
    assert!(!e.permanent, "{e:?}");
    assert!(ev.last().unwrap().position < 6.0);
}

#[test]
fn a_forbidden_segment_is_permanent_and_tried_once() {
    let m = Mem::fixture();
    m.fail.lock().unwrap().insert(format!("{BASE}seg1.m4s"), (vec![EngineError::Http(403)], true));
    let r = rig(m.clone(), 44100, 20);
    r.engine.load(&url(), 0.0, true);
    let ev = r.wait_status(Status::Failed);
    assert_eq!(m.hits("seg1.m4s"), 1);
    assert!(ev.last().unwrap().error.clone().unwrap().permanent);
}

#[test]
fn encrypted_and_live_playlists_fail_as_unsupported() {
    for (name, text) in [
        ("enc.m3u8", "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:2.0,\nseg0.m4s\n#EXT-X-ENDLIST\n"),
        ("live.m3u8", "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:2.0,\nseg0.m4s\n"),
    ] {
        let m = Mem::fixture();
        m.files.lock().unwrap().insert(format!("{BASE}{name}"), text.as_bytes().to_vec());
        let r = rig(m, 44100, 20);
        r.engine.load(&format!("{BASE}{name}"), 0.0, true);
        let ev = r.wait_status(Status::Failed);
        let e = ev.last().unwrap().error.clone().unwrap();
        assert!(e.permanent && e.message.contains("unsupported"), "{name}: {e:?}");
    }
}

#[test]
fn a_slow_segment_shows_buffering_and_then_plays_on() {
    let m = Mem::fixture();
    m.delay.lock().unwrap().insert(format!("{BASE}seg2.m4s"), Duration::from_millis(600));
    let r = rig(m, 44100, 20);
    r.engine.load(&url(), 0.0, true);
    r.wait_status(Status::Ended);
    let st = r.statuses();
    assert!(st.windows(2).any(|w| w == [Status::Buffering, Status::Playing]), "{st:?}");
    assert_eq!(r.pcm().len(), reference().len());
}

#[test]
fn loading_another_stream_drops_the_old_one() {
    let m = Mem::fixture();
    let r = rig(m, 44100, 2);
    r.engine.load(&url(), 0.0, true);
    r.wait("some sound", |_| r.pcm().len() > 10_000);
    r.engine.load(&format!("{BASE}nope.m3u8"), 0.0, true);
    r.wait_status(Status::Failed);
    let n = r.pcm().len();
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!(r.pcm().len(), n, "the old stream makes no more sound");
    assert!(!r.statuses().contains(&Status::Ended));
}

#[test]
fn stop_goes_idle_and_silent() {
    let r = rig(Mem::fixture(), 44100, 2);
    r.engine.load(&url(), 0.0, true);
    r.wait("some sound", |_| r.pcm().len() > 10_000);
    r.engine.stop();
    r.wait_status(Status::Idle);
    let n = r.pcm().len();
    std::thread::sleep(Duration::from_millis(150));
    assert_eq!(r.pcm().len(), n);
}

#[test]
fn a_broken_init_segment_fails_without_a_panic() {
    let m = Mem::fixture();
    m.files.lock().unwrap().insert(format!("{BASE}init.mp4"), vec![0, 0, 0, 8, b'f', b't', b'y', b'p']);
    let r = rig(m, 44100, 20);
    r.engine.load(&url(), 0.0, true);
    r.wait_status(Status::Failed);
}

#[test]
fn garbage_segments_fail_instead_of_playing_noise_for_ever() {
    let m = Mem::fixture();
    m.files.lock().unwrap().insert(format!("{BASE}seg1.m4s"), vec![0xAB; 5000]);
    let r = rig(m, 44100, 20);
    r.engine.load(&url(), 0.0, true);
    r.wait_status(Status::Failed);
}

#[test]
fn a_segment_whose_audio_data_is_broken_fails_after_a_few_bad_frames() {
    let m = Mem::fixture();
    let mut seg = std::fs::read(format!("{FIXTURE}seg1.m4s")).unwrap();
    let n = seg.len();
    for b in &mut seg[n / 4..] { *b = 0x55; }            // structure (styp/sidx/moof) stays, the AAC data is destroyed
    m.files.lock().unwrap().insert(format!("{BASE}seg1.m4s"), seg);
    let r = rig(m, 44100, 20);
    r.engine.load(&url(), 0.0, true);
    let ev = r.wait_status(Status::Failed);
    assert!(!ev.last().unwrap().error.clone().unwrap().permanent);
}

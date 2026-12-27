//! The playback engine: one worker thread that owns the stream, the decoder and the sound output.
//!
//! `load(url)` downloads the playlist and the init segment, then the segments one by one (a few ahead), decodes the AAC frames
//! and pushes the sound to the `Sink`. Commands: play, pause, seek, volume, stop. The engine reports a `Status`, the position and the
//! duration through the event callback (on every change and twice a second while playing). It knows nothing about SoundCloud:
//! the stream address and what to do after a failure (a fresh address, the next track, the site) are the caller's business.
use crate::decode::AacDecoder;
use crate::demux::{self, InitInfo, SegmentFrames};
use crate::eq::Setting;
use crate::error::{EngineError, Result};
use crate::fetch::Fetcher;
use crate::hls::{self, MediaPlaylist, Playlist};
use crate::resample::Resampler;
use crate::retry::{self, RetryPolicy};
use crate::sink::Sink;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender, SyncSender};
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Idle,
    Loading,
    Playing,
    Paused,
    /// Playing, but the sound ran out and the next segment has not arrived.
    Buffering,
    Ended,
    Failed,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ErrorInfo {
    pub message: String,
    /// Retrying cannot help (see `EngineError::is_permanent`).
    pub permanent: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Event {
    pub status: Status,
    /// Seconds.
    pub position: f64,
    /// Seconds, 0 until the playlist is known.
    pub duration: f64,
    pub error: Option<ErrorInfo>,
}

enum Cmd {
    Load { url: String, start_at: f64, autoplay: bool, fade_in: f64 },
    FadeOut(f64),
    Play,
    Pause,
    Seek(f64),
    Volume(f32),
    Equalizer(Setting),
    Stop,
    Shutdown,
}

enum Feed {
    Opened { playlist: Arc<MediaPlaylist>, init: InitInfo },
    Segment { bytes: Vec<u8> },
    Done,
    Failed(EngineError),
}

pub struct Engine {
    tx: Sender<Cmd>,
    thread: Option<JoinHandle<()>>,
}

impl Engine {
    pub fn new(fetcher: Arc<dyn Fetcher>, sink: Box<dyn Sink>, policy: RetryPolicy, on_event: impl Fn(Event) + Send + 'static) -> Engine {
        let (tx, rx) = mpsc::channel();
        let thread = std::thread::Builder::new()
            .name("sq-engine".into())
            .spawn(move || Worker::new(fetcher, sink, policy, Box::new(on_event)).run(rx))
            .expect("engine thread");
        Engine { tx, thread: Some(thread) }
    }

    /// Starts a stream (the old one stops at once). `start_at` in seconds; `autoplay` false loads it paused.
    pub fn load(&self, url: &str, start_at: f64, autoplay: bool) { let _ = self.tx.send(Cmd::Load { url: url.to_string(), start_at, autoplay, fade_in: 0.0 }); }
    /// Like `load`, but the sound rises from silence over `fade_in` seconds of what is really played (the start of a crossfade).
    pub fn load_fading(&self, url: &str, start_at: f64, autoplay: bool, fade_in: f64) { let _ = self.tx.send(Cmd::Load { url: url.to_string(), start_at, autoplay, fade_in }); }
    /// The sound falls to silence over `seconds`, then the engine stops by itself (the end of a crossfade).
    pub fn fade_out(&self, seconds: f64) { let _ = self.tx.send(Cmd::FadeOut(seconds)); }
    /// A handle that can only fade this engine out; it may be kept by whoever has to start the fade later, from any thread.
    pub fn fader(&self) -> Fader { Fader { tx: self.tx.clone() } }
    pub fn play(&self) { let _ = self.tx.send(Cmd::Play); }
    pub fn pause(&self) { let _ = self.tx.send(Cmd::Pause); }
    pub fn seek(&self, seconds: f64) { let _ = self.tx.send(Cmd::Seek(seconds)); }
    pub fn set_volume(&self, v: f32) { let _ = self.tx.send(Cmd::Volume(v)); }
    pub fn set_equalizer(&self, s: Setting) { let _ = self.tx.send(Cmd::Equalizer(s)); }
    pub fn stop(&self) { let _ = self.tx.send(Cmd::Stop); }
}

/// See `Engine::fader`.
#[derive(Clone)]
pub struct Fader { tx: Sender<Cmd> }

impl Fader {
    pub fn fade_out(&self, seconds: f64) { let _ = self.tx.send(Cmd::FadeOut(seconds)); }
}

impl Drop for Engine {
    fn drop(&mut self) {
        let _ = self.tx.send(Cmd::Shutdown);
        if let Some(t) = self.thread.take() { let _ = t.join(); }
    }
}

/// How much sound is kept ready in the sink (seconds), and how many segments the downloader runs ahead.
const BUFFER_SECONDS: f64 = 3.0;
const SEGMENTS_AHEAD: usize = 2;
/// Frames decoded before the wanted place after a seek, so the decoder's overlap state is right (checked against ffmpeg in E1).
const PRE_ROLL_FRAMES: usize = 2;
const MAX_BAD_FRAMES: u32 = 5;
const EMIT_EVERY: Duration = Duration::from_millis(500);

// ---- downloading (runs on its own threads) ------------------------------------------------------

fn get_with_retry(fetcher: &dyn Fetcher, policy: &RetryPolicy, cancel: &AtomicBool, url: &str) -> Result<Vec<u8>> {
    retry::run(policy, &mut |d| std::thread::sleep(d), &|| cancel.load(Ordering::Relaxed), &mut |_| fetcher.get(url))
}

fn open_stream(fetcher: &dyn Fetcher, policy: &RetryPolicy, cancel: &AtomicBool, url: &str) -> Result<(Arc<MediaPlaylist>, InitInfo)> {
    let mut address = url.to_string();
    for _ in 0..2 {
        let text = String::from_utf8(get_with_retry(fetcher, policy, cancel, &address)?).map_err(|_| EngineError::Format("playlist is not text".into()))?;
        match hls::parse(&text, &address)? {
            Playlist::Master(v) => address = hls::best_variant(&v).ok_or_else(|| EngineError::Format("empty master playlist".into()))?.url.clone(),
            Playlist::Media(m) => {
                let map = m.map.clone().ok_or_else(|| EngineError::Unsupported("no init segment (EXT-X-MAP)".into()))?;
                let init = demux::parse_init(&get_with_retry(fetcher, policy, cancel, &map)?)?;
                return Ok((Arc::new(m), init));
            }
        }
    }
    Err(EngineError::Format("playlist leads to another playlist twice".into()))
}

fn send(tx: &SyncSender<Feed>, cancel: &AtomicBool, mut msg: Feed) -> bool {
    // a full channel is the look-ahead limit; a dropped receiver or a cancel ends the thread
    loop {
        if cancel.load(Ordering::Relaxed) { return false; }
        match tx.try_send(msg) {
            Ok(()) => return true,
            Err(mpsc::TrySendError::Full(m)) => { msg = m; std::thread::sleep(Duration::from_millis(10)); }
            Err(mpsc::TrySendError::Disconnected(_)) => return false,
        }
    }
}

fn feed_segments(fetcher: &dyn Fetcher, policy: &RetryPolicy, cancel: &AtomicBool, tx: &SyncSender<Feed>, playlist: &MediaPlaylist, from: usize) {
    for seg in playlist.segments.iter().skip(from) {
        match get_with_retry(fetcher, policy, cancel, &seg.url) {
            Ok(bytes) => { if !send(tx, cancel, Feed::Segment { bytes }) { return; } }
            Err(EngineError::Cancelled) => return,
            Err(e) => { send(tx, cancel, Feed::Failed(e)); return; }
        }
    }
    send(tx, cancel, Feed::Done);
}

// ---- the worker ---------------------------------------------------------------------------------

struct Cur {
    bytes: Vec<u8>,
    frames: SegmentFrames,
    next: usize,
}

struct Session {
    url: String,
    cancel: Arc<AtomicBool>,
    rx: Receiver<Feed>,
    playlist: Option<Arc<MediaPlaylist>>,
    init: Option<InitInfo>,
    dec: Option<AacDecoder>,
    rs: Option<Resampler>,
    cur: Option<Cur>,
    feed_done: bool,
    /// Where the next segment that arrives must start (set at load and after a seek).
    target: Option<f64>,
    /// Sound frames to cut from the start of the next frame that is output (the part of a frame before the target).
    trim_frames: usize,
    /// Stream position of the sink's frame 0.
    base_pos: f64,
    bad_frames: u32,
    error: Option<ErrorInfo>,
}

impl Drop for Session {
    fn drop(&mut self) { self.cancel.store(true, Ordering::Relaxed); }
}

struct Worker {
    fetcher: Arc<dyn Fetcher>,
    sink: Box<dyn Sink>,
    policy: RetryPolicy,
    on_event: Box<dyn Fn(Event) + Send>,
    sess: Option<Session>,
    wanted_playing: bool,
    status: Status,
    ended: bool,
    last_emit: Instant,
    last_pos: f64,
    /// Set by a fade-out: the engine stops itself when this many frames have been played (or the stream ends first).
    fade_stop: Option<u64>,
}

impl Worker {
    fn new(fetcher: Arc<dyn Fetcher>, sink: Box<dyn Sink>, policy: RetryPolicy, on_event: Box<dyn Fn(Event) + Send>) -> Worker {
        Worker { fetcher, sink, policy, on_event, sess: None, wanted_playing: true, status: Status::Idle, ended: false, last_emit: Instant::now(), last_pos: 0.0, fade_stop: None }
    }

    fn run(mut self, rx: Receiver<Cmd>) {
        loop {
            let idle = self.sess.is_none();
            let cmd = if idle { rx.recv_timeout(Duration::from_millis(100)) } else { rx.try_recv().map_err(|e| match e { mpsc::TryRecvError::Empty => RecvTimeoutError::Timeout, mpsc::TryRecvError::Disconnected => RecvTimeoutError::Disconnected }) };
            match cmd {
                Ok(Cmd::Shutdown) | Err(RecvTimeoutError::Disconnected) => return,
                Ok(c) => { self.command(c); continue; }
                Err(RecvTimeoutError::Timeout) => {}
            }
            let worked = self.pump();
            self.update_status();
            self.finish_fade();
            if !worked { std::thread::sleep(Duration::from_millis(5)); }
        }
    }

    /// The end of a fade-out: everything that was to be heard has been played.
    fn finish_fade(&mut self) {
        if let Some(t) = self.fade_stop {
            if self.ended || self.sink.played_frames() >= t { self.command(Cmd::Stop); }
        }
    }

    fn duration(&self) -> f64 {
        self.sess.as_ref().and_then(|s| s.playlist.as_ref()).map(|p| p.total_duration()).unwrap_or(0.0)
    }

    fn position(&self) -> f64 {
        let Some(s) = &self.sess else { return 0.0 };
        if self.ended { return self.duration(); }
        let p = s.base_pos + self.sink.played_frames() as f64 / self.sink.rate() as f64;
        let d = self.duration();
        if d > 0.0 { p.min(d) } else { p }
    }

    fn emit(&mut self) {
        let pos = self.position();
        let error = self.sess.as_ref().and_then(|s| s.error.clone());
        self.last_emit = Instant::now();
        self.last_pos = pos;
        (self.on_event)(Event { status: self.status, position: pos, duration: self.duration(), error });
    }

    fn update_status(&mut self) {
        let next = match &self.sess {
            None => if self.status == Status::Idle { Status::Idle } else { self.status },
            Some(s) if s.error.is_some() => Status::Failed,
            Some(s) if s.playlist.is_none() => Status::Loading,
            Some(_) if self.ended => Status::Ended,
            Some(_) if !self.wanted_playing => Status::Paused,
            Some(s) => if self.sink.buffered_frames() == 0 && !(s.feed_done && s.cur.is_none()) { Status::Buffering } else { Status::Playing },
        };
        // the end: everything decoded and played
        if let Some(s) = &self.sess {
            if s.playlist.is_some() && s.error.is_none() && s.feed_done && s.cur.is_none() && self.sink.buffered_frames() == 0 && !self.ended && self.wanted_playing {
                self.ended = true;
                self.status = Status::Ended;
                self.emit();
                return;
            }
        }
        let changed = next != self.status;
        self.status = next;
        let ticking = matches!(self.status, Status::Playing | Status::Buffering) && self.last_emit.elapsed() >= EMIT_EVERY;
        if changed || ticking { self.emit(); }
    }

    // ---- commands ----

    fn command(&mut self, c: Cmd) {
        match c {
            Cmd::Load { url, start_at, autoplay, fade_in } => self.load(url, start_at, autoplay, fade_in),
            Cmd::FadeOut(seconds) => {
                let seconds = if seconds.is_finite() { seconds.max(0.0) } else { 0.0 };
                if self.sess.is_none() || self.ended || seconds == 0.0 { self.command(Cmd::Stop); return; }
                let from = self.sink.gain();
                self.sink.set_gain_ramp(from, 0.0, seconds);
                self.fade_stop = Some(self.sink.played_frames() + (seconds * self.sink.rate() as f64) as u64);
            }
            Cmd::Play => {
                self.wanted_playing = true;
                self.sink.set_paused(false);
                if self.ended { self.seek(0.0); }
                self.update_status();
            }
            Cmd::Pause => {
                self.wanted_playing = false;
                self.sink.set_paused(true);
                self.update_status();
            }
            Cmd::Seek(t) => { self.seek(t); self.update_status(); }
            Cmd::Volume(v) => self.sink.set_volume(v),
            Cmd::Equalizer(s) => self.sink.set_equalizer(&s),
            Cmd::Stop => {
                self.sess = None;
                self.fade_stop = None;
                self.sink.flush();
                self.ended = false;
                self.status = Status::Idle;
                self.emit();
            }
            Cmd::Shutdown => {}
        }
    }

    fn load(&mut self, url: String, start_at: f64, autoplay: bool, fade_in: f64) {
        self.sess = None;                                       // drops the old session: its threads stop
        self.fade_stop = None;
        self.sink.flush();
        self.sink.set_gain_ramp(0.0, 1.0, if fade_in.is_finite() { fade_in.max(0.0) } else { 0.0 });   // 0 seconds: full gain at once
        self.ended = false;
        self.wanted_playing = autoplay;
        self.sink.set_paused(!autoplay);
        let start_at = if start_at.is_finite() { start_at.max(0.0) } else { 0.0 };
        let cancel = Arc::new(AtomicBool::new(false));
        let (tx, rx) = mpsc::sync_channel::<Feed>(SEGMENTS_AHEAD);
        let (f, p, c, u) = (self.fetcher.clone(), self.policy.clone(), cancel.clone(), url.clone());
        std::thread::spawn(move || {
            match open_stream(&*f, &p, &c, &u) {
                Err(EngineError::Cancelled) => {}
                Err(e) => { send(&tx, &c, Feed::Failed(e)); }
                Ok((playlist, init)) => {
                    let from = playlist.locate(start_at).index;
                    if !send(&tx, &c, Feed::Opened { playlist: playlist.clone(), init }) { return; }
                    feed_segments(&*f, &p, &c, &tx, &playlist, from);
                }
            }
        });
        self.sess = Some(Session { url, cancel, rx, playlist: None, init: None, dec: None, rs: None, cur: None, feed_done: false, target: Some(start_at), trim_frames: 0, base_pos: start_at, bad_frames: 0, error: None });
        self.status = Status::Loading;
        self.emit();
    }

    fn seek(&mut self, t: f64) {
        let t = if t.is_finite() { t.max(0.0) } else { 0.0 };
        let Some(s) = &self.sess else { return };
        let Some(playlist) = s.playlist.clone() else {          // still opening: start again from the new place
            let (url, play) = (s.url.clone(), self.wanted_playing);
            self.load(url, t, play, 0.0);
            return;
        };
        let t = t.min(playlist.total_duration());
        let s = self.sess.as_mut().expect("checked");
        s.cancel.store(true, Ordering::Relaxed);                // the old downloader stops
        let cancel = Arc::new(AtomicBool::new(false));
        let (tx, rx) = mpsc::sync_channel::<Feed>(SEGMENTS_AHEAD);
        let (f, p, c, pl) = (self.fetcher.clone(), self.policy.clone(), cancel.clone(), playlist.clone());
        let from = playlist.locate(t).index;
        std::thread::spawn(move || feed_segments(&*f, &p, &c, &tx, &pl, from));
        s.cancel = cancel;
        s.rx = rx;
        s.cur = None;
        s.feed_done = false;
        s.error = None;
        s.target = Some(t);
        s.trim_frames = 0;
        s.base_pos = t;
        s.bad_frames = 0;
        if let Some(r) = s.dec.as_mut() { let _ = r.reset(); }
        if let (Some(i), true) = (&s.init, s.rs.is_some()) { s.rs = Some(Resampler::new(i.sample_rate, self.sink.rate())); }
        self.sink.flush();
        self.ended = false;
    }

    // ---- decoding ----

    /// Does one piece of work (takes a message, decodes a frame). Returns whether it did anything.
    fn pump(&mut self) -> bool {
        let want_frames = (BUFFER_SECONDS * self.sink.rate() as f64) as usize;
        let buffered = self.sink.buffered_frames();
        let Some(s) = self.sess.as_mut() else { return false };
        if s.error.is_some() { return false; }

        if s.cur.is_none() {
            if s.feed_done { return false; }
            if s.playlist.is_some() && buffered >= want_frames { return false; }
            match s.rx.recv_timeout(Duration::from_millis(5)) {
                Ok(Feed::Opened { playlist, init }) => {
                    match AacDecoder::new(&init.asc) {
                        Ok(d) => {
                            let rate = self.sink.rate();
                            s.rs = (init.sample_rate != rate).then(|| Resampler::new(init.sample_rate, rate));
                            s.dec = Some(d);
                            s.init = Some(init);
                            s.playlist = Some(playlist);
                        }
                        Err(e) => s.error = Some(ErrorInfo { permanent: e.is_permanent(), message: e.to_string() }),
                    }
                    true
                }
                Ok(Feed::Segment { bytes }) => {
                    let Some(init) = s.init.clone() else { return true };
                    match demux::parse_segment(&bytes, &init) {
                        Ok(frames) => {
                            let mut next = 0;
                            if let Some(t) = s.target.take() {
                                let target_ts = (t * init.timescale as f64) as u64 + init.start_skip;
                                next = frames.frame_at(target_ts);
                                if next < frames.frames.len() {
                                    let f = frames.frames[next];
                                    s.trim_frames = ((target_ts.saturating_sub(f.ts)) as f64 * init.sample_rate as f64 / init.timescale as f64) as usize;
                                    // decoder warm-up: the frames just before the target are decoded and thrown away
                                    if let Some(dec) = s.dec.as_mut() {
                                        for k in next.saturating_sub(PRE_ROLL_FRAMES)..next {
                                            let fr = frames.frames[k];
                                            let _ = dec.decode(frames.bytes(&bytes, &fr), fr.ts);
                                        }
                                    }
                                }
                            }
                            s.cur = Some(Cur { bytes, frames, next });
                        }
                        Err(e) => s.error = Some(ErrorInfo { permanent: e.is_permanent(), message: e.to_string() }),
                    }
                    true
                }
                Ok(Feed::Done) => { s.feed_done = true; true }
                Ok(Feed::Failed(e)) => { s.error = Some(ErrorInfo { permanent: e.is_permanent(), message: e.to_string() }); true }
                Err(RecvTimeoutError::Timeout) => false,
                Err(RecvTimeoutError::Disconnected) => { s.feed_done = true; false }
            }
        } else {
            if buffered >= want_frames { return false; }
            let cur = s.cur.as_mut().expect("checked");
            if cur.next >= cur.frames.frames.len() { s.cur = None; return true; }
            let fr = cur.frames.frames[cur.next];
            cur.next += 1;
            let dec = s.dec.as_mut().expect("opened");
            let mono = dec.info.channels == 1;
            match dec.decode(cur.frames.bytes(&cur.bytes, &fr), fr.ts) {
                Ok(samples) => {
                    s.bad_frames = 0;
                    let stereo: Vec<f32> = if mono { samples.iter().flat_map(|x| [*x, *x]).collect() } else { samples.to_vec() };
                    let start = (s.trim_frames * 2).min(stereo.len());
                    s.trim_frames = 0;
                    let out = &stereo[start..];
                    match s.rs.as_mut() {
                        Some(r) => { let mut v = Vec::with_capacity(out.len() * 2); r.process(out, &mut v); self.sink.push(&v); }
                        None => self.sink.push(out),
                    }
                }
                Err(e) => {
                    s.bad_frames += 1;
                    if s.bad_frames > MAX_BAD_FRAMES { s.error = Some(ErrorInfo { permanent: false, message: e.to_string() }); }
                }
            }
            true
        }
    }
}

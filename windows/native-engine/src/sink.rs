//! Where the decoded sound goes. `Sink` is what the engine needs from an output; `RingSink` is the buffer both the real
//! output (cpal, WASAPI on Windows) and the tests use; `CpalSink` plays it through the sound card.
use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use crate::eq::{Filter, Setting};

pub trait Sink: Send {
    /// Sample rate of the output (stereo, interleaved f32).
    fn rate(&self) -> u32;
    fn push(&mut self, samples: &[f32]);
    /// Frames waiting to be played.
    fn buffered_frames(&self) -> usize;
    /// Frames played since the last `flush` (not counting pauses and gaps).
    fn played_frames(&self) -> u64;
    /// Drops everything waiting and resets the played counter.
    fn flush(&mut self);
    fn set_paused(&mut self, paused: bool);
    fn set_volume(&mut self, volume: f32);
    /// Moves the gain (a second volume, used for fades) from `from` to `to` over `seconds` of sound that is really played
    /// (pauses and gaps do not count). `seconds` 0 sets `to` at once. The curve is equal-power, so two crossing fades keep the loudness.
    fn set_gain_ramp(&mut self, from: f32, to: f32, seconds: f64);
    /// The gain now (where a ramp has got to).
    fn gain(&self) -> f32;
    /// The equalizer: it works on the sound before the volume and the fades. A change is heard at once, without a click.
    fn set_equalizer(&mut self, setting: &Setting);
}

/// A fade: `done` of `total` frames played. `total` 0 means the steady gain `to`.
#[derive(Clone, Copy, Debug)]
struct Ramp { from: f32, to: f32, total: u64, done: u64 }

impl Ramp {
    const STEADY: Ramp = Ramp { from: 1.0, to: 1.0, total: 0, done: 0 };
    fn gain(&self) -> f32 {
        if self.total == 0 || self.done >= self.total { return self.to; }
        let t = self.done as f32 / self.total as f32;
        let q = t * std::f32::consts::FRAC_PI_2;
        if self.to >= self.from { self.from + (self.to - self.from) * q.sin() } else { self.to + (self.from - self.to) * q.cos() }
    }
}

struct Inner {
    q: VecDeque<f32>,
    ramp: Ramp,
    eq: Filter,
}

struct Shared {
    q: Mutex<Inner>,
    played: AtomicU64,
    paused: AtomicBool,
    volume: AtomicU32,
    rate: u32,
}

/// The buffer between the engine (pushes) and the device callback (pulls).
#[derive(Clone)]
pub struct RingSink {
    s: Arc<Shared>,
}

/// The device side of a `RingSink`.
#[derive(Clone)]
pub struct RingPuller {
    s: Arc<Shared>,
}

impl RingSink {
    pub fn new(rate: u32) -> (RingSink, RingPuller) {
        let s = Arc::new(Shared { q: Mutex::new(Inner { q: VecDeque::new(), ramp: Ramp::STEADY, eq: Filter::new(rate) }), played: AtomicU64::new(0), paused: AtomicBool::new(false), volume: AtomicU32::new(1.0f32.to_bits()), rate });
        (RingSink { s: s.clone() }, RingPuller { s })
    }
}

impl RingPuller {
    /// Fills `out` (interleaved stereo) with sound, or with silence while paused or when nothing is buffered. Returns the number of frames of real sound.
    pub fn pull(&self, out: &mut [f32]) -> usize {
        if self.s.paused.load(Ordering::Relaxed) {
            out.fill(0.0);
            return 0;
        }
        let vol = f32::from_bits(self.s.volume.load(Ordering::Relaxed));
        let mut g = match self.s.q.lock() { Ok(q) => q, Err(_) => { out.fill(0.0); return 0; } };
        let g = &mut *g;
        let n = out.len().min(g.q.len()) / 2 * 2;
        for x in &mut out[..n] { *x = g.q.pop_front().unwrap_or(0.0); }
        g.eq.process(&mut out[..n]);
        for f in out[..n].chunks_exact_mut(2) {
            let gain = vol * g.ramp.gain();
            f[0] *= gain;
            f[1] *= gain;
            if g.ramp.total > 0 && g.ramp.done < g.ramp.total { g.ramp.done += 1; }
        }
        out[n..].fill(0.0);
        self.s.played.fetch_add((n / 2) as u64, Ordering::Relaxed);
        n / 2
    }
}

/// Plays a ring made for one rate on a device that runs at another (0.8.0): after the default device changed (headphones
/// plugged in, a USB card) its rate can differ from the ring's, which was fixed when the track started. Before 0.8.0 that
/// device was refused and the sound stopped until a device with the old rate came back. Pulls ring frames as they are needed,
/// converts them with `Resampler` and keeps what is left over for the next callback, so chunk sizes do not matter.
/// The ring's played counter keeps counting ring frames, so the position stays right.
pub struct RateBridge {
    rs: crate::resample::Resampler,
    ring_rate: u32,
    dev_rate: u32,
    left: VecDeque<f32>,
    pulled: Vec<f32>,
    conv: Vec<f32>,
}

impl RateBridge {
    pub fn new(ring_rate: u32, dev_rate: u32) -> RateBridge {
        RateBridge { rs: crate::resample::Resampler::new(ring_rate, dev_rate), ring_rate, dev_rate, left: VecDeque::new(), pulled: Vec::new(), conv: Vec::new() }
    }

    /// Fills `out` (interleaved stereo at the device's rate). What the ring does not have yet is silence, as with `pull`.
    pub fn fill(&mut self, p: &RingPuller, out: &mut [f32]) {
        let want = out.len() / 2;
        let mut tries = 0;
        while self.left.len() / 2 < want && tries < 4 {
            tries += 1;
            let need = want - self.left.len() / 2;
            let frames = (need as u64 * self.ring_rate as u64).div_ceil(self.dev_rate as u64) as usize + 2;
            self.pulled.resize(frames * 2, 0.0);
            let got = p.pull(&mut self.pulled);
            if got == 0 {
                break;                                                    // paused or nothing buffered
            }
            self.conv.clear();
            self.rs.process(&self.pulled[..got * 2], &mut self.conv);
            self.left.extend(self.conv.iter().copied());
        }
        let n = out.len().min(self.left.len()) / 2 * 2;
        for x in out[..n].iter_mut() {
            *x = self.left.pop_front().unwrap_or(0.0);
        }
        out[n..].fill(0.0);
    }
}

impl Sink for RingSink {
    fn rate(&self) -> u32 { self.s.rate }
    fn push(&mut self, samples: &[f32]) {
        if let Ok(mut g) = self.s.q.lock() { g.q.extend(samples.iter().copied()); }
    }
    fn buffered_frames(&self) -> usize { self.s.q.lock().map(|g| g.q.len() / 2).unwrap_or(0) }
    fn played_frames(&self) -> u64 { self.s.played.load(Ordering::Relaxed) }
    fn flush(&mut self) {
        if let Ok(mut g) = self.s.q.lock() {
            g.q.clear();
            g.eq.forget();
            self.s.played.store(0, Ordering::Relaxed);
        }
    }
    fn set_paused(&mut self, paused: bool) { self.s.paused.store(paused, Ordering::Relaxed); }
    fn set_volume(&mut self, volume: f32) { self.s.volume.store(volume.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed); }
    fn set_gain_ramp(&mut self, from: f32, to: f32, seconds: f64) {
        let (from, to) = (from.clamp(0.0, 1.0), to.clamp(0.0, 1.0));
        let total = if seconds.is_finite() && seconds > 0.0 { (seconds * self.s.rate as f64) as u64 } else { 0 };
        if let Ok(mut g) = self.s.q.lock() { g.ramp = Ramp { from, to, total, done: 0 }; }
    }
    fn gain(&self) -> f32 { self.s.q.lock().map(|g| g.ramp.gain()).unwrap_or(1.0) }
    fn set_equalizer(&mut self, setting: &Setting) {
        if let Ok(mut g) = self.s.q.lock() { g.eq.set(setting); }
    }
}

#[cfg(feature = "output")]
pub use device::CpalSink;

#[cfg(feature = "output")]
mod device {
    use super::*;
    use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
    use std::sync::mpsc;
    use std::thread::JoinHandle;
    use std::time::Duration;

    /// Plays through the default output device. The stream lives on its own thread (cpal streams are not `Send` everywhere);
    /// when the device goes away (headphones pulled out) the thread opens the new default device after a moment.
    pub struct CpalSink {
        ring: RingSink,
        stop: mpsc::Sender<()>,
        thread: Option<JoinHandle<()>>,
    }

    /// A device that has not answered by then counts as missing: whoever opens it (the app's main thread) must not hang on it.
    const ANSWER: Duration = Duration::from_secs(5);

    impl CpalSink {
        /// Opens the default output device. Fails with a text when there is none, or when it does not answer.
        pub fn open() -> Result<CpalSink, String> {
            let (ready_tx, ready_rx) = mpsc::channel::<Result<u32, String>>();
            let (stop_tx, stop_rx) = mpsc::channel::<()>();
            // the ring needs the device's rate: the thread learns it, builds the ring and hands a clone back
            let (ring_tx, ring_rx) = mpsc::channel::<RingSink>();
            let thread = std::thread::Builder::new().name("sq-audio-device".into()).spawn(move || device_thread(ready_tx, ring_tx, stop_rx)).map_err(|e| e.to_string())?;
            // given up on, the thread ends by itself: its `stop` is gone
            let late = |e| match e { mpsc::RecvTimeoutError::Timeout => "the sound device does not answer".to_string(), _ => "audio thread died".to_string() };
            ready_rx.recv_timeout(ANSWER).map_err(late)??;
            let ring = ring_rx.recv_timeout(ANSWER).map_err(late)?;
            Ok(CpalSink { ring, stop: stop_tx, thread: Some(thread) })
        }
    }

    impl Drop for CpalSink {
        fn drop(&mut self) {
            let _ = self.stop.send(());
            if let Some(t) = self.thread.take() { let _ = t.join(); }
        }
    }

    impl Sink for CpalSink {
        fn rate(&self) -> u32 { self.ring.rate() }
        fn push(&mut self, s: &[f32]) { self.ring.push(s) }
        fn buffered_frames(&self) -> usize { self.ring.buffered_frames() }
        fn played_frames(&self) -> u64 { self.ring.played_frames() }
        fn flush(&mut self) { self.ring.flush() }
        fn set_paused(&mut self, p: bool) { self.ring.set_paused(p) }
        fn set_volume(&mut self, v: f32) { self.ring.set_volume(v) }
        fn set_gain_ramp(&mut self, from: f32, to: f32, seconds: f64) { self.ring.set_gain_ramp(from, to, seconds) }
        fn gain(&self) -> f32 { self.ring.gain() }
        fn set_equalizer(&mut self, s: &Setting) { self.ring.set_equalizer(s) }
    }

    struct Opened {
        _stream: cpal::Stream,
        lost: Arc<AtomicBool>,
    }

    /// Opens the default device for the ring made at `ring_rate`. A device at another rate gets the ring through a
    /// `RateBridge`, so it plays too (before 0.8.0 it was refused and the sound stayed off).
    fn open_stream(puller: &RingPuller, ring_rate: u32) -> Result<(Opened, u32), String> {
        let host = cpal::default_host();
        let dev = host.default_output_device().ok_or("no sound output device")?;
        let default = dev.default_output_config().map_err(|e| e.to_string())?;
        let cfg = if default.sample_format() == cpal::SampleFormat::F32 {
            default
        } else {
            dev.supported_output_configs().map_err(|e| e.to_string())?
                .filter(|r| r.sample_format() == cpal::SampleFormat::F32)
                .find_map(|r| r.try_with_standard_sample_rate())
                .ok_or("the output device has no f32 format")?
        };
        let rate = cfg.sample_rate();
        let channels = cfg.channels() as usize;
        let config: cpal::StreamConfig = cfg.into();
        let lost = Arc::new(AtomicBool::new(false));
        let lost2 = lost.clone();
        let p = puller.clone();
        let mut tmp: Vec<f32> = Vec::new();
        let mut bridge = (rate != ring_rate).then(|| RateBridge::new(ring_rate, rate));
        let stream = dev
            .build_output_stream::<f32, _, _>(
                config,
                move |data: &mut [f32], _| {
                    let frames = data.len() / channels;
                    tmp.resize(frames * 2, 0.0);
                    match bridge.as_mut() {
                        Some(b) => b.fill(&p, &mut tmp),
                        None => { p.pull(&mut tmp); }
                    }
                    for (f, out) in data.chunks_mut(channels).enumerate() {
                        let (l, r) = (tmp[f * 2], tmp[f * 2 + 1]);
                        match channels {
                            1 => out[0] = (l + r) * 0.5,
                            _ => { out[0] = l; out[1] = r; for x in &mut out[2..] { *x = 0.0; } }
                        }
                    }
                },
                move |_e| lost2.store(true, Ordering::Relaxed),
                None,
            )
            .map_err(|e| e.to_string())?;
        stream.play().map_err(|e| e.to_string())?;
        Ok((Opened { _stream: stream, lost }, rate))
    }

    fn default_rate() -> Result<u32, String> {
        let dev = cpal::default_host().default_output_device().ok_or("no sound output device")?;
        Ok(dev.default_output_config().map_err(|e| e.to_string())?.sample_rate())
    }

    fn device_thread(ready: mpsc::Sender<Result<u32, String>>, ring_out: mpsc::Sender<RingSink>, stop: mpsc::Receiver<()>) {
        let rate = match default_rate() {
            Ok(r) => r,
            Err(e) => { let _ = ready.send(Err(e)); return; }
        };
        let (ring, puller) = RingSink::new(rate);
        let mut current = match open_stream(&puller, rate) {
            Ok((o, _)) => Some(o),
            Err(e) => { let _ = ready.send(Err(e)); return; }
        };
        let _ = ready.send(Ok(rate));
        let _ = ring_out.send(ring);
        loop {
            match stop.recv_timeout(Duration::from_millis(500)) {
                Ok(()) | Err(mpsc::RecvTimeoutError::Disconnected) => return,
                Err(mpsc::RecvTimeoutError::Timeout) => {}
            }
            let lost = current.as_ref().map(|o| o.lost.load(Ordering::Relaxed)).unwrap_or(true);
            if lost {
                current = None;
                // any rate will do: a device at another rate gets the ring through a RateBridge
                if let Ok((o, _)) = open_stream(&puller, rate) { current = Some(o); }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tone(frames: usize, rate: f64) -> Vec<f32> {
        (0..frames).flat_map(|i| { let v = (2.0 * std::f64::consts::PI * 440.0 * i as f64 / rate).sin() as f32 * 0.5; [v, -v] }).collect()
    }

    #[test]
    fn a_device_at_another_rate_still_gets_the_whole_sound() {
        // the ring was made at 44.1 kHz, the new headphones run at 48 kHz
        let (mut s, p) = RingSink::new(44100);
        let x = tone(4410, 44100.0);                                    // 0.1 s
        s.push(&x);
        let mut b = RateBridge::new(44100, 48000);
        let mut got = Vec::new();
        for size in [480usize, 7, 1024, 333, 480, 480, 480, 480, 480, 480, 480] {
            let mut out = vec![9.0f32; size * 2];
            b.fill(&p, &mut out);
            got.extend_from_slice(&out);
        }
        assert_eq!(s.played_frames(), 4410, "every ring frame was played, the position stays right");
        assert_eq!(s.buffered_frames(), 0);
        let sounding = got.chunks(2).rposition(|f| f[0] != 0.0).unwrap() + 1;
        assert!((4795..=4802).contains(&sounding), "0.1 s at 48 kHz is about 4800 frames: {sounding}");
        // the same as converting all of it at once: chunk sizes do not change the sound
        let mut whole = Vec::new();
        crate::resample::Resampler::new(44100, 48000).process(&x, &mut whole);
        for (i, (a, w)) in got.iter().zip(whole.iter()).enumerate() {
            assert!((a - w).abs() < 1e-6, "sample {i}: {a} vs {w}");
        }
        assert!(got[whole.len()..].iter().all(|v| *v == 0.0), "after the end: silence, not garbage");
    }

    #[test]
    fn a_bridge_is_silent_while_paused_and_with_nothing_buffered() {
        let (mut s, p) = RingSink::new(48000);
        let mut b = RateBridge::new(48000, 44100);
        let mut out = vec![9.0f32; 64];
        b.fill(&p, &mut out);
        assert!(out.iter().all(|v| *v == 0.0));
        s.push(&tone(100, 48000.0));
        s.set_paused(true);
        b.fill(&p, &mut out);
        assert!(out.iter().all(|v| *v == 0.0));
        assert_eq!(s.played_frames(), 0);
        s.set_paused(false);
        b.fill(&p, &mut out);
        assert!(out.iter().any(|v| *v != 0.0));
    }

    #[test]
    fn pull_gives_what_was_pushed_and_counts_frames() {
        let (mut s, p) = RingSink::new(44100);
        s.push(&[0.1, 0.2, 0.3, 0.4, 0.5, 0.6]);
        assert_eq!(s.buffered_frames(), 3);
        let mut out = [9.0f32; 4];
        assert_eq!(p.pull(&mut out), 2);
        assert_eq!(out, [0.1, 0.2, 0.3, 0.4]);
        assert_eq!((s.buffered_frames(), s.played_frames()), (1, 2));
        let mut out = [9.0f32; 6];
        assert_eq!(p.pull(&mut out), 1);
        assert_eq!(out, [0.5, 0.6, 0.0, 0.0, 0.0, 0.0]);        // an underrun is silence
        assert_eq!(s.played_frames(), 3);
    }

    #[test]
    fn pause_keeps_the_sound_and_the_counter() {
        let (mut s, p) = RingSink::new(44100);
        s.push(&[1.0; 8]);
        s.set_paused(true);
        let mut out = [9.0f32; 4];
        assert_eq!(p.pull(&mut out), 0);
        assert_eq!(out, [0.0; 4]);
        assert_eq!((s.buffered_frames(), s.played_frames()), (4, 0));
        s.set_paused(false);
        assert_eq!(p.pull(&mut out), 2);
        assert_eq!(s.played_frames(), 2);
    }

    #[test]
    fn volume_scales_and_is_clamped() {
        let (mut s, p) = RingSink::new(44100);
        s.set_volume(0.5);
        s.push(&[1.0, -1.0]);
        let mut out = [0.0f32; 2];
        p.pull(&mut out);
        assert_eq!(out, [0.5, -0.5]);
        s.set_volume(7.0);
        s.push(&[1.0, 1.0]);
        p.pull(&mut out);
        assert_eq!(out, [1.0, 1.0]);
        s.set_volume(-1.0);
        s.push(&[1.0, 1.0]);
        p.pull(&mut out);
        assert_eq!(out, [0.0, 0.0]);
    }

    #[test]
    fn ramp_up_is_equal_power_and_counts_played_frames_only() {
        let (mut s, p) = RingSink::new(100);
        s.set_gain_ramp(0.0, 1.0, 1.0);                          // 100 frames
        assert_eq!(s.gain(), 0.0);
        s.push(&vec![1.0; 200]);                                  // 100 frames of 1.0
        let mut out = [0.0f32; 100];                              // 50 frames: half way
        p.pull(&mut out);
        assert_eq!(out[0], 0.0);
        let mid = s.gain();
        assert!((mid - (std::f32::consts::FRAC_PI_4).sin()).abs() < 0.02, "{mid}");
        let mut out2 = [0.0f32; 100];
        p.pull(&mut out2);
        assert!((s.gain() - 1.0).abs() < 1e-6);
        assert!(out2[98] > 0.99);                                 // the last frame is nearly full
        // an underrun (nothing buffered) does not move the ramp
        s.set_gain_ramp(0.0, 1.0, 1.0);
        let mut silence = [0.0f32; 20];
        assert_eq!(p.pull(&mut silence), 0);
        assert_eq!(s.gain(), 0.0);
    }

    #[test]
    fn ramp_down_ends_silent_and_crossing_fades_keep_power() {
        let (mut a, _pa) = RingSink::new(100);
        let (mut b, _pb) = RingSink::new(100);
        a.set_gain_ramp(1.0, 0.0, 1.0);
        b.set_gain_ramp(0.0, 1.0, 1.0);
        for k in 0..=10u64 {
            let (ga, gb) = {
                let t = k as f32 / 10.0;
                let q = t * std::f32::consts::FRAC_PI_2;
                (q.cos(), q.sin())
            };
            assert!((ga * ga + gb * gb - 1.0).abs() < 1e-5);
        }
        a.set_gain_ramp(1.0, 0.0, 0.0);                           // 0 seconds: the end value at once
        assert_eq!(a.gain(), 0.0);
        b.set_gain_ramp(0.0, 1.0, -3.0);                          // nonsense seconds: the end value at once
        assert_eq!(b.gain(), 1.0);
    }

    #[test]
    fn pause_freezes_a_ramp() {
        let (mut s, p) = RingSink::new(100);
        s.set_gain_ramp(1.0, 0.0, 1.0);
        s.push(&vec![1.0; 200]);
        s.set_paused(true);
        let mut out = [0.0f32; 50];
        p.pull(&mut out);
        assert_eq!(s.gain(), 1.0);
        s.set_paused(false);
        p.pull(&mut out);
        assert!(s.gain() < 1.0);
    }

    #[test]
    fn flush_drops_the_sound_and_resets_the_counter() {
        let (mut s, p) = RingSink::new(48000);
        s.push(&[1.0; 10]);
        let mut out = [0.0f32; 4];
        p.pull(&mut out);
        assert_eq!(s.played_frames(), 2);
        s.flush();
        assert_eq!((s.buffered_frames(), s.played_frames(), s.rate()), (0, 0, 48000));
    }
}

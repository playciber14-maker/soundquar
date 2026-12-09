//! Where the decoded sound goes. `Sink` is what the engine needs from an output; `RingSink` is the buffer both the real
//! output (cpal, WASAPI on Windows) and the tests use; `CpalSink` plays it through the sound card.
use std::collections::VecDeque;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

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
}

struct Shared {
    q: Mutex<VecDeque<f32>>,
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
        let s = Arc::new(Shared { q: Mutex::new(VecDeque::new()), played: AtomicU64::new(0), paused: AtomicBool::new(false), volume: AtomicU32::new(1.0f32.to_bits()), rate });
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
        let mut q = match self.s.q.lock() { Ok(q) => q, Err(_) => { out.fill(0.0); return 0; } };
        let n = out.len().min(q.len()) / 2 * 2;
        for (i, v) in q.drain(..n).enumerate() {
            out[i] = v * vol;
        }
        out[n..].fill(0.0);
        self.s.played.fetch_add((n / 2) as u64, Ordering::Relaxed);
        n / 2
    }
}

impl Sink for RingSink {
    fn rate(&self) -> u32 { self.s.rate }
    fn push(&mut self, samples: &[f32]) {
        if let Ok(mut q) = self.s.q.lock() { q.extend(samples.iter().copied()); }
    }
    fn buffered_frames(&self) -> usize { self.s.q.lock().map(|q| q.len() / 2).unwrap_or(0) }
    fn played_frames(&self) -> u64 { self.s.played.load(Ordering::Relaxed) }
    fn flush(&mut self) {
        if let Ok(mut q) = self.s.q.lock() {
            q.clear();
            self.s.played.store(0, Ordering::Relaxed);
        }
    }
    fn set_paused(&mut self, paused: bool) { self.s.paused.store(paused, Ordering::Relaxed); }
    fn set_volume(&mut self, volume: f32) { self.s.volume.store(volume.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed); }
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

    impl CpalSink {
        /// Opens the default output device. Fails with a text when there is none.
        pub fn open() -> Result<CpalSink, String> {
            let (ready_tx, ready_rx) = mpsc::channel::<Result<u32, String>>();
            let (stop_tx, stop_rx) = mpsc::channel::<()>();
            // the ring needs the device's rate: the thread learns it, builds the ring and hands a clone back
            let (ring_tx, ring_rx) = mpsc::channel::<RingSink>();
            let thread = std::thread::Builder::new().name("sq-audio-device".into()).spawn(move || device_thread(ready_tx, ring_tx, stop_rx)).map_err(|e| e.to_string())?;
            ready_rx.recv().map_err(|_| "audio thread died".to_string())??;
            let ring = ring_rx.recv().map_err(|_| "audio thread died".to_string())?;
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
    }

    struct Opened {
        _stream: cpal::Stream,
        lost: Arc<AtomicBool>,
    }

    fn open_stream(puller: &RingPuller) -> Result<(Opened, u32), String> {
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
        let stream = dev
            .build_output_stream::<f32, _, _>(
                config,
                move |data: &mut [f32], _| {
                    let frames = data.len() / channels;
                    tmp.resize(frames * 2, 0.0);
                    p.pull(&mut tmp);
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
        let mut current = match open_stream(&puller) {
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
                if let Ok((o, new_rate)) = open_stream(&puller) {
                    if new_rate == rate { current = Some(o); }     // a device with another rate would need a new ring: keep trying the default
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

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

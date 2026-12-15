//! Two engines behind one: the way a crossfade is done. Each engine has its own sound output (the system mixes them); the
//! one that is `active` is the one the app hears about (its events, its commands). `crossfade(url)` loads the next track into
//! the other engine, makes it the active one, and, as soon as it really makes sound, fades the old one out over the same time
//! and stops it. The fade runs in the sound buffers (counted in played frames), not on timers, so it cannot stutter or drift.
use crate::engine::{Engine, Event, Fader, Status};
use crate::fetch::Fetcher;
use crate::retry::RetryPolicy;
use crate::sink::Sink;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

pub type SinkFactory = Box<dyn Fn() -> Result<Box<dyn Sink>, String> + Send + Sync>;

/// The least the old track is faded over when the new one starts late (the old one may be nearly over).
const MIN_FADE_OUT: f64 = 0.3;

struct Pending {
    incoming: usize,
    out: Fader,
    seconds: f64,
}

struct Shared {
    active: AtomicUsize,
    /// Position and duration from the last event of each engine.
    last: [Mutex<(f64, f64)>; 2],
    /// A crossfade waiting for the new track's first sound.
    pending: Mutex<Option<Pending>>,
    on_event: Box<dyn Fn(Event) + Send + Sync>,
}

impl Shared {
    fn from_slot(&self, slot: usize, e: Event) {
        if let Ok(mut l) = self.last[slot].lock() { *l = (e.position, e.duration); }
        if e.status == Status::Playing {
            let due = self.pending.lock().ok().and_then(|mut p| if p.as_ref().map(|x| x.incoming) == Some(slot) { p.take() } else { None });
            if let Some(p) = due {
                let (pos, dur) = self.last[1 - slot].lock().map(|l| *l).unwrap_or((0.0, 0.0));
                let remaining = if dur > 0.0 { (dur - pos).max(MIN_FADE_OUT) } else { p.seconds };
                p.out.fade_out(p.seconds.min(remaining));
            }
        }
        if self.active.load(Ordering::SeqCst) == slot { (self.on_event)(e); }
    }
}

pub struct Duo {
    shared: Arc<Shared>,
    fetcher: Arc<dyn Fetcher>,
    policy: RetryPolicy,
    make_sink: SinkFactory,
    slots: [Option<Engine>; 2],
    volume: f32,
}

impl Duo {
    pub fn new(fetcher: Arc<dyn Fetcher>, policy: RetryPolicy, make_sink: SinkFactory, on_event: impl Fn(Event) + Send + Sync + 'static) -> Duo {
        let shared = Arc::new(Shared { active: AtomicUsize::new(0), last: [Mutex::new((0.0, 0.0)), Mutex::new((0.0, 0.0))], pending: Mutex::new(None), on_event: Box::new(on_event) });
        Duo { shared, fetcher, policy, make_sink, slots: [None, None], volume: 1.0 }
    }

    fn ensure(&mut self, slot: usize) -> Result<(), String> {
        if self.slots[slot].is_some() { return Ok(()); }
        let sink = (self.make_sink)()?;
        let shared = self.shared.clone();
        let engine = Engine::new(self.fetcher.clone(), sink, self.policy.clone(), move |e| shared.from_slot(slot, e));
        engine.set_volume(self.volume);
        self.slots[slot] = Some(engine);
        Ok(())
    }

    fn active(&self) -> usize { self.shared.active.load(Ordering::SeqCst) }

    fn clear_pending(&self) { if let Ok(mut p) = self.shared.pending.lock() { *p = None; } }

    /// Plays a stream at once (the old sound, and a fade that may still be going, stop).
    pub fn load(&mut self, url: &str, start_at: f64, autoplay: bool) -> Result<(), String> {
        self.clear_pending();
        let a = self.active();
        self.ensure(a)?;
        if let Some(o) = &self.slots[1 - a] { o.stop(); }
        self.slots[a].as_ref().expect("ensured").load(url, start_at, autoplay);
        Ok(())
    }

    /// Starts the next track under the end of the current one. When there is nothing playing to fade, it is a plain `load`.
    /// An error (no second sound output) leaves the current track untouched: the caller can `load` instead.
    pub fn crossfade(&mut self, url: &str, seconds: f64) -> Result<(), String> {
        let a = self.active();
        if self.slots[a].is_none() { return self.load(url, 0.0, true); }
        let b = 1 - a;
        self.ensure(b)?;
        let out = self.slots[a].as_ref().expect("checked").fader();
        if let Ok(mut p) = self.shared.pending.lock() { *p = Some(Pending { incoming: b, out, seconds }); }
        self.shared.active.store(b, Ordering::SeqCst);
        self.slots[b].as_ref().expect("ensured").load_fading(url, 0.0, true, seconds);
        Ok(())
    }

    /// Only the active engine plays on: an old one that was fading is not brought back.
    pub fn play(&self) { if let Some(e) = &self.slots[self.active()] { e.play(); } }
    pub fn pause(&self) { for e in self.slots.iter().flatten() { e.pause(); } }
    pub fn seek(&self, seconds: f64) { if let Some(e) = &self.slots[self.active()] { e.seek(seconds); } }
    pub fn set_volume(&mut self, v: f32) {
        self.volume = v;
        for e in self.slots.iter().flatten() { e.set_volume(v); }
    }
    pub fn stop(&self) {
        self.clear_pending();
        for e in self.slots.iter().flatten() { e.stop(); }
    }
}

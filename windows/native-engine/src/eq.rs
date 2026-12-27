//! The equalizer (0.16.0): ten bands an octave apart. The same rules as on the Mac (Equalizer/Equalizer.swift, EqualizerSound.swift)
//! and in the window (app/src/lib/equalizer.ts); `scripts/eq-cases.json` checks all of them.
//!
//! Neighbouring bands reach into each other, so three sliders at +5 would add up to more than 5. `solve` finds band strengths with
//! which the curve passes through every slider. Songs are recorded at the very limit, so everything becomes quieter by the height
//! of the curve's highest place (`quieter`); a short peak that still reaches the limit is rounded, not cut.
use std::f64::consts::{PI, SQRT_2};

pub const BANDS: [f64; 10] = [31.25, 62.5, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0];
const N: usize = BANDS.len();
/// A slider goes from -12 to +12 dB.
pub const MOST: f64 = 12.0;
/// How many frames one setting takes to become the next.
const CHANGE: usize = 1024;
/// The rate the curve is reckoned at (a device's own rate only moves the very top of it a little).
const RECKON: f64 = 44100.0;

/// One filter of the second order (RBJ's cookbook), already divided by a0.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Section { b0: f64, b1: f64, b2: f64, a1: f64, a2: f64 }

impl Section {
    const NONE: Section = Section { b0: 1.0, b1: 0.0, b2: 0.0, a1: 0.0, a2: 0.0 };

    /// The filter of band `i` with strength `g` dB at a sample rate: shelves at both ends, peaks between them.
    fn of(i: usize, g: f64, rate: f64) -> Section {
        let a = 10f64.powf(g / 40.0);
        if i > 0 && i < N - 1 {
            let w = 2.0 * PI * BANDS[i] / rate;
            let (q, c) = (w.sin() / (2.0 * 1.41), w.cos());
            let n = 1.0 + q / a;
            return Section { b0: (1.0 + q * a) / n, b1: -2.0 * c / n, b2: (1.0 - q * a) / n, a1: -2.0 * c / n, a2: (1.0 - q / a) / n };
        }
        let low = i == 0;
        let w = 2.0 * PI * BANDS[i] * if low { 1.6 } else { 0.62 } / rate;
        let (c, s, k) = (w.cos(), 2.0 * a.sqrt() * w.sin() / 2.0 * SQRT_2, if low { 1.0 } else { -1.0 });
        let n = (a + 1.0) + k * (a - 1.0) * c + s;
        Section {
            b0: a * ((a + 1.0) - k * (a - 1.0) * c + s) / n,
            b1: 2.0 * k * a * ((a - 1.0) - k * (a + 1.0) * c) / n,
            b2: a * ((a + 1.0) - k * (a - 1.0) * c - s) / n,
            a1: -2.0 * k * ((a - 1.0) + k * (a + 1.0) * c) / n,
            a2: ((a + 1.0) + k * (a - 1.0) * c - s) / n,
        }
    }

    /// How much this filter lifts frequency `f`, in dB.
    fn lift(&self, f: f64, rate: f64) -> f64 {
        let w = 2.0 * PI * f / rate;
        let (c1, s1, c2, s2) = (w.cos(), w.sin(), (2.0 * w).cos(), (2.0 * w).sin());
        let size = |x: f64, y: f64, z: f64| { let (re, im) = (x + y * c1 + z * c2, y * s1 + z * s2); re * re + im * im };
        10.0 * (size(self.b0, self.b1, self.b2) / size(1.0, self.a1, self.a2)).log10()
    }
}

fn sections(strengths: &[f64; N], rate: f64) -> [Section; N] { std::array::from_fn(|i| Section::of(i, strengths[i], rate)) }
fn lift(all: &[Section; N], f: f64, rate: f64) -> f64 { all.iter().map(|s| s.lift(f, rate)).sum() }

/// Band strengths with which the curve passes through `gains`.
fn solve(gains: &[f64; N]) -> [f64; N] {
    if gains.iter().all(|g| *g == 0.0) { return [0.0; N]; }
    let mut x = *gains;
    for _ in 0..24 {
        let all = sections(&x, RECKON);
        let off: [f64; N] = std::array::from_fn(|i| gains[i] - lift(&all, BANDS[i], RECKON));
        for i in 0..N { x[i] = (x[i] + 0.7 * off[i]).clamp(-18.0, 18.0); }
    }
    x
}

/// The height of the curve's highest place (dB, not below 0), looked for from 20 Hz to 20 kHz.
fn quieter(strengths: &[f64; N]) -> f64 {
    if strengths.iter().all(|g| *g == 0.0) { return 0.0; }
    let all = sections(strengths, RECKON);
    (0..=240).map(|i| lift(&all, 20.0 * 1000f64.powf(i as f64 / 240.0), RECKON)).fold(0.0, f64::max)
}

/// What the equalizer is set to, ready for any sample rate.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Setting { strengths: [f64; N], factor: f64 }

impl Setting {
    /// The sound goes through untouched.
    pub const FLAT: Setting = Setting { strengths: [0.0; N], factor: 1.0 };

    /// `gains`: ten sliders in dB; None while the equalizer is off. Anything that is not ten numbers within the limits is refused.
    pub fn of(gains: Option<&[f64]>) -> Option<Setting> {
        let Some(g) = gains else { return Some(Setting::FLAT) };
        let g: &[f64; N] = g.try_into().ok()?;
        if !g.iter().all(|x| x.is_finite() && x.abs() <= MOST) { return None; }
        let strengths = solve(g);
        Some(Setting { strengths, factor: 10f64.powf(-quieter(&strengths) / 20.0) })
    }
}

type Memory = [[[f64; 2]; N]; 2];

#[derive(Clone, Copy)]
struct Chain { sections: [Section; N], factor: f64, flat: bool }

impl Chain {
    fn of(s: &Setting, rate: f64) -> Chain {
        Chain { sections: sections(&s.strengths, rate), factor: s.factor, flat: s.strengths.iter().all(|g| *g == 0.0) }
    }

    fn run(&self, m: &mut [[f64; 2]; N], x: f64) -> f64 {
        if self.flat { return x; }
        let mut v = x;
        for (s, m) in self.sections.iter().zip(m.iter_mut()) {
            let y = s.b0 * v + m[0];
            m[0] = s.b1 * v - s.a1 * y + m[1];
            m[1] = s.b2 * v - s.a2 * y;
            v = y;
        }
        v *= self.factor;
        let size = v.abs();
        if size <= 0.95 { v } else { v.signum() * (0.95 + 0.05 * ((size - 0.95) / 0.05).tanh()) }
    }
}

/// The filters of one sound output. A change of the sliders is not a jump: for a moment the old and the new filters run side by
/// side and one fades into the other, so nothing clicks. `process` asks for no memory: it runs on the audio thread.
pub struct Filter {
    rate: f64,
    now: Chain,
    next: Chain,
    now_memory: Memory,
    next_memory: Memory,
    /// Frames of the change still to go.
    left: usize,
    /// The setting to change to when the change that is going on is over.
    waiting: Option<Chain>,
    /// Sound went through since the start or the last jump: a new setting must fade in.
    used: bool,
}

impl Filter {
    pub fn new(rate: u32) -> Filter {
        let flat = Chain { sections: [Section::NONE; N], factor: 1.0, flat: true };
        Filter { rate: rate as f64, now: flat, next: flat, now_memory: [[[0.0; 2]; N]; 2], next_memory: [[[0.0; 2]; N]; 2], left: 0, waiting: None, used: false }
    }

    pub fn set(&mut self, s: &Setting) {
        self.waiting = Some(Chain::of(s, self.rate));
        if !self.used { self.settle(); }
    }

    /// The sound jumps to another place (or another track starts): what the filters remember belongs to the old one, and a change
    /// that was going on is over.
    pub fn forget(&mut self) {
        self.now_memory = [[[0.0; 2]; N]; 2];
        self.used = false;
        self.settle();
    }

    /// Takes the newest setting at once: nothing sounds that could click.
    fn settle(&mut self) {
        if self.left > 0 { self.now = self.next; self.left = 0; }
        if let Some(c) = self.waiting.take() { self.now = c; }
    }

    /// `out`: stereo, one frame after another. With all sliders at zero every sample stays exactly what it was.
    pub fn process(&mut self, out: &mut [f32]) {
        if out.len() < 2 { return; }
        self.used = true;
        if self.left == 0 {
            if let Some(c) = self.waiting.take() {
                self.next = c;
                self.next_memory = self.now_memory;
                self.left = CHANGE;
            }
        }
        if self.left == 0 && self.now.flat { return; }
        for f in out.chunks_exact_mut(2) {
            if self.left == 0 {
                for (x, m) in f.iter_mut().zip(self.now_memory.iter_mut()) { *x = self.now.run(m, *x as f64) as f32; }
                continue;
            }
            let t = (CHANGE - self.left + 1) as f64 / CHANGE as f64;
            let part = t * t * (3.0 - 2.0 * t);
            for (ch, x) in f.iter_mut().enumerate() {
                let old = self.now.run(&mut self.now_memory[ch], *x as f64);
                let new = self.next.run(&mut self.next_memory[ch], *x as f64);
                *x = (old + (new - old) * part) as f32;
            }
            self.left -= 1;
            if self.left == 0 { self.now = self.next; self.now_memory = self.next_memory; }
        }
        // after a silence the memory fades to numbers so small that a processor reckons them slowly
        for m in self.now_memory.iter_mut().chain(self.next_memory.iter_mut()).flatten().flatten() { if m.abs() < 1e-20 { *m = 0.0; } }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn cases() -> Value { serde_json::from_str(include_str!("../../scripts/eq-cases.json")).unwrap() }
    fn numbers(v: &Value) -> Vec<f64> { v.as_array().unwrap().iter().map(|x| x.as_f64().unwrap()).collect() }
    fn ten(v: &Value) -> [f64; N] { numbers(v).try_into().unwrap() }
    fn preset(key: &str) -> [f64; N] { ten(&cases()["presets"].as_array().unwrap().iter().find(|p| p["key"] == key).unwrap()["gains"]) }
    fn setting(g: &[f64]) -> Setting { Setting::of(Some(g)).unwrap() }

    /// A steady noise-like song: many tones, loud.
    fn song(frames: usize, rate: f64, size: f64) -> Vec<f32> {
        let tones = [41.0, 97.0, 230.0, 410.0, 1330.0, 3100.0, 7200.0, 12100.0];
        (0..frames).flat_map(|i| {
            let t = i as f64 / rate;
            let v = tones.iter().enumerate().map(|(k, f)| (2.0 * PI * f * t + k as f64).sin()).sum::<f64>() / tones.len() as f64 * size;
            [v as f32, (v * 0.7) as f32]
        }).collect()
    }

    /// How much louder (dB) a tone of `f` Hz leaves the filter than it came.
    fn measured(s: &Setting, f: f64, rate: u32) -> f64 {
        let frames = rate as usize * 2;
        let mut x: Vec<f32> = (0..frames).flat_map(|i| { let v = ((2.0 * PI * f * i as f64 / rate as f64).sin() * 0.1) as f32; [v, v] }).collect();
        let power = |x: &[f32]| x[frames..].iter().map(|v| (*v as f64).powi(2)).sum::<f64>();
        let before = power(&x);
        let mut e = Filter::new(rate);
        e.set(s);
        for part in x.chunks_mut(2 * 441) { e.process(part); }
        10.0 * (power(&x) / before).log10()
    }

    #[test]
    fn the_common_table() {
        let c = cases();
        for one in c["curves"].as_array().unwrap() {
            let g = ten(&one["gains"]);
            let x = solve(&g);
            for (a, b) in x.iter().zip(numbers(&one["strengths"])) { assert!((a - b).abs() < 0.002, "{g:?}: {a} vs {b}"); }
            assert!((quieter(&x) - one["quieter"].as_f64().unwrap()).abs() < 0.002, "{g:?}");
            for (rate, points) in one["lift"].as_object().unwrap() {
                let rate: f64 = rate.parse().unwrap();
                let all = sections(&x, rate);
                for p in points.as_array().unwrap() {
                    let (f, want) = (p[0].as_f64().unwrap(), p[1].as_f64().unwrap());
                    assert!((lift(&all, f, rate) - want).abs() < 0.002, "{g:?} at {f} Hz, {rate}: {} vs {want}", lift(&all, f, rate));
                }
            }
        }
    }

    #[test]
    fn a_real_tone_changes_as_much_as_the_slider_says() {
        for key in ["trap", "voice", "quiet"] {
            let g = preset(key);
            let s = setting(&g);
            let down = quieter(&solve(&g));
            for rate in [44100, 48000] {
                for (i, f) in BANDS.iter().enumerate() {
                    let got = measured(&s, *f, rate);
                    assert!((got - (g[i] - down)).abs() < 0.5, "{key}, {f} Hz at {rate}: {got} instead of {}", g[i] - down);
                }
            }
        }
    }

    #[test]
    fn zero_leaves_every_sample_as_it_was() {
        let x = song(5000, 44100.0, 0.9);
        for s in [Setting::FLAT, setting(&[0.0; N])] {
            let mut y = x.clone();
            let mut e = Filter::new(44100);
            e.set(&s);
            for part in y.chunks_mut(2 * 100) { e.process(part); }
            assert!(x.iter().zip(&y).all(|(a, b)| a.to_bits() == b.to_bits()));
        }
        // and again after the equalizer was on and is switched off
        let mut e = Filter::new(44100);
        e.set(&setting(&preset("bass")));
        let mut y = x.clone();
        e.process(&mut y);
        e.set(&Setting::FLAT);
        let mut y = x.clone();
        e.process(&mut y);
        assert!(x[2 * CHANGE..].iter().zip(&y[2 * CHANGE..]).all(|(a, b)| a.to_bits() == b.to_bits()), "after the change nothing is touched");
    }

    #[test]
    fn chunk_sizes_do_not_change_the_sound() {
        let x = song(6000, 48000.0, 0.8);
        let play = |sizes: &[usize]| {
            let mut y = x.clone();
            let mut e = Filter::new(48000);
            e.set(&setting(&preset("rock")));
            let (mut at, mut k) = (0, 0);
            while at < y.len() {
                let end = (at + 2 * sizes[k % sizes.len()]).min(y.len());
                if at <= 4000 && end > 4000 { e.process(&mut y[at..4000]); e.set(&setting(&preset("soft"))); e.process(&mut y[4000..end]); } else { e.process(&mut y[at..end]); }
                at = end;
                k += 1;
            }
            y
        };
        let whole = play(&[6000]);
        for sizes in [vec![1], vec![7, 480, 333], vec![1024], vec![441]] {
            for (i, (a, b)) in whole.iter().zip(play(&sizes)).enumerate() { assert!((a - b).abs() < 1e-6, "sample {i} with {sizes:?}: {a} vs {b}"); }
        }
    }

    /// The sharpest corner in the sound: a click is one, however quiet the sound is.
    fn corner(x: &[f32]) -> f32 {
        (4..x.len()).step_by(2).map(|i| (x[i] - 2.0 * x[i - 2] + x[i - 4]).abs()).fold(0.0, f32::max)
    }

    #[test]
    fn moving_the_sliders_does_not_click() {
        // a slow tone: any jump stands out
        let tone: Vec<f32> = (0..40000).flat_map(|i| { let v = ((2.0 * PI * 60.0 * i as f64 / 44100.0).sin() * 0.5) as f32; [v, v] }).collect();
        let mut y = tone.clone();
        let mut e = Filter::new(44100);
        let all = [preset("bass"), [0.0; N], [-12.0; N], [12.0; N], preset("trap")];
        for (k, part) in y.chunks_mut(2 * 300).enumerate() {
            if k % 2 == 1 { e.set(&if k % 14 == 1 { Setting::FLAT } else { setting(&all[k / 2 % all.len()]) }); }     // faster than a change lasts
            e.process(part);
        }
        assert!(corner(&y) < corner(&tone) * 4.0 + 1e-4, "{} against {}", corner(&y), corner(&tone));
        // the last setting is the one that stays
        let mut a = tone[..20000].to_vec();
        e.set(&setting(&preset("live")));
        e.process(&mut a);
        e.process(&mut a.clone());
        assert_eq!(e.now.sections, sections(&solve(&preset("live")), 44100.0));
    }

    #[test]
    fn a_loud_song_never_goes_over_the_limit() {
        for g in [preset("bass"), preset("trap"), [12.0; N], [12.0, -12.0, 12.0, -12.0, 12.0, -12.0, 12.0, -12.0, 12.0, -12.0]] {
            // square-like: the hardest sound there is
            let mut y: Vec<f32> = song(30000, 44100.0, 4.0).iter().map(|v| v.clamp(-1.0, 1.0)).collect();
            let mut e = Filter::new(44100);
            e.set(&setting(&g));
            e.process(&mut y);
            let top = y.iter().fold(0f32, |t, v| t.max(v.abs()));
            assert!(top <= 1.0 && top.is_finite(), "{g:?}: {top}");
        }
    }

    #[test]
    fn a_jump_forgets_what_was_before() {
        let mut e = Filter::new(44100);
        e.set(&setting(&preset("bass")));
        e.process(&mut song(3000, 44100.0, 0.9));
        e.set(&setting(&preset("trap")));
        e.process(&mut song(100, 44100.0, 0.9));                       // in the middle of the change
        e.forget();
        let mut silence = vec![0f32; 2000];
        e.process(&mut silence);
        assert!(silence.iter().all(|v| *v == 0.0), "nothing of the old place is heard");
        assert_eq!(e.now.sections, sections(&solve(&preset("trap")), 44100.0), "the newest setting is there at once");
    }

    #[test]
    fn a_long_silence_leaves_no_tiny_numbers() {
        let mut e = Filter::new(44100);
        e.set(&setting(&preset("bass")));
        e.process(&mut song(3000, 44100.0, 0.9));
        for _ in 0..500 { e.process(&mut [0f32; 2 * 441]); }
        assert!(e.now_memory.iter().flatten().flatten().all(|m| *m == 0.0));
    }

    #[test]
    fn only_ten_sensible_numbers_are_taken() {
        assert_eq!(Setting::of(None), Some(Setting::FLAT));
        assert_eq!(Setting::of(Some(&[0.0; 10])), Some(Setting::FLAT));
        assert!(Setting::of(Some(&[12.0; 10])).is_some());
        for bad in [vec![0.0; 9], vec![0.0; 11], vec![], vec![12.5; 10], vec![f64::NAN; 10], vec![f64::INFINITY; 10]] { assert_eq!(Setting::of(Some(&bad)), None, "{bad:?}"); }
    }
}

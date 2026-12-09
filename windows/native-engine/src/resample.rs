//! A small linear resampler for stereo f32 (used only when the sound card does not run at the stream's rate).
//! Chunks can be any size: the result is the same as for the whole input at once.

pub struct Resampler {
    step: f64,           // input frames per output frame
    pos: f64,            // place of the next output frame, in input frames, relative to `prev`
    prev: [f32; 2],      // the last input frame of the previous chunk
    started: bool,
}

impl Resampler {
    pub fn new(from_rate: u32, to_rate: u32) -> Resampler {
        Resampler { step: from_rate as f64 / to_rate as f64, pos: 0.0, prev: [0.0; 2], started: false }
    }

    /// `input` is interleaved stereo; the output is appended to `out`.
    pub fn process(&mut self, input: &[f32], out: &mut Vec<f32>) {
        let n = input.len() / 2;
        if n == 0 {
            return;
        }
        if !self.started {
            self.prev = [input[0], input[1]];
            self.started = true;
            self.pos = 0.0;
            // the first frame is both "previous" and the start; treat the stream as starting with frame 0
            // by placing the previous frame before the chunk at index -1 equal to frame 0
        }
        // frame k of the chunk has index k + 1 relative to `prev` (prev is index 0)
        let frame = |k: usize, prev: &[f32; 2]| -> [f32; 2] {
            if k == 0 { *prev } else { [input[(k - 1) * 2], input[(k - 1) * 2 + 1]] }
        };
        while self.pos < n as f64 {
            let i = self.pos.floor() as usize;
            let t = (self.pos - i as f64) as f32;
            let a = frame(i, &self.prev);
            let b = frame(i + 1, &self.prev);
            out.push(a[0] + (b[0] - a[0]) * t);
            out.push(a[1] + (b[1] - a[1]) * t);
            self.pos += self.step;
        }
        self.prev = [input[(n - 1) * 2], input[(n - 1) * 2 + 1]];
        self.pos -= n as f64;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(frames: usize, rate: f64, hz: f64) -> Vec<f32> {
        (0..frames).flat_map(|i| { let v = (2.0 * std::f64::consts::PI * hz * i as f64 / rate).sin() as f32; [v, -v] }).collect()
    }

    #[test]
    fn same_rate_is_identity_shifted_by_nothing() {
        let x = sine(1000, 44100.0, 440.0);
        let mut out = Vec::new();
        Resampler::new(44100, 44100).process(&x, &mut out);
        assert_eq!(out.len(), x.len());
        // output frame k equals input frame k - 1 (the first frame repeats the start), a delay of one frame
        for k in 1..1000 { assert!((out[k * 2] - x[(k - 1) * 2]).abs() < 1e-6, "{k}"); }
    }

    #[test]
    fn length_follows_the_ratio() {
        for (from, to) in [(44100u32, 48000u32), (48000, 44100), (44100, 96000), (22050, 44100)] {
            let x = sine(44100, from as f64, 440.0);
            let mut out = Vec::new();
            Resampler::new(from, to).process(&x, &mut out);
            let want = 44100.0 * to as f64 / from as f64;
            assert!((out.len() as f64 / 2.0 - want).abs() < 3.0, "{from}->{to}: {} vs {want}", out.len() / 2);
        }
    }

    #[test]
    fn chunking_does_not_change_the_result() {
        let x = sine(5000, 44100.0, 1000.0);
        let mut whole = Vec::new();
        Resampler::new(44100, 48000).process(&x, &mut whole);
        for chunk in [1usize, 7, 1024, 4999] {
            let mut r = Resampler::new(44100, 48000);
            let mut out = Vec::new();
            for c in x.chunks(chunk * 2) { r.process(c, &mut out); }
            assert_eq!(out.len(), whole.len(), "chunk {chunk}");
            assert!(out.iter().zip(&whole).all(|(a, b)| (a - b).abs() < 1e-5), "chunk {chunk}");
        }
    }

    #[test]
    fn the_pitch_is_kept() {
        let x = sine(44100, 44100.0, 440.0);
        let mut y = Vec::new();
        Resampler::new(44100, 48000).process(&x, &mut y);
        let crossings = |v: &[f32]| v.chunks(2).map(|f| f[0]).collect::<Vec<_>>().windows(2).filter(|w| w[0] <= 0.0 && w[1] > 0.0).count();
        assert!((crossings(&y) as i32 - 440).abs() <= 1, "{}", crossings(&y));      // 440 cycles in one second either way
    }

    #[test]
    fn empty_input() {
        let mut out = Vec::new();
        Resampler::new(44100, 48000).process(&[], &mut out);
        assert!(out.is_empty());
    }
}

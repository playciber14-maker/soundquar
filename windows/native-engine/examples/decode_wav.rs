//! `decode_wav <out.wav> <init.mp4> <seg...>`: decodes a sample with the engine's own code into a 32-bit float WAV
//! (to compare with ffmpeg by ear or by numbers).
use native_engine::{decode::AacDecoder, demux::{parse_init, parse_segment}};
use std::io::Write;

fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a.len() < 4 { eprintln!("usage: decode_wav <out.wav> <init.mp4> <seg...>"); std::process::exit(2); }
    let init = parse_init(&std::fs::read(&a[2]).unwrap()).unwrap();
    let mut dec = AacDecoder::new(&init.asc).unwrap();
    let mut pcm: Vec<f32> = Vec::new();
    for p in &a[3..] {
        let seg = std::fs::read(p).unwrap();
        let f = parse_segment(&seg, &init).unwrap();
        for fr in &f.frames { pcm.extend_from_slice(dec.decode(f.bytes(&seg, fr), fr.ts).unwrap()); }
    }
    let ch = dec.info.channels as u32;
    let rate = dec.info.sample_rate;
    let n = (pcm.len() * 4) as u32;
    let mut w = std::fs::File::create(&a[1]).unwrap();
    w.write_all(b"RIFF").unwrap(); w.write_all(&(36 + n).to_le_bytes()).unwrap(); w.write_all(b"WAVEfmt ").unwrap();
    w.write_all(&16u32.to_le_bytes()).unwrap(); w.write_all(&3u16.to_le_bytes()).unwrap(); w.write_all(&(ch as u16).to_le_bytes()).unwrap();
    w.write_all(&rate.to_le_bytes()).unwrap(); w.write_all(&(rate * ch * 4).to_le_bytes()).unwrap();
    w.write_all(&((ch * 4) as u16).to_le_bytes()).unwrap(); w.write_all(&32u16.to_le_bytes()).unwrap();
    w.write_all(b"data").unwrap(); w.write_all(&n.to_le_bytes()).unwrap();
    for s in &pcm { w.write_all(&s.to_le_bytes()).unwrap(); }
    println!("{} samples, {:.3} s", pcm.len() / ch as usize, pcm.len() as f64 / ch as f64 / rate as f64);
}

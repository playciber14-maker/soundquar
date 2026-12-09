//! Tests on the live HLS sample of stage E0 (30 s of a real track: init + 3 segments per preset, and the ffmpeg decode as the
//! reference). The sample is copyrighted music and is NOT in the repository: set `SQ_E0_SAMPLE` to the folder that holds it.
//! Without it these tests print "skipped" and pass (the report says how many ran).
use native_engine::decode::AacDecoder;
use native_engine::demux::{parse_init, parse_segment};
use native_engine::hls::{parse, Playlist};
use std::path::PathBuf;

fn dir() -> Option<PathBuf> {
    let d = PathBuf::from(std::env::var_os("SQ_E0_SAMPLE")?);
    d.join("init_aac_160k.bin").exists().then_some(d)
}

fn reference(d: &std::path::Path, name: &str) -> Vec<f32> {
    std::fs::read(d.join(name)).unwrap().chunks_exact(4).map(|c| f32::from_le_bytes(c.try_into().unwrap())).collect()
}

fn snr_db(a: &[f32], r: &[f32]) -> f64 {
    let (mut se, mut sr) = (0f64, 0f64);
    for (x, y) in a.iter().zip(r) {
        se += ((*x - *y) as f64).powi(2);
        sr += (*y as f64).powi(2);
    }
    if se == 0.0 { 999.0 } else { 10.0 * (sr / se).log10() }
}

fn decode_all(d: &std::path::Path, preset: &str) -> Vec<f32> {
    let init = parse_init(&std::fs::read(d.join(format!("init_{preset}.bin"))).unwrap()).unwrap();
    let mut dec = AacDecoder::new(&init.asc).unwrap();
    let mut pcm = Vec::new();
    for i in 0..3 {
        let seg = std::fs::read(d.join(format!("seg{i}_{preset}.bin"))).unwrap();
        let f = parse_segment(&seg, &init).unwrap();
        for fr in &f.frames {
            pcm.extend_from_slice(dec.decode(f.bytes(&seg, fr), fr.ts).unwrap());
        }
    }
    pcm
}

#[test]
fn init_and_segments_of_the_live_sample() {
    let Some(d) = dir() else { eprintln!("skipped: SQ_E0_SAMPLE not set"); return };
    for preset in ["aac_160k", "aac_96k"] {
        let init = parse_init(&std::fs::read(d.join(format!("init_{preset}.bin"))).unwrap()).unwrap();
        assert_eq!((init.timescale, init.sample_rate, init.channels, init.start_skip), (44100, 44100, 2, 0), "{preset}");
        assert_eq!(init.asc, vec![0x12, 0x10]);
        let counts: Vec<usize> = (0..3).map(|i| parse_segment(&std::fs::read(d.join(format!("seg{i}_{preset}.bin"))).unwrap(), &init).unwrap().frames.len()).collect();
        assert_eq!(counts, vec![431, 431, 430], "{preset}");
        let seg1 = parse_segment(&std::fs::read(d.join(format!("seg1_{preset}.bin"))).unwrap(), &init).unwrap();
        assert_eq!(seg1.base_time, 441344);
    }
}

#[test]
fn decoding_matches_ffmpeg() {
    let Some(d) = dir() else { eprintln!("skipped: SQ_E0_SAMPLE not set"); return };
    for (preset, refname, min_snr) in [("aac_160k", "ref160.f32", 100.0), ("aac_96k", "ref96.f32", 90.0)] {
        let ours = decode_all(&d, preset);
        let r = reference(&d, refname);
        assert_eq!(ours.len(), r.len(), "{preset}: sample count");
        assert_eq!(ours.len() / 2, 1_323_008);
        let snr = snr_db(&ours, &r);
        assert!(snr > min_snr, "{preset}: SNR {snr:.1} dB");
        let rms = (ours.iter().map(|x| (*x as f64).powi(2)).sum::<f64>() / ours.len() as f64).sqrt();
        assert!(rms > 0.05, "{preset}: the sound is not silent (rms {rms})");
    }
}

#[test]
fn a_seek_with_two_frames_of_pre_roll_matches_ffmpeg() {
    let Some(d) = dir() else { eprintln!("skipped: SQ_E0_SAMPLE not set"); return };
    let init = parse_init(&std::fs::read(d.join("init_aac_160k.bin")).unwrap()).unwrap();
    let seg = std::fs::read(d.join("seg1_aac_160k.bin")).unwrap();
    let f = parse_segment(&seg, &init).unwrap();
    let r = reference(&d, "ref160.f32");
    let target = 200usize;                                // frame 200 of segment 1, a cold decoder, 2 frames of pre-roll
    let mut dec = AacDecoder::new(&init.asc).unwrap();
    for k in target - 2..target {
        dec.decode(f.bytes(&seg, &f.frames[k]), f.frames[k].ts).unwrap();
    }
    let mut ours = Vec::new();
    for k in target..target + 20 {
        ours.extend_from_slice(dec.decode(f.bytes(&seg, &f.frames[k]), f.frames[k].ts).unwrap());
    }
    let from = (431 + target) * 1024 * 2;
    let snr = snr_db(&ours, &r[from..from + ours.len()]);
    assert!(snr > 100.0, "SNR after the seek {snr:.1} dB");
    // and without pre-roll the first frame is NOT right: this is why the pre-roll is needed
    let mut cold = AacDecoder::new(&init.asc).unwrap();
    let first = cold.decode(f.bytes(&seg, &f.frames[target]), f.frames[target].ts).unwrap().to_vec();
    assert!(snr_db(&first, &r[from..from + first.len()]) < 60.0, "a cold first frame should differ from the reference");
}

#[test]
fn the_real_playlists_parse() {
    let Some(d) = dir() else { eprintln!("skipped: SQ_E0_SAMPLE not set"); return };
    for preset in ["aac_160k", "aac_96k"] {
        let text = std::fs::read_to_string(d.join(format!("playlist_{preset}.m3u8"))).unwrap();
        let Playlist::Media(m) = parse(&text, "https://playback.media-streaming.soundcloud.cloud/x/y/playlist.m3u8").unwrap() else { panic!("master?") };
        assert_eq!(m.segments.len(), 13, "{preset}");
        assert!(m.map.is_some());
        assert!((m.total_duration() - 123.475).abs() < 0.01, "{preset}: {}", m.total_duration());    // duration_ms=123475 in the track
        assert_eq!(m.locate(60.0).index, 5);
    }
}

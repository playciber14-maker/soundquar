//! Fragmented MP4 (what SoundCloud's AAC HLS uses, stage E0): the init segment gives the AAC configuration, every media
//! segment (`styp sidx moof mdat`) gives raw AAC frames. Everything is bounds-checked: damaged data is an `Err`, never a panic.
use crate::asc;
use crate::error::{EngineError, Result};

fn bad(what: &str) -> EngineError {
    EngineError::Format(format!("mp4: {what}"))
}

fn slice(b: &[u8], at: usize, n: usize) -> Result<&[u8]> {
    at.checked_add(n).and_then(|e| b.get(at..e)).ok_or_else(|| bad("truncated"))
}
fn u32_at(b: &[u8], at: usize) -> Result<u32> {
    Ok(u32::from_be_bytes(slice(b, at, 4)?.try_into().unwrap()))
}
fn u64_at(b: &[u8], at: usize) -> Result<u64> {
    Ok(u64::from_be_bytes(slice(b, at, 8)?.try_into().unwrap()))
}

#[derive(Debug, Clone, Copy)]
struct BoxRef {
    kind: [u8; 4],
    start: usize,
    body: usize,
    end: usize,
}

fn boxes(b: &[u8], from: usize, to: usize) -> Result<Vec<BoxRef>> {
    let mut v = Vec::new();
    let mut i = from;
    while i < to {
        if to - i < 8 {
            return Err(bad("truncated box header"));
        }
        let mut size = u32_at(b, i)? as u64;
        let kind: [u8; 4] = slice(b, i + 4, 4)?.try_into().unwrap();
        let mut head = 8usize;
        if size == 1 {
            size = u64_at(b, i + 8)?;
            head = 16;
        } else if size == 0 {
            size = (to - i) as u64;
        }
        if size < head as u64 || size > (to - i) as u64 {
            return Err(bad("box size is out of range (truncated download?)"));
        }
        v.push(BoxRef { kind, start: i, body: i + head, end: i + size as usize });
        i += size as usize;
    }
    Ok(v)
}

fn child(b: &[u8], parent: BoxRef, kind: &[u8; 4], skip: usize) -> Result<Option<BoxRef>> {
    Ok(boxes(b, parent.body + skip, parent.end)?.into_iter().find(|x| &x.kind == kind))
}

/// What the init segment says.
#[derive(Debug, Clone, PartialEq)]
pub struct InitInfo {
    /// AudioSpecificConfig bytes for the decoder.
    pub asc: Vec<u8>,
    pub timescale: u32,
    pub sample_rate: u32,
    pub channels: u8,
    /// Default duration of one frame from `trex` (0 = not given).
    pub default_duration: u32,
    /// Edit list: media time (in `timescale` units) where playback starts; the frames before it are encoder delay.
    pub start_skip: u64,
}

fn descriptor_len(b: &[u8], i: &mut usize) -> Result<usize> {
    let mut n = 0usize;
    for _ in 0..4 {
        let c = *b.get(*i).ok_or_else(|| bad("esds is too short"))?;
        *i += 1;
        n = (n << 7) | (c & 0x7f) as usize;
        if c & 0x80 == 0 {
            return Ok(n);
        }
    }
    Err(bad("bad descriptor length"))
}

/// AudioSpecificConfig from the body of an `esds` box.
fn asc_from_esds(b: &[u8]) -> Result<Vec<u8>> {
    let mut i = 4; // version and flags
    while i < b.len() {
        let tag = b[i];
        i += 1;
        let len = descriptor_len(b, &mut i)?;
        match tag {
            0x03 => {
                let fl = *b.get(i + 2).ok_or_else(|| bad("esds is too short"))?;
                i += 3;
                if fl & 0x80 != 0 { i += 2; }
                if fl & 0x40 != 0 { i += 1 + *b.get(i).ok_or_else(|| bad("esds is too short"))? as usize; }
                if fl & 0x20 != 0 { i += 2; }
            }
            0x04 => i += 13,
            0x05 => return Ok(slice(b, i, len)?.to_vec()),
            _ => i += len,
        }
    }
    Err(bad("no AudioSpecificConfig in esds"))
}

pub fn parse_init(b: &[u8]) -> Result<InitInfo> {
    let top = boxes(b, 0, b.len())?;
    let moov = top.iter().find(|x| &x.kind == b"moov").ok_or_else(|| bad("no moov in the init segment"))?;
    let trak = child(b, *moov, b"trak", 0)?.ok_or_else(|| bad("no trak"))?;
    let mdia = child(b, trak, b"mdia", 0)?.ok_or_else(|| bad("no mdia"))?;
    let mdhd = child(b, mdia, b"mdhd", 0)?.ok_or_else(|| bad("no mdhd"))?;
    let timescale = if slice(b, mdhd.body, 1)?[0] == 1 { u32_at(b, mdhd.body + 20)? } else { u32_at(b, mdhd.body + 12)? };
    let minf = child(b, mdia, b"minf", 0)?.ok_or_else(|| bad("no minf"))?;
    let stbl = child(b, minf, b"stbl", 0)?.ok_or_else(|| bad("no stbl"))?;
    let stsd = child(b, stbl, b"stsd", 0)?.ok_or_else(|| bad("no stsd"))?;
    let entries = boxes(b, stsd.body + 8, stsd.end)?;
    let entry = entries.first().ok_or_else(|| bad("empty stsd"))?;
    if &entry.kind != b"mp4a" {
        return Err(EngineError::Unsupported(format!("codec {}", String::from_utf8_lossy(&entry.kind))));
    }
    let esds = child(b, *entry, b"esds", 28)?.ok_or_else(|| bad("no esds"))?;
    let asc_bytes = asc_from_esds(slice(b, esds.body, esds.end - esds.body)?)?;
    let a = asc::parse(&asc_bytes)?;

    let mut default_duration = 0;
    if let Some(mvex) = child(b, *moov, b"mvex", 0)? {
        if let Some(trex) = child(b, mvex, b"trex", 0)? {
            default_duration = u32_at(b, trex.body + 12)?;
        }
    }
    // the first edit with a real media time (-1 is an empty edit)
    let mut start_skip = 0u64;
    if let Some(edts) = child(b, trak, b"edts", 0)? {
        if let Some(elst) = child(b, edts, b"elst", 0)? {
            let v1 = slice(b, elst.body, 1)?[0] == 1;
            let n = u32_at(b, elst.body + 4)? as usize;
            let step = if v1 { 20 } else { 12 };
            for k in 0..n.min(64) {
                let at = elst.body + 8 + k * step;
                let media_time: i64 = if v1 { u64_at(b, at + 8)? as i64 } else { u32_at(b, at + 4)? as i32 as i64 };
                if media_time >= 0 {
                    start_skip = media_time as u64;
                    break;
                }
            }
        }
    }
    Ok(InitInfo { asc: asc_bytes, timescale, sample_rate: a.sample_rate, channels: a.channels, default_duration, start_skip })
}

/// One AAC frame inside the segment bytes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Frame {
    pub start: usize,
    pub len: usize,
    /// Place of the frame in the stream, in `timescale` units (`tfdt` plus the durations before it).
    pub ts: u64,
    pub dur: u32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SegmentFrames {
    pub base_time: u64,
    pub frames: Vec<Frame>,
}

impl SegmentFrames {
    pub fn bytes<'a>(&self, seg: &'a [u8], f: &Frame) -> &'a [u8] {
        &seg[f.start..f.start + f.len]
    }

    /// Index of the frame that holds stream time `ts` (the first frame that ends after it); `frames.len()` when past the end.
    pub fn frame_at(&self, ts: u64) -> usize {
        self.frames.iter().position(|f| f.ts + f.dur as u64 > ts).unwrap_or(self.frames.len())
    }
}

/// Reads the frames of one media segment. `init` supplies the default frame duration (1024 when nothing says otherwise).
pub fn parse_segment(seg: &[u8], init: &InitInfo) -> Result<SegmentFrames> {
    let mut out = SegmentFrames { base_time: 0, frames: Vec::new() };
    let mut got_base = false;
    for moof in boxes(seg, 0, seg.len())?.into_iter().filter(|x| &x.kind == b"moof") {
        for traf in boxes(seg, moof.body, moof.end)?.into_iter().filter(|x| &x.kind == b"traf") {
            let (mut def_dur, mut def_size) = (if init.default_duration > 0 { init.default_duration } else { 1024 }, None::<u32>);
            let mut base_off: Option<u64> = None;
            let mut time: Option<u64> = None;
            let mut next_pos: Option<usize> = None;
            for b in boxes(seg, traf.body, traf.end)? {
                match &b.kind {
                    b"tfhd" => {
                        let fl = u32_at(seg, b.body)? & 0xff_ffff;
                        let mut p = b.body + 8; // after flags and track id
                        if fl & 0x1 != 0 { base_off = Some(u64_at(seg, p)?); p += 8; }
                        if fl & 0x2 != 0 { p += 4; }
                        if fl & 0x8 != 0 { def_dur = u32_at(seg, p)?; p += 4; }
                        if fl & 0x10 != 0 { def_size = Some(u32_at(seg, p)?); }
                    }
                    b"tfdt" => {
                        let t = if slice(seg, b.body, 1)?[0] == 1 { u64_at(seg, b.body + 4)? } else { u32_at(seg, b.body + 4)? as u64 };
                        time = Some(t);
                        if !got_base { out.base_time = t; got_base = true; }
                    }
                    b"trun" => {
                        let fl = u32_at(seg, b.body)? & 0xff_ffff;
                        let n = u32_at(seg, b.body + 4)? as usize;
                        let mut p = b.body + 8;
                        let mut pos = next_pos.unwrap_or(0);
                        if fl & 0x1 != 0 {
                            let off = u32_at(seg, p)? as i32 as i64;
                            p += 4;
                            let base = base_off.map(|x| x as i64).unwrap_or(moof.start as i64);
                            let at = base + off;
                            if at < 0 { return Err(bad("negative data offset")); }
                            pos = at as usize;
                        } else if next_pos.is_none() {
                            return Err(bad("trun without data offset"));
                        }
                        if fl & 0x4 != 0 { p += 4; }
                        let mut t = time.unwrap_or(out.base_time);
                        for _ in 0..n {
                            let dur = if fl & 0x100 != 0 { let d = u32_at(seg, p)?; p += 4; d } else { def_dur };
                            let size = if fl & 0x200 != 0 { let s = u32_at(seg, p)?; p += 4; s } else { def_size.ok_or_else(|| bad("no sample size"))? } as usize;
                            if fl & 0x400 != 0 { p += 4; }
                            if fl & 0x800 != 0 { p += 4; }
                            let end = pos.checked_add(size).ok_or_else(|| bad("sample size overflow"))?;
                            if end > seg.len() { return Err(bad("frame data is cut off (truncated download?)")); }
                            out.frames.push(Frame { start: pos, len: size, ts: t, dur });
                            t += dur as u64;
                            pos = end;
                        }
                        time = Some(t);
                        next_pos = Some(pos);
                    }
                    _ => {}
                }
            }
        }
    }
    if out.frames.is_empty() {
        return Err(bad("segment has no frames"));
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testutil::*;

    const ASC: [u8; 2] = [0x12, 0x10];

    #[test]
    fn init_info() {
        let i = parse_init(&build_init(&InitOpts::default())).unwrap();
        assert_eq!(i, InitInfo { asc: ASC.to_vec(), timescale: 44100, sample_rate: 44100, channels: 2, default_duration: 0, start_skip: 0 });
    }

    #[test]
    fn init_with_edit_list_trex_and_version1_mdhd() {
        let i = parse_init(&build_init(&InitOpts { elst: Some((-1, 2112)), mdhd_v1: true, trex_dur: 1024, ..Default::default() })).unwrap();
        assert_eq!(i.start_skip, 2112);                 // the empty edit (-1) is passed over
        assert_eq!(i.timescale, 44100);
        assert_eq!(i.default_duration, 1024);
        let i = parse_init(&build_init(&InitOpts { elst: Some((1105, 0)), elst_v1: true, ..Default::default() })).unwrap();
        assert_eq!(i.start_skip, 1105);
    }

    #[test]
    fn init_with_a_long_esds_descriptor_form() {
        let i = parse_init(&build_init(&InitOpts { esds_long_lengths: true, ..Default::default() })).unwrap();
        assert_eq!(i.asc, ASC.to_vec());
    }

    #[test]
    fn init_that_is_not_aac_or_damaged() {
        assert!(matches!(parse_init(&build_init(&InitOpts { codec: *b"opus", ..Default::default() })), Err(EngineError::Unsupported(_))));
        assert!(parse_init(&[]).is_err());
        let good = build_init(&InitOpts::default());
        for cut in [1, 7, 8, 20, good.len() / 2, good.len() - 1] {
            assert!(parse_init(&good[..cut]).is_err(), "cut at {cut}");
        }
    }

    #[test]
    fn segment_frames_match_what_was_put_in() {
        let (seg, payloads) = build_segment(&SegOpts { base_time: 441344, sizes: vec![300, 5, 410, 1], ..Default::default() });
        let init = parse_init(&build_init(&InitOpts::default())).unwrap();
        let f = parse_segment(&seg, &init).unwrap();
        assert_eq!(f.base_time, 441344);
        assert_eq!(f.frames.len(), 4);
        for (i, fr) in f.frames.iter().enumerate() {
            assert_eq!(f.bytes(&seg, fr), &payloads[i][..], "frame {i}");
            assert_eq!(fr.ts, 441344 + 1024 * i as u64);
            assert_eq!(fr.dur, 1024);
        }
    }

    #[test]
    fn segment_variants() {
        let init = parse_init(&build_init(&InitOpts::default())).unwrap();
        // 32-bit tfdt, per-sample durations in trun, sidx and styp present or absent, base_data_offset instead of moof-relative
        for o in [
            SegOpts { tfdt_v0: true, ..Default::default() },
            SegOpts { trun_durations: Some(vec![1024, 1000, 1024, 900]), ..Default::default() },
            SegOpts { with_sidx: false, with_styp: false, ..Default::default() },
            SegOpts { base_data_offset: true, ..Default::default() },
            SegOpts { default_in_trex: true, ..Default::default() },
        ] {
            let (seg, payloads) = build_segment(&SegOpts { base_time: 5000, sizes: vec![10, 20, 30, 40], ..o.clone() });
            let f = parse_segment(&seg, &init).unwrap_or_else(|e| panic!("{o:?}: {e}"));
            assert_eq!(f.base_time, 5000, "{o:?}");
            let payload_ok = f.frames.iter().zip(&payloads).all(|(fr, p)| f.bytes(&seg, fr) == &p[..]);
            assert!(payload_ok, "{o:?}");
            if let Some(d) = &o.trun_durations {
                let times: Vec<u64> = f.frames.iter().map(|x| x.ts).collect();
                assert_eq!(times, vec![5000, 6024, 7024, 8048], "{o:?}");
                assert_eq!(f.frames.iter().map(|x| x.dur).collect::<Vec<_>>(), d.clone());
            }
        }
    }

    #[test]
    fn two_fragments_in_one_segment() {
        let init = parse_init(&build_init(&InitOpts::default())).unwrap();
        let (a, pa) = build_segment(&SegOpts { base_time: 0, sizes: vec![11, 12], with_styp: true, ..Default::default() });
        let (b, pb) = build_segment(&SegOpts { base_time: 2048, sizes: vec![13], with_styp: false, with_sidx: false, ..Default::default() });
        let seg = [a.clone(), b.clone()].concat();
        // the second moof's offsets are relative to ITS moof, so the layout stays valid when appended
        let f = parse_segment(&seg, &init).unwrap();
        assert_eq!(f.frames.len(), 3);
        assert_eq!(f.bytes(&seg, &f.frames[2]), &pb[0][..]);
        assert_eq!(f.bytes(&seg, &f.frames[1]), &pa[1][..]);
        assert_eq!(f.frames[2].ts, 2048);
    }

    #[test]
    fn truncated_or_damaged_segments_are_errors_not_panics() {
        let init = parse_init(&build_init(&InitOpts::default())).unwrap();
        let (seg, _) = build_segment(&SegOpts { sizes: vec![100, 100, 100], ..Default::default() });
        for cut in 0..seg.len() {
            // every prefix: an error, or (when the cut is exactly at a box end) a segment with fewer frames; never a panic
            let _ = parse_segment(&seg[..cut], &init);
        }
        assert!(parse_segment(&seg[..seg.len() - 1], &init).is_err());      // mdat cut short
        assert!(parse_segment(&[], &init).is_err());
        let mut bad_size = seg.clone();
        let at = bad_size.windows(4).position(|w| w == b"trun").unwrap();
        bad_size[at + 8..at + 12].copy_from_slice(&u32::MAX.to_be_bytes());   // sample count of 4 billion
        assert!(parse_segment(&bad_size, &init).is_err());
        // a frame size that points past the data while every box size is still right (a damaged `trun`, not a cut download)
        let (mut big, _) = build_segment(&SegOpts { sizes: vec![100, 100], ..Default::default() });
        let at = big.windows(4).position(|w| w == b"trun").unwrap() + 4 + 4 + 4 + 4 + 4;    // after flags, count, data offset: the first size
        big[at..at + 4].copy_from_slice(&5000u32.to_be_bytes());
        assert!(matches!(parse_segment(&big, &init), Err(EngineError::Format(_))));
        // random garbage never panics
        let mut x = 12345u32;
        for _ in 0..300 {
            let junk: Vec<u8> = (0..200).map(|_| { x = x.wrapping_mul(1664525).wrapping_add(1013904223); (x >> 24) as u8 }).collect();
            let _ = parse_segment(&junk, &init);
            let _ = parse_init(&junk);
        }
    }

    #[test]
    fn frame_at_finds_the_frame_that_holds_a_time() {
        let init = parse_init(&build_init(&InitOpts::default())).unwrap();
        let (seg, _) = build_segment(&SegOpts { base_time: 10_000, sizes: vec![1, 1, 1], ..Default::default() });
        let f = parse_segment(&seg, &init).unwrap();
        assert_eq!(f.frame_at(0), 0);
        assert_eq!(f.frame_at(10_000), 0);
        assert_eq!(f.frame_at(11_023), 0);
        assert_eq!(f.frame_at(11_024), 1);
        assert_eq!(f.frame_at(13_071), 2);
        assert_eq!(f.frame_at(13_072), 3);            // past the end
    }
}

//! HLS playlist parser. Reads only what SoundCloud's AAC streams use (checked on a live sample in stage E0:
//! version 7, `EXT-X-MAP`, `EXTINF`, `ENDLIST`) and refuses everything we cannot play, so the caller falls back to the site.
use crate::error::{EngineError, Result};

#[derive(Debug, Clone, PartialEq)]
pub struct Segment {
    pub url: String,
    /// Seconds, from `EXTINF`.
    pub duration: f64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct MediaPlaylist {
    pub target_duration: f64,
    /// Address of the initialisation segment (`EXT-X-MAP`).
    pub map: Option<String>,
    pub segments: Vec<Segment>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Variant {
    pub url: String,
    pub bandwidth: u64,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Playlist {
    Media(MediaPlaylist),
    Master(Vec<Variant>),
}

/// Where a position falls in the playlist.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Locate {
    pub index: usize,
    /// Seconds from the start of that segment.
    pub offset: f64,
}

impl MediaPlaylist {
    pub fn total_duration(&self) -> f64 {
        self.segments.iter().map(|s| s.duration).sum()
    }

    /// The segment that holds second `t`. A position exactly on a boundary belongs to the next segment;
    /// a position past the end gives the last segment at its end.
    pub fn locate(&self, t: f64) -> Locate {
        let t = if t.is_finite() { t.max(0.0) } else { 0.0 };
        let mut start = 0.0;
        for (i, s) in self.segments.iter().enumerate() {
            if t < start + s.duration {
                return Locate { index: i, offset: t - start };
            }
            start += s.duration;
        }
        let last = self.segments.len().saturating_sub(1);
        Locate { index: last, offset: self.segments.get(last).map(|s| s.duration).unwrap_or(0.0) }
    }
}

/// The variant with the highest bandwidth (a master playlist is only followed when SoundCloud hands one out).
pub fn best_variant(v: &[Variant]) -> Option<&Variant> {
    v.iter().max_by_key(|x| x.bandwidth)
}

/// `KEY=value,KEY="quoted, value"` → pairs.
fn attributes(s: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    let mut chars = s.chars().peekable();
    loop {
        let mut key = String::new();
        while let Some(&c) = chars.peek() {
            if c == '=' || c == ',' { break; }
            key.push(c);
            chars.next();
        }
        if chars.peek() == Some(&'=') {
            chars.next();
            let mut val = String::new();
            if chars.peek() == Some(&'"') {
                chars.next();
                while let Some(c) = chars.next() {
                    if c == '"' { break; }
                    val.push(c);
                }
            } else {
                while let Some(&c) = chars.peek() {
                    if c == ',' { break; }
                    val.push(c);
                    chars.next();
                }
            }
            out.push((key.trim().to_string(), val));
        } else if !key.trim().is_empty() {
            out.push((key.trim().to_string(), String::new()));
        }
        match chars.next() {
            Some(',') => continue,
            _ => break,
        }
    }
    out
}

fn attr<'a>(list: &'a [(String, String)], key: &str) -> Option<&'a str> {
    list.iter().find(|(k, _)| k == key).map(|(_, v)| v.as_str())
}

/// An address split into `scheme://host` and the rest (`/path?query`). Only http and https are accepted.
fn split_origin(a: &str) -> Option<(&str, &str)> {
    let rest = a.strip_prefix("https://").map(|r| ("https://", r)).or_else(|| a.strip_prefix("http://").map(|r| ("http://", r)))?;
    let host_end = rest.1.find(['/', '?', '#']).unwrap_or(rest.1.len());
    if host_end == 0 {
        return None;
    }
    let origin_len = rest.0.len() + host_end;
    Some((&a[..origin_len], &a[origin_len..]))
}

/// `reference` (absolute, `//host/..`, `/path`, or relative) resolved against the playlist address `base`.
/// Enough for what HLS playlists hold; fragments are dropped, `.` and `..` are folded.
pub fn resolve(base: &str, reference: &str) -> Result<String> {
    let bad = || EngineError::Format(format!("bad address in playlist: {reference}"));
    let (origin, base_rest) = split_origin(base).ok_or_else(|| EngineError::Format("bad playlist address".into()))?;
    let reference = reference.split('#').next().unwrap_or("");
    if reference.is_empty() || reference.chars().any(|c| c.is_control() || c == ' ') {
        return Err(bad());
    }
    if reference.starts_with("https://") || reference.starts_with("http://") {
        return split_origin(reference).map(|_| reference.to_string()).ok_or_else(bad);
    }
    // any other scheme (ftp:, data:, file:, ...) is refused
    if let Some(i) = reference.find(':') {
        let head = &reference[..i];
        if !head.is_empty() && head.chars().all(|c| c.is_ascii_alphanumeric() || "+-.".contains(c)) && !reference[..i].contains('/') {
            return Err(bad());
        }
    }
    if let Some(r) = reference.strip_prefix("//") {
        let scheme = if origin.starts_with("https") { "https:" } else { "http:" };
        let full = format!("{scheme}//{r}");
        return split_origin(&full).map(|_| full.clone()).ok_or_else(bad);
    }
    let (path_part, query) = match reference.split_once('?') {
        Some((p, q)) => (p, Some(q)),
        None => (reference, None),
    };
    let base_path = base_rest.split(['?', '#']).next().unwrap_or("");
    let joined = if path_part.starts_with('/') {
        path_part.to_string()
    } else {
        let dir = &base_path[..base_path.rfind('/').map(|i| i + 1).unwrap_or(0)];
        format!("{}{}", if dir.is_empty() { "/" } else { dir }, path_part)
    };
    let mut parts: Vec<&str> = Vec::new();
    let segs: Vec<&str> = joined.split('/').collect();
    for (i, seg) in segs.iter().enumerate() {
        match *seg {
            "." => {}
            ".." => { parts.pop(); }
            "" if i == 0 => {}
            other => parts.push(other),
        }
    }
    let mut out = format!("{origin}/{}", parts.join("/"));
    if joined.ends_with("/.") || joined.ends_with("/..") { out.push('/'); }
    if let Some(q) = query {
        out.push('?');
        out.push_str(q);
    }
    Ok(out)
}

fn join(base: &str, reference: &str) -> Result<String> {
    resolve(base, reference)
}

/// Parses a playlist text. `base` is the address it was downloaded from (relative addresses are resolved against it).
pub fn parse(text: &str, base: &str) -> Result<Playlist> {
    split_origin(base).ok_or_else(|| EngineError::Format("bad playlist address".into()))?;
    let lines: Vec<&str> = text.lines().map(|l| l.trim()).filter(|l| !l.is_empty()).collect();
    if lines.first() != Some(&"#EXTM3U") {
        return Err(EngineError::Format("not a playlist (no #EXTM3U)".into()));
    }
    if lines.iter().any(|l| l.starts_with("#EXT-X-STREAM-INF")) {
        return parse_master(&lines, base);
    }

    let mut map = None;
    let mut target = 0.0;
    let mut ended = false;
    let mut pending: Option<f64> = None;
    let mut segments = Vec::new();
    for line in &lines {
        if let Some(rest) = line.strip_prefix("#EXT-X-KEY:") {
            let a = attributes(rest);
            if attr(&a, "METHOD").unwrap_or("NONE") != "NONE" {
                return Err(EngineError::Unsupported("encrypted stream".into()));
            }
        } else if line.starts_with("#EXT-X-BYTERANGE") {
            return Err(EngineError::Unsupported("byte-range segments".into()));
        } else if line.starts_with("#EXT-X-DISCONTINUITY") {
            return Err(EngineError::Unsupported("discontinuity in the stream".into()));
        } else if let Some(rest) = line.strip_prefix("#EXT-X-MAP:") {
            let a = attributes(rest);
            if attr(&a, "BYTERANGE").is_some() {
                return Err(EngineError::Unsupported("byte-range init segment".into()));
            }
            let uri = attr(&a, "URI").ok_or_else(|| EngineError::Format("EXT-X-MAP without URI".into()))?;
            map = Some(join(base, uri)?);
        } else if let Some(rest) = line.strip_prefix("#EXT-X-TARGETDURATION:") {
            target = rest.trim().parse().map_err(|_| EngineError::Format("bad TARGETDURATION".into()))?;
        } else if let Some(rest) = line.strip_prefix("#EXTINF:") {
            let d = rest.split(',').next().unwrap_or("").trim();
            let d: f64 = d.parse().map_err(|_| EngineError::Format("bad EXTINF".into()))?;
            if !d.is_finite() || d <= 0.0 {
                return Err(EngineError::Format("bad EXTINF".into()));
            }
            pending = Some(d);
        } else if line.starts_with("#EXT-X-ENDLIST") {
            ended = true;
        } else if !line.starts_with('#') {
            let d = pending.take().ok_or_else(|| EngineError::Format("segment address without EXTINF".into()))?;
            segments.push(Segment { url: join(base, line)?, duration: d });
        }
    }
    if segments.is_empty() {
        return Err(EngineError::Format("playlist has no segments".into()));
    }
    if !ended {
        return Err(EngineError::Unsupported("live stream (no ENDLIST)".into()));
    }
    Ok(Playlist::Media(MediaPlaylist { target_duration: target, map, segments }))
}

fn parse_master(lines: &[&str], base: &str) -> Result<Playlist> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < lines.len() {
        if let Some(rest) = lines[i].strip_prefix("#EXT-X-STREAM-INF:") {
            let a = attributes(rest);
            let bandwidth = attr(&a, "BANDWIDTH").and_then(|b| b.parse().ok()).unwrap_or(0);
            let uri = lines[i + 1..].iter().find(|l| !l.starts_with('#')).ok_or_else(|| EngineError::Format("variant without address".into()))?;
            out.push(Variant { url: join(base, uri)?, bandwidth });
        }
        i += 1;
    }
    if out.is_empty() {
        return Err(EngineError::Format("master playlist without variants".into()));
    }
    Ok(Playlist::Master(out))
}

#[cfg(test)]
mod tests {
    use super::*;

    const BASE: &str = "https://playback.example.cloud/abc/aac_160k/uuid/playlist.m3u8?sig=1";

    /// Same shape as the live sample of stage E0 (addresses are invented).
    fn sample() -> String {
        let mut s = String::from("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:10\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n");
        s += "#EXT-X-MAP:URI=\"https://playback.example.cloud/abc/aac_160k/uuid/init.mp4?sig=2\"\n";
        for (i, d) in [10.0078, 10.0078, 9.98458, 3.474286].iter().enumerate() {
            s += &format!("#EXTINF:{d:.6},\nhttps://playback.example.cloud/abc/aac_160k/uuid/data{i:03}.m4s?sig=3\n");
        }
        s + "#EXT-X-ENDLIST\n"
    }

    fn media(text: &str) -> MediaPlaylist {
        match parse(text, BASE).unwrap() {
            Playlist::Media(m) => m,
            other => panic!("not a media playlist: {other:?}"),
        }
    }

    #[test]
    fn reads_the_live_shape() {
        let m = media(&sample());
        assert_eq!(m.segments.len(), 4);
        assert_eq!(m.target_duration, 10.0);
        assert_eq!(m.map.as_deref(), Some("https://playback.example.cloud/abc/aac_160k/uuid/init.mp4?sig=2"));
        assert_eq!(m.segments[0].url, "https://playback.example.cloud/abc/aac_160k/uuid/data000.m4s?sig=3");
        assert!((m.segments[2].duration - 9.98458).abs() < 1e-9);
        assert!((m.total_duration() - 33.475).abs() < 0.001);
    }

    #[test]
    fn windows_line_endings_and_blank_lines() {
        let m = media(&sample().replace('\n', "\r\n\r\n"));
        assert_eq!(m.segments.len(), 4);
    }

    #[test]
    fn relative_addresses_are_resolved_against_the_playlist() {
        let t = "#EXTM3U\n#EXT-X-MAP:URI=\"init.mp4\"\n#EXTINF:10.0,\nseg0.m4s\n#EXTINF:5.0,\n../other/seg1.m4s?x=1\n#EXT-X-ENDLIST\n";
        let m = media(t);
        assert_eq!(m.map.as_deref(), Some("https://playback.example.cloud/abc/aac_160k/uuid/init.mp4"));
        assert_eq!(m.segments[0].url, "https://playback.example.cloud/abc/aac_160k/uuid/seg0.m4s");
        assert_eq!(m.segments[1].url, "https://playback.example.cloud/abc/aac_160k/other/seg1.m4s?x=1");
    }

    #[test]
    fn resolving_addresses() {
        let b = "https://h.example/a/b/list.m3u8?sig=1#frag";
        let r = |x: &str| resolve(b, x).unwrap();
        assert_eq!(r("seg.m4s"), "https://h.example/a/b/seg.m4s");
        assert_eq!(r("./seg.m4s?x=1"), "https://h.example/a/b/seg.m4s?x=1");
        assert_eq!(r("../seg.m4s"), "https://h.example/a/seg.m4s");
        assert_eq!(r("../../../../seg.m4s"), "https://h.example/seg.m4s");     // cannot climb above the root
        assert_eq!(r("/root/seg.m4s"), "https://h.example/root/seg.m4s");
        assert_eq!(r("//cdn.example/x.m4s"), "https://cdn.example/x.m4s");
        assert_eq!(r("http://other.example/x.m4s?q=1#f"), "http://other.example/x.m4s?q=1");
        assert_eq!(r("seg.m4s#frag"), "https://h.example/a/b/seg.m4s");
        assert_eq!(resolve("https://h.example", "x.m4s").unwrap(), "https://h.example/x.m4s");
        assert_eq!(resolve("https://h.example?x=1", "/x.m4s").unwrap(), "https://h.example/x.m4s");
        for bad in ["", "a b.m4s", "https://", "ftp://x/y", "data:audio/mp4;base64,AAAA", "file:///etc/passwd", "javascript:alert(1)"] {
            assert!(resolve(b, bad).is_err(), "{bad:?}");
        }
        assert_eq!(r("./seg:1.m4s?a=b:c"), "https://h.example/a/b/seg:1.m4s?a=b:c");     // a colon is fine after "./"
        assert!(resolve("ftp://h/x", "y").is_err());
        assert!(resolve("not a url", "y").is_err());
    }

    #[test]
    fn extinf_with_a_title() {
        let m = media("#EXTM3U\n#EXTINF:9.5,Some title\nhttps://h/a.m4s\n#EXT-X-ENDLIST\n");
        assert_eq!(m.segments[0].duration, 9.5);
    }

    #[test]
    fn encrypted_streams_are_refused() {
        let t = sample().replace("#EXT-X-MAP", "#EXT-X-KEY:METHOD=AES-128,URI=\"https://k/key\"\n#EXT-X-MAP");
        let e = parse(&t, BASE).unwrap_err();
        assert!(matches!(e, EngineError::Unsupported(_)) && e.is_permanent(), "{e:?}");
        // METHOD=NONE is harmless
        let t = sample().replace("#EXT-X-MAP", "#EXT-X-KEY:METHOD=NONE\n#EXT-X-MAP");
        assert!(parse(&t, BASE).is_ok());
    }

    #[test]
    fn live_byterange_and_discontinuity_are_refused() {
        assert!(matches!(parse(&sample().replace("#EXT-X-ENDLIST\n", ""), BASE), Err(EngineError::Unsupported(_))));
        assert!(matches!(parse(&sample().replace("#EXTINF:10.0078", "#EXT-X-BYTERANGE:100@0\n#EXTINF:10.0078"), BASE), Err(EngineError::Unsupported(_))));
        assert!(matches!(parse(&sample().replace("#EXTINF:9.98", "#EXT-X-DISCONTINUITY\n#EXTINF:9.98"), BASE), Err(EngineError::Unsupported(_))));
        assert!(matches!(parse(&sample().replace("URI=\"https://playback.example.cloud/abc/aac_160k/uuid/init.mp4?sig=2\"", "URI=\"i.mp4\",BYTERANGE=\"10@0\""), BASE), Err(EngineError::Unsupported(_))));
    }

    #[test]
    fn damaged_playlists_are_format_errors() {
        for t in ["", "hello", "#EXTM3U\n#EXT-X-ENDLIST\n", "#EXTM3U\n#EXTINF:x,\na.m4s\n#EXT-X-ENDLIST\n", "#EXTM3U\na.m4s\n#EXT-X-ENDLIST\n", "#EXTM3U\n#EXTINF:0,\na.m4s\n#EXT-X-ENDLIST\n", "#EXTM3U\n#EXTINF:-3,\na.m4s\n#EXT-X-ENDLIST\n"] {
            let e = parse(t, BASE).unwrap_err();
            assert!(matches!(e, EngineError::Format(_)) && !e.is_permanent(), "{t:?} -> {e:?}");
        }
        assert!(parse(&sample(), "not a url").is_err());
    }

    #[test]
    fn master_playlist_gives_variants() {
        let t = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=128000,CODECS=\"mp4a.40.2\"\nlow.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=256000,CODECS=\"mp4a.40.2, x\"\nhigh.m3u8\n";
        match parse(t, BASE).unwrap() {
            Playlist::Master(v) => {
                assert_eq!(v.len(), 2);
                assert_eq!(best_variant(&v).unwrap().url, "https://playback.example.cloud/abc/aac_160k/uuid/high.m3u8");
                assert_eq!(v[0].bandwidth, 128000);
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn attribute_lists() {
        let a = attributes("URI=\"a,b=c\",BYTERANGE=\"1@2\",X=5");
        assert_eq!(attr(&a, "URI"), Some("a,b=c"));
        assert_eq!(attr(&a, "BYTERANGE"), Some("1@2"));
        assert_eq!(attr(&a, "X"), Some("5"));
        assert_eq!(attr(&a, "Y"), None);
    }

    #[test]
    fn locate_positions() {
        let m = media(&sample());
        let at = |t: f64| m.locate(t);
        assert_eq!(at(0.0), Locate { index: 0, offset: 0.0 });
        assert_eq!(at(-5.0), Locate { index: 0, offset: 0.0 });
        assert_eq!(at(f64::NAN), Locate { index: 0, offset: 0.0 });
        let l = at(9.5); assert_eq!(l.index, 0); assert!((l.offset - 9.5).abs() < 1e-9);
        let l = at(10.0078); assert_eq!((l.index, l.offset), (1, 0.0));          // boundary belongs to the next segment
        let l = at(25.0); assert_eq!(l.index, 2); assert!((l.offset - 4.9844).abs() < 1e-3);
        let l = at(1000.0); assert_eq!(l.index, 3); assert!((l.offset - 3.474286).abs() < 1e-9);   // past the end: the last segment's end
    }
}

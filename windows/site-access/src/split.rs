//! The first message of a TLS connection (ClientHello) carries the site's name in the open; providers read it there. Here it is
//! cut so that no single packet and no single TLS record holds the name. The site puts it together as usual.
use std::io::{self, Write};
use std::net::TcpStream;
use std::time::Duration;

/// How the first message leaves the computer.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Way {
    /// as it is
    None,
    /// in several packets
    Packets,
    /// the name in two TLS records
    Records,
    /// two records in separate packets: the way that opened everything in the first report from a closed network
    Both,
    /// two records, and the first one arrives after the second
    Late,
}

impl Way {
    /// The order they are tried in.
    pub const TRIED: [Way; 4] = [Way::Both, Way::Late, Way::Packets, Way::Records];
    pub fn code(self) -> &'static str {
        match self { Way::None => "none", Way::Packets => "packets", Way::Records => "records", Way::Both => "both", Way::Late => "late" }
    }
    pub fn from_code(s: &str) -> Option<Way> {
        [Way::None, Way::Packets, Way::Records, Way::Both, Way::Late].into_iter().find(|w| w.code() == s)
    }
}

/// Sends the first message in the chosen way.
pub fn send(tcp: &mut TcpStream, hello: &[u8], way: Way) -> io::Result<()> {
    let parts = pieces(hello, way);
    // "Late": the first piece dies one hop away, the system repeats it by itself, so it arrives after the second one.
    let ttl = if way == Way::Late && parts.len() > 1 { let t = tcp.ttl()?; tcp.set_ttl(1)?; Some(t) } else { None };
    for (i, p) in parts.iter().enumerate() {
        if i > 0 {
            std::thread::sleep(Duration::from_millis(30));
            if let Some(t) = ttl { tcp.set_ttl(t)?; }
        }
        tcp.write_all(p)?;
    }
    Ok(())
}

/// Where the site's name lies in a ClientHello record.
pub fn name_at(hello: &[u8]) -> Option<(usize, usize)> {
    let u16at = |i: usize| Some(u16::from_be_bytes([*hello.get(i)?, *hello.get(i + 1)?]) as usize);
    if *hello.first()? != 22 || *hello.get(5)? != 1 { return None; }
    let mut i = 5 + 4 + 2 + 32;
    i += 1 + *hello.get(i)? as usize;                 // session id
    i += 2 + u16at(i)?;                               // ciphers
    i += 1 + *hello.get(i)? as usize;                 // compression
    let end = i + 2 + u16at(i)?;
    i += 2;
    while i + 4 <= end {
        let (kind, len) = (u16at(i)?, u16at(i + 2)?);
        if kind == 0 { let n = u16at(i + 7)?; return hello.get(i + 9..i + 9 + n).map(|_| (i + 9, n)); }
        i += 4 + len;
    }
    None
}

/// The place to cut: the middle of "soundcloud.com", whatever stands before it.
fn cut_at(hello: &[u8]) -> usize {
    let Some((at, len)) = name_at(hello) else { return hello.len() / 2 };
    let name = &hello[at..at + len];
    let dots: Vec<usize> = name.iter().enumerate().filter(|(_, c)| **c == b'.').map(|(i, _)| i).collect();
    let main = if dots.len() > 1 { dots[dots.len() - 2] + 1 } else { 0 };
    at + main + (len - main) / 2
}

/// The same handshake message in two TLS records cut at `at`; returns the bytes and where the second record starts.
fn two_records(hello: &[u8], at: usize) -> (Vec<u8>, usize) {
    let mut out = Vec::with_capacity(hello.len() + 5);
    for part in [&hello[5..at], &hello[at..]] {
        out.extend_from_slice(&hello[..3]);
        out.extend_from_slice(&(part.len() as u16).to_be_bytes());
        out.extend_from_slice(part);
    }
    (out, at)
}

/// What to send, piece by piece.
pub fn pieces(hello: &[u8], way: Way) -> Vec<Vec<u8>> {
    let one_record = hello.len() > 6 && hello[0] == 22 && 5 + u16::from_be_bytes([hello[3], hello[4]]) as usize == hello.len();
    if way == Way::None || !one_record { return vec![hello.to_vec()]; }
    let at = cut_at(hello);
    let cut = |b: &[u8], places: &[usize]| { let mut from = 0; let mut v = vec![]; for &p in places { v.push(b[from..p].to_vec()); from = p; } v.push(b[from..].to_vec()); v };
    match way {
        Way::None => unreachable!(),
        Way::Packets => cut(hello, &[1, at]),
        Way::Records => vec![two_records(hello, at).0],
        Way::Both => { let (b, second) = two_records(hello, at); cut(&b, &[1, second]) }
        Way::Late => { let (b, second) = two_records(hello, at); cut(&b, &[second]) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tls::hello;
    fn message(mut b: &[u8]) -> Vec<u8> { let mut m = vec![]; while !b.is_empty() { let n = u16::from_be_bytes([b[3], b[4]]) as usize; assert_eq!(&b[..2], &[22, 3]); m.extend(&b[5..5 + n]); b = &b[5 + n..]; } m }

    #[test]
    fn the_name_is_found_in_a_real_hello() {
        for h in ["soundcloud.com", "playback.media-streaming.soundcloud.cloud"] { let b = hello(h); let (at, n) = name_at(&b).unwrap(); assert_eq!(&b[at..at + n], h.as_bytes()); }
        assert_eq!(name_at(&hello("1.1.1.1")), None);
        let b = hello("soundcloud.com"); for i in 0..b.len() { let _ = name_at(&b[..i]); }
    }
    #[test]
    fn every_way_says_the_same_and_no_piece_has_the_whole_name() {
        for (host, main) in [("soundcloud.com", "soundcloud"), ("api-v2.soundcloud.com", "soundcloud"), ("playback.media-streaming.soundcloud.cloud", "soundcloud"), ("i1.sndcdn.com", "sndcdn")] {
            let b = hello(host); let has = |p: &[u8]| p.windows(main.len()).any(|w| w == main.as_bytes());
            assert!(has(&b));
            for s in [Way::Packets, Way::Records, Way::Both, Way::Late] {
                let p = pieces(&b, s);
                assert_eq!(message(&p.concat()), b[5..], "{host} {s:?}");
                assert_eq!(p.len(), match s { Way::Packets | Way::Both => 3, Way::Late => 2, _ => 1 });
                assert!(!p.iter().any(|x| has(x)), "{host} {s:?}");
            }
            assert_eq!(pieces(&b, Way::None), vec![b.clone()]);
        }
        assert_eq!(pieces(b"GET / HTTP/1.1", Way::Both).len(), 1);
    }
    #[test]
    fn a_way_is_remembered_by_its_code() {
        for w in Way::TRIED { assert_eq!(Way::from_code(w.code()), Some(w)); }
        assert_eq!(Way::from_code("both "), None);
    }
}

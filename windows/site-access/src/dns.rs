//! Names to addresses by a protected DNS (DNS over HTTPS, RFC 8484, with a hand-made message). Used only for SoundCloud's names.
use crate::race::{race, Job, NEXT_AFTER};
use crate::split::Way;
use crate::tls::{self, Fail};
use crate::Doors;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::sync::Arc;

pub struct Doh { pub name: &'static str, pub ip: Ipv4Addr, pub host: &'static str }
pub const DOH: [Doh; 3] = [
    Doh { name: "Cloudflare", ip: Ipv4Addr::new(1, 1, 1, 1), host: "1.1.1.1" },
    Doh { name: "Google", ip: Ipv4Addr::new(8, 8, 8, 8), host: "8.8.8.8" },
    Doh { name: "AdGuard", ip: Ipv4Addr::new(94, 140, 14, 14), host: "dns.adguard-dns.com" },
];

/// The three servers one after another, a quarter of a second apart; the first good answer wins.
pub fn ask_any(doors: &Arc<Doors>, host: &str) -> Vec<IpAddr> {
    let jobs = DOH.iter().map(|server| {
        let (doors, host) = (doors.clone(), host.to_string());
        Box::new(move || ask(&doors, server, &host).ok().map(|v| v.into_iter().map(IpAddr::V4).collect())) as Job<Vec<IpAddr>>
    });
    race(jobs.collect(), NEXT_AFTER).unwrap_or_default()
}

/// A question for the IPv4 addresses of `host`.
pub fn question(host: &str) -> Vec<u8> {
    let mut q = vec![0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for label in host.split('.') { q.push(label.len() as u8); q.extend_from_slice(label.as_bytes()); }
    q.extend_from_slice(&[0, 0, 1, 0, 1]);
    q
}

fn skip_name(m: &[u8], mut i: usize) -> Option<usize> {
    loop {
        let n = *m.get(i)? as usize;
        if n == 0 { return Some(i + 1); }
        if n & 0xC0 == 0xC0 { return Some(i + 2); }
        i += n + 1;
    }
}

/// The A records of an answer; None when the message is broken or says "error".
pub fn answers(m: &[u8]) -> Option<Vec<Ipv4Addr>> {
    let u16at = |i: usize| Some(u16::from_be_bytes([*m.get(i)?, *m.get(i + 1)?]) as usize);
    if m.get(3)? & 0x0F != 0 { return None; }
    let (questions, records) = (u16at(4)?, u16at(6)?);
    let mut i = 12;
    for _ in 0..questions { i = skip_name(m, i)? + 4; }
    let mut out = vec![];
    for _ in 0..records {
        i = skip_name(m, i)?;
        let (kind, len) = (u16at(i)?, u16at(i + 8)?);
        let data = m.get(i + 10..i + 10 + len)?;
        if kind == 1 && len == 4 { out.push(Ipv4Addr::new(data[0], data[1], data[2], data[3])); }
        i += 10 + len;
    }
    Some(out)
}

pub fn ask(doors: &Doors, server: &Doh, host: &str) -> Result<Vec<Ipv4Addr>, Fail> {
    let body = question(host);
    let head = format!("POST /dns-query HTTP/1.1\r\nHost: {}\r\nAccept: application/dns-message\r\nContent-Type: application/dns-message\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", server.host, body.len());
    let r = tls::exchange(doors, SocketAddr::from((server.ip, 443)), server.host, Way::Both, &[head.as_bytes(), &body].concat(), 65_536)?;
    if r.code != 200 { return Err(Fail::Http(r.code)); }
    let mut found = answers(&r.body).ok_or(Fail::NoAddress)?;
    found.retain(|a| !is_stub(&IpAddr::V4(*a)));
    if found.is_empty() { Err(Fail::NoAddress) } else { Ok(found) }
}

/// Addresses that no public site has: the provider's stub in place of a real answer.
pub fn is_stub(a: &IpAddr) -> bool {
    match a {
        IpAddr::V4(a) => a.is_loopback() || a.is_private() || a.is_unspecified() || a.is_link_local() || (a.octets()[0] == 100 && a.octets()[1] & 0xC0 == 64),
        IpAddr::V6(a) => a.is_loopback() || a.is_unspecified(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_question_is_laid_out_as_the_rfc_says() {
        assert_eq!(question("a.bc"), [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, b'a', 2, b'b', b'c', 0, 0, 1, 0, 1]);
    }
    #[test]
    fn addresses_are_found_behind_another_name() {
        let mut m = question("a.bc"); m[2] = 0x81; m[3] = 0x80; m[7] = 3;
        m.extend([0xC0, 12, 0, 5, 0, 1, 0, 0, 0, 9, 0, 4, 1, b'x', 0xC0, 14]);           // a.bc is another name for x.bc
        for last in [7, 8] { m.extend([1, b'x', 0xC0, 14, 0, 1, 0, 1, 0, 0, 0, 9, 0, 4, 10, 0, 0, last]); }
        assert_eq!(answers(&m), Some(vec![Ipv4Addr::new(10, 0, 0, 7), Ipv4Addr::new(10, 0, 0, 8)]));
        for cut in 0..m.len() { let _ = answers(&m[..cut]); }                            // a cut message never panics
        assert_eq!(answers(&m[..m.len() - 1]), None);
        m[3] = 0x83; assert_eq!(answers(&m), None);                                       // "no such name"
    }
    #[test]
    fn stubs_are_told_from_real_addresses() {
        for s in ["127.0.0.1", "0.0.0.0", "10.1.2.3", "192.168.1.1", "100.64.0.1"] { assert!(is_stub(&s.parse().unwrap()), "{s}"); }
        for s in ["18.238.158.118", "100.128.0.1", "198.18.0.5"] { assert!(!is_stub(&s.parse().unwrap()), "{s}"); }
    }
}

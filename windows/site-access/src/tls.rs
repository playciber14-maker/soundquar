//! One short HTTPS exchange of our own: a question to a protected DNS, or a look whether the site opens (probe.rs).
use crate::split::{self, Way};
use crate::{Doors, CONNECT, SILENCE};
use std::io::{self, ErrorKind, Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

const WHOLE: Duration = Duration::from_secs(20);
pub const AGENT: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36";

#[derive(Clone, PartialEq, Debug)]
pub enum Fail {
    NoAddress,          // the name has no address
    Stub,               // the DNS gave an address no public site has
    Connect(Why),       // the address does not answer
    Hello(Why),         // broke off when the site was named
    Certificate,        // somebody else answered
    Cut(usize, Why),    // broke off after this many bytes of the answer
    Country,            // the site itself refuses this country
    Http(u16),
    Odd(String),        // an answer that makes no sense
}
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Why { Silence, Reset, Closed, Refused, Other }

impl Why {
    fn of(e: &io::Error) -> Why {
        match e.kind() {
            ErrorKind::TimedOut | ErrorKind::WouldBlock => Why::Silence,
            ErrorKind::ConnectionReset | ErrorKind::ConnectionAborted | ErrorKind::BrokenPipe => Why::Reset,
            ErrorKind::UnexpectedEof => Why::Closed,
            ErrorKind::ConnectionRefused => Why::Refused,
            _ => Why::Other,
        }
    }
}

struct Wire { tcp: TcpStream, way: Way, first: bool, end: Instant, got: usize }
impl Read for Wire {
    fn read(&mut self, b: &mut [u8]) -> io::Result<usize> {
        if Instant::now() > self.end { return Err(ErrorKind::TimedOut.into()); }
        let n = self.tcp.read(b)?; self.got += n; Ok(n)
    }
}
impl Write for Wire {
    fn write(&mut self, b: &[u8]) -> io::Result<usize> {
        if !std::mem::take(&mut self.first) { return self.tcp.write(b); }
        split::send(&mut self.tcp, b, self.way)?;
        Ok(b.len())
    }
    fn flush(&mut self) -> io::Result<()> { self.tcp.flush() }
}

fn config() -> Arc<rustls::ClientConfig> {
    // ring, as in the application's own player; it is marked as old only for having no post-quantum keys
    #[allow(deprecated)]
    let ring = rustls::crypto::ring::default_provider;
    static C: OnceLock<Arc<rustls::ClientConfig>> = OnceLock::new();
    C.get_or_init(|| {
        let roots = rustls::RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
        let mut c = rustls::ClientConfig::builder_with_provider(Arc::new(ring()))
            .with_safe_default_protocol_versions().expect("ring has them").with_root_certificates(roots).with_no_client_auth();
        c.resumption = rustls::client::Resumption::disabled();       // every try starts from nothing
        c.alpn_protocols = vec![b"http/1.1".to_vec()];
        Arc::new(c)
    }).clone()
}

pub struct Reply { pub code: u16, pub head: String, pub body: Vec<u8> }
impl Reply {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.head.lines().skip(1).find_map(|l| { let (k, v) = l.split_once(':')?; k.trim().eq_ignore_ascii_case(name).then_some(v.trim()) })
    }
}

/// Connects, shakes hands, sends `request` and reads the whole answer (at most `max` bytes of it).
pub fn exchange(doors: &Doors, addr: SocketAddr, host: &str, way: Way, request: &[u8], max: usize) -> Result<Reply, Fail> {
    let tcp = (doors.dial)(addr, CONNECT).map_err(|e| Fail::Connect(Why::of(&e)))?;
    let ready = tcp.set_nodelay(true).and(tcp.set_read_timeout(Some(SILENCE))).and(tcp.set_write_timeout(Some(SILENCE)));
    ready.map_err(|e| Fail::Connect(Why::of(&e)))?;
    let name = rustls::pki_types::ServerName::try_from(host.to_string()).map_err(|_| Fail::NoAddress)?;
    let mut tls = rustls::ClientConnection::new(config(), name).map_err(|e| Fail::Odd(e.to_string()))?;
    let mut wire = Wire { tcp, way, first: true, end: Instant::now() + WHOLE, got: 0 };
    while tls.is_handshaking() {
        if let Err(e) = tls.complete_io(&mut wire) {
            return Err(match e.get_ref().and_then(|x| x.downcast_ref::<rustls::Error>()) {
                Some(rustls::Error::InvalidCertificate(_)) => Fail::Certificate,
                Some(x) => Fail::Odd(x.to_string()),
                None => Fail::Hello(Why::of(&e)),
            });
        }
    }
    let mut s = rustls::StreamOwned::new(tls, wire);
    s.write_all(request).and_then(|_| s.flush()).map_err(|e| Fail::Cut(0, Why::of(&e)))?;
    // what came over the wire, encrypted: a record cut in the middle gives nothing to read, but it did come
    read_reply(&mut s, max).map_err(|e| match e { Fail::Cut(_, why) => Fail::Cut(s.sock.got, why), e => e })
}

/// Head and body of an HTTP/1.1 answer: chunked, counted, or up to the end of the connection.
pub fn read_reply(s: &mut dyn Read, max: usize) -> Result<Reply, Fail> {
    let mut raw: Vec<u8> = vec![];
    let mut buf = [0u8; 16_384];
    let mut head_end = None;
    loop {
        if head_end.is_none() { head_end = raw.windows(4).position(|w| w == b"\r\n\r\n").map(|i| i + 4); }
        if let Some(h) = head_end {
            let head = String::from_utf8_lossy(&raw[..h]).to_string();
            let code: u16 = head.split(' ').nth(1).and_then(|c| c.parse().ok()).ok_or_else(|| Fail::Odd("не HTTP".into()))?;
            let mut r = Reply { code, head, body: vec![] };
            let rest = &raw[h..];
            if r.header("transfer-encoding").is_some_and(|v| v.to_ascii_lowercase().contains("chunked")) {
                let (body, done) = unchunk(rest);
                if done || body.len() >= max { r.body = body; return finish(r); }
            } else if let Some(len) = r.header("content-length").and_then(|v| v.parse::<usize>().ok()) {
                if rest.len() >= len.min(max) { r.body = rest[..len.min(rest.len())].to_vec(); return finish(r); }
            } else if rest.len() >= max || code == 204 || code == 304 { r.body = rest.to_vec(); return finish(r); }
        }
        match s.read(&mut buf) {
            Ok(0) => {
                let Some(h) = head_end else { return Err(Fail::Cut(raw.len(), Why::Closed)) };
                let head = String::from_utf8_lossy(&raw[..h]).to_string();
                let r = Reply { code: head.split(' ').nth(1).and_then(|c| c.parse().ok()).unwrap_or(0), head, body: raw[h..].to_vec() };
                let counted = r.header("content-length").is_some() || r.header("transfer-encoding").is_some();
                return if counted { Err(Fail::Cut(raw.len(), Why::Closed)) } else { finish(r) };
            }
            Ok(n) => raw.extend_from_slice(&buf[..n]),
            // servers that close without saying goodbye: fine when the length was not promised
            Err(e) if e.kind() == ErrorKind::UnexpectedEof && head_end.is_some() && !String::from_utf8_lossy(&raw[..head_end.unwrap()]).to_ascii_lowercase().contains("content-length") => {
                let h = head_end.unwrap(); let head = String::from_utf8_lossy(&raw[..h]).to_string();
                if head.to_ascii_lowercase().contains("chunked") { return Err(Fail::Cut(raw.len(), Why::Closed)); }
                return finish(Reply { code: head.split(' ').nth(1).and_then(|c| c.parse().ok()).unwrap_or(0), head, body: raw[h..].to_vec() });
            }
            Err(e) => return Err(Fail::Cut(raw.len(), Why::of(&e))),
        }
    }
}

fn finish(r: Reply) -> Result<Reply, Fail> {
    let refused = r.code == 451 || (r.code == 403 && String::from_utf8_lossy(&r.body).contains("block access from your country"));
    if refused { Err(Fail::Country) } else { Ok(r) }
}

fn unchunk(mut b: &[u8]) -> (Vec<u8>, bool) {
    let mut out = vec![];
    loop {
        let Some(eol) = b.windows(2).position(|w| w == b"\r\n") else { return (out, false) };
        let size = std::str::from_utf8(&b[..eol]).ok().and_then(|s| usize::from_str_radix(s.split(';').next().unwrap_or("").trim(), 16).ok());
        let Some(size) = size else { return (out, false) };
        b = &b[eol + 2..];
        if size == 0 { return (out, true); }
        out.extend_from_slice(&b[..size.min(b.len())]);
        if b.len() < size + 2 { return (out, false); }
        b = &b[size + 2..];
    }
}

pub fn get(host: &str, path: &str) -> Vec<u8> {
    format!("GET {path} HTTP/1.1\r\nHost: {host}\r\nUser-Agent: {AGENT}\r\nAccept: */*\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n").into_bytes()
}

/// A real first message for the tests of the cutting and of the go-between.
#[cfg(test)]
pub fn hello(host: &str) -> Vec<u8> {
    let mut c = rustls::ClientConnection::new(config(), host.to_string().try_into().unwrap()).unwrap();
    let mut b = vec![]; c.write_tls(&mut b).unwrap(); b
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn answers_are_read_whole_or_said_to_be_cut() {
        let ok = |t: &str| read_reply(&mut t.as_bytes(), 1000).map(|r| (r.code, String::from_utf8(r.body).unwrap()));
        assert_eq!(ok("HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nabc"), Ok((200, "abc".into())));
        assert_eq!(ok("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nab\r\n1;x\r\nc\r\n0\r\n\r\n"), Ok((200, "abc".into())));
        assert_eq!(ok("HTTP/1.1 404 No\r\n\r\nrest"), Ok((404, "rest".into())));
        assert!(matches!(ok("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nabc"), Err(Fail::Cut(_, Why::Closed))));
        assert!(matches!(ok("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nab"), Err(Fail::Cut(_, Why::Closed))));
        assert_eq!(ok("HTTP/1.1 403 F\r\nContent-Length: 45\r\n\r\nconfigured to block access from your country."), Err(Fail::Country));
        assert!(matches!(ok(""), Err(Fail::Cut(0, Why::Closed))));
    }
}

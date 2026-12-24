//! The go-between on this computer: the app's windows and its player ask it "CONNECT host:443", it opens the connection and
//! passes the bytes. It listens on 127.0.0.1 only and leads to port 443 only. It keeps no log: neither names nor contents.
use crate::dns::is_stub;
use crate::race::{race, Job, NEXT_AFTER};
use crate::split::{self, Way};
use crate::{is_ours, Doors, CONNECT, SILENCE};
use std::collections::HashMap;
use std::io::{self, Read, Write};
use std::net::{IpAddr, Ipv4Addr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// How many times the first message is sent anew, to another address, before the window is left to wait by itself.
const TRIES: usize = 3;
/// An address is asked for again after this time.
const FRESH: Duration = Duration::from_secs(600);
/// An answer of the system's DNS may be the provider's lie, so it is believed only until the protected one is tried again.
const DOUBTFUL: Duration = Duration::from_secs(5);
const MAX_OPEN: usize = 512;
const MAX_HEAD: usize = 8192;

pub struct Relay {
    port: u16,
    inner: Arc<Inner>,
}
struct Inner {
    doors: Arc<Doors>,
    way: Mutex<Way>,
    names: Names,
    open: AtomicUsize,
    silence: Duration,
}

impl Relay {
    /// Starts listening: on `port` if it is free (the windows' flags then stay the same as last time), else on any.
    pub fn start(doors: Arc<Doors>, way: Way, port: u16) -> io::Result<Relay> {
        Relay::with(doors, way, port, SILENCE)
    }
    fn with(doors: Arc<Doors>, way: Way, port: u16, silence: Duration) -> io::Result<Relay> {
        let home = |p| TcpListener::bind((Ipv4Addr::LOCALHOST, p));
        let door = home(port).or_else(|_| home(0))?;
        let inner = Arc::new(Inner { doors, way: Mutex::new(way), names: Names::default(), open: AtomicUsize::new(0), silence });
        let relay = Relay { port: door.local_addr()?.port(), inner: inner.clone() };
        std::thread::Builder::new().name("site-access".into()).spawn(move || loop {
            let Ok((near, _)) = door.accept() else {
                std::thread::sleep(Duration::from_millis(50)); // out of sockets for a moment
                continue;
            };
            if inner.open.fetch_add(1, Ordering::SeqCst) >= MAX_OPEN {
                inner.open.fetch_sub(1, Ordering::SeqCst);
                continue;
            }
            let one = inner.clone();
            let started = std::thread::Builder::new().stack_size(256 * 1024).spawn(move || {
                let _ = serve(near, &one);
                one.open.fetch_sub(1, Ordering::SeqCst);
            });
            if started.is_err() {
                inner.open.fetch_sub(1, Ordering::SeqCst);
            }
        })?;
        Ok(relay)
    }
    pub fn port(&self) -> u16 {
        self.port
    }
    pub fn way(&self) -> Way {
        *self.inner.way.lock().unwrap_or_else(|e| e.into_inner())
    }
    /// Works at once, for every connection opened from now on.
    pub fn set_way(&self, way: Way) {
        *self.inner.way.lock().unwrap_or_else(|e| e.into_inner()) = way;
    }
    /// Asks for the addresses the app needs first, so the first page does not wait for them.
    pub fn warm_up(&self) {
        for host in ["soundcloud.com", "api-v2.soundcloud.com", "a-v2.sndcdn.com", "i1.sndcdn.com", "wave.sndcdn.com", "playback.media-streaming.soundcloud.cloud"] {
            let inner = self.inner.clone();
            std::thread::spawn(move || inner.names.get(&inner.doors, host));
        }
    }
}

/// The addresses of one name and until when they are good.
type Slot = Arc<Mutex<Option<(Vec<IpAddr>, Instant)>>>;
/// SoundCloud's addresses, each name asked for by one connection while the others wait for its answer.
#[derive(Default)]
struct Names(Mutex<HashMap<String, Slot>>);
impl Names {
    fn slot(&self, host: &str) -> Slot {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).entry(host.to_ascii_lowercase()).or_default().clone()
    }
    fn get(&self, doors: &Arc<Doors>, host: &str) -> Vec<IpAddr> {
        let slot = self.slot(host);
        let mut known = slot.lock().unwrap_or_else(|e| e.into_inner());
        if let Some((a, until)) = known.as_ref() {
            if Instant::now() < *until { return a.clone(); }
        }
        let mut good_for = FRESH;
        let mut found = (doors.secure)(doors, host);
        if found.is_empty() {
            // the protected servers are shut: the last known answer, else whatever the system says, unless it is a stub
            if let Some((a, _)) = known.as_ref() { return a.clone(); }
            found = (doors.lookup)(host).unwrap_or_default();
            found.retain(|a| !is_stub(a));
            good_for = DOUBTFUL;
        }
        if !found.is_empty() { *known = Some((found.clone(), Instant::now() + good_for)); }
        found
    }
    /// This address did not answer: the next connection starts with another one.
    fn demote(&self, host: &str, bad: IpAddr) {
        if let Some((a, _)) = self.slot(host).lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
            if let Some(i) = a.iter().position(|x| *x == bad) { let x = a.remove(i); a.push(x); }
        }
    }
    fn forget(&self, host: &str) {
        *self.slot(host).lock().unwrap_or_else(|e| e.into_inner()) = None;
    }
}

/// "CONNECT host:443 HTTP/1.1": the host, or the status to refuse with.
fn target(head: &str) -> Result<String, &'static str> {
    let mut words = head.lines().next().unwrap_or("").split(' ');
    if words.next() != Some("CONNECT") { return Err("405 Method Not Allowed"); }
    let (host, port) = words.next().and_then(|t| t.rsplit_once(':')).ok_or("400 Bad Request")?;
    let host = host.trim_start_matches('[').trim_end_matches(']');
    let plain = !host.is_empty() && host.len() < 254 && host.bytes().all(|b| b.is_ascii_alphanumeric() || b".-_:".contains(&b));
    if !plain { return Err("400 Bad Request"); }
    if port != "443" { return Err("403 Forbidden"); }
    Ok(host.to_string())
}

fn read_head(near: &mut TcpStream) -> Option<String> {
    let (mut head, mut b) = (vec![], [0u8; 1]);
    while !head.ends_with(b"\r\n\r\n") {
        if near.read(&mut b).ok()? == 0 || head.len() >= MAX_HEAD { return None; }
        head.push(b[0]);
    }
    Some(String::from_utf8_lossy(&head).into_owned())
}

/// The first TLS record, whole. Not TLS: whatever has come, to be passed as it is.
fn read_hello(near: &mut TcpStream) -> Option<Vec<u8>> {
    let mut b = vec![0u8; 5];
    let n = near.read(&mut b).ok()?;
    if n == 0 { return None; }
    if b[0] != 22 { b.truncate(n); return Some(b); }
    near.read_exact(&mut b[n..]).ok()?;
    let len = u16::from_be_bytes([b[3], b[4]]) as usize;
    b.resize(5 + len, 0);
    near.read_exact(&mut b[5..]).ok()?;
    Some(b)
}

fn connect(doors: &Arc<Doors>, addrs: &[IpAddr]) -> Option<(TcpStream, IpAddr)> {
    let jobs = addrs.iter().take(4).map(|&ip| {
        let doors = doors.clone();
        Box::new(move || (doors.dial)(SocketAddr::new(ip, 443), CONNECT).ok().map(|s| (s, ip))) as Job<(TcpStream, IpAddr)>
    });
    race(jobs.collect(), NEXT_AFTER)
}

fn serve(mut near: TcpStream, i: &Inner) -> Option<()> {
    near.set_nodelay(true).ok()?;
    near.set_read_timeout(Some(Duration::from_secs(15))).ok()?;
    let head = read_head(&mut near)?;
    let refuse = |near: &mut TcpStream, status: &str| { let _ = near.write_all(format!("HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").as_bytes()); };
    let host = match target(&head) { Ok(h) => h, Err(status) => { refuse(&mut near, status); return None; } };
    let ours = is_ours(&host);
    let mut addrs = addresses(i, &host, ours);
    let mut far = connect(&i.doors, &addrs);
    if far.is_none() && ours && !addrs.is_empty() {
        i.names.forget(&host); // all of them silent: perhaps the site has moved
        addrs = addresses(i, &host, ours);
        far = connect(&i.doors, &addrs);
    }
    let Some((mut far, mut ip)) = far else { refuse(&mut near, "502 Bad Gateway"); return None };
    near.write_all(b"HTTP/1.1 200 Connection established\r\n\r\n").ok()?;
    if ours {
        let hello = read_hello(&mut near)?;
        let way = *i.way.lock().unwrap_or_else(|e| e.into_inner());
        // Nothing has come back to the window yet, so a silent or broken connection can be replaced without it noticing.
        let tls = hello[0] == 22;
        for _ in 1..if tls { TRIES } else { 1 } {
            if let Some(answer) = first_answer(&mut far, &hello, way, i.silence) {
                near.write_all(&answer).ok()?;
                return pass(near, far);
            }
            i.names.demote(&host, ip);
            if let Some(at) = addrs.iter().position(|a| *a == ip) { let x = addrs.remove(at); addrs.push(x); }
            (far, ip) = connect(&i.doors, &addrs)?;
        }
        // the last one is passed as it is: the window itself decides how long to wait, and its leaving ends the connection
        far.set_nodelay(true).ok()?;
        split::send(&mut far, &hello, way).ok()?;
    }
    pass(near, far)
}

fn addresses(i: &Inner, host: &str, ours: bool) -> Vec<IpAddr> {
    if ours { return i.names.get(&i.doors, host); }
    let mut a = match host.parse::<IpAddr>() { Ok(ip) => vec![ip], Err(_) => (i.doors.lookup)(host).unwrap_or_default() };
    a.retain(|a| !a.is_loopback() && !a.is_unspecified()); // never a way back into this computer
    a
}

/// Sends the first message and waits for the first bytes of the answer; None: silence, or the connection broke.
fn first_answer(far: &mut TcpStream, hello: &[u8], way: Way, wait: Duration) -> Option<Vec<u8>> {
    far.set_nodelay(true).ok()?;
    split::send(far, hello, way).ok()?;
    far.set_read_timeout(Some(wait)).ok()?;
    let mut b = vec![0u8; 16 * 1024];
    let n = far.read(&mut b).ok()?;
    far.set_read_timeout(None).ok()?;
    b.truncate(n);
    (n > 0).then_some(b)
}

fn pass(near: TcpStream, far: TcpStream) -> Option<()> {
    near.set_read_timeout(None).ok()?;
    let (near2, far2) = (near.try_clone().ok()?, far.try_clone().ok()?);
    // the site has said everything: the window reads the rest and closes its side by itself
    let back = std::thread::Builder::new().stack_size(256 * 1024).spawn(move || { copy(&far2, &near2); let _ = near2.shutdown(Shutdown::Write); }).ok()?;
    copy(&near, &far);
    let _ = far.shutdown(Shutdown::Both); // the window has gone: nobody is left to read for
    let _ = back.join();
    Some(())
}

fn copy(mut from: &TcpStream, mut to: &TcpStream) {
    let mut b = vec![0u8; 32 * 1024];
    while let Ok(n) = from.read(&mut b) {
        if n == 0 || to.write_all(&b[..n]).is_err() { break; }
    }
}

#[cfg(test)]
mod tests;

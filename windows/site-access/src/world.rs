//! For the tests: a pretend internet on this computer and a pretend provider that looks at the first message.
use crate::split::name_at;
use crate::Doors;
use std::io::{self, ErrorKind, Read, Write};
use std::net::{IpAddr, Ipv4Addr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// How the provider reads the name of the site.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Reads {
    Nothing,
    /// looks for the name inside each packet
    Packet,
    /// joins the packets, but reads only the first record
    FirstRecord,
    /// joins packets into one record, or records inside one packet, but not both: the provider of the first report
    Either,
    /// puts everything together
    All,
}

fn records(mut b: &[u8]) -> Vec<u8> {
    let mut m = vec![];
    while b.len() >= 5 {
        let n = (u16::from_be_bytes([b[3], b[4]]) as usize).min(b.len() - 5);
        m.extend_from_slice(&b[5..5 + n]);
        b = &b[5 + n..];
    }
    m
}
fn as_one(m: &[u8]) -> Vec<u8> { let mut r = vec![22, 3, 1, (m.len() >> 8) as u8, m.len() as u8]; r.extend(m); r }
fn name(rec: &[u8]) -> Option<String> { name_at(rec).map(|(a, n)| String::from_utf8_lossy(&rec[a..a + n]).into_owned()) }

/// The names this provider has read in the packets that have come so far.
fn read_names(packets: &[Vec<u8>], how: Reads) -> Vec<String> {
    let all = packets.concat();
    if all.len() < 5 { return vec![]; }
    let first = 5 + u16::from_be_bytes([all[3], all[4]]) as usize;
    let first_record = || all[..first.min(all.len())].to_vec();
    let inside_packets = || packets.iter().filter(|p| p.len() > 5 && p[0] == 22).map(|p| as_one(&records(p)));
    let views: Vec<Vec<u8>> = match how {
        Reads::Nothing => vec![],
        Reads::Packet => packets.to_vec(),
        Reads::FirstRecord => vec![first_record()],
        Reads::Either => std::iter::once(first_record()).chain(inside_packets()).collect(),
        Reads::All => vec![as_one(&records(&all))],
    };
    views.iter().filter_map(|v| name(v)).collect()
}

/// Puts the provider between two ends. When it reads a blocked name, everything goes silent, as in the report.
pub fn closed_net(near: TcpStream, far: TcpStream, how: Reads, blocked: &'static [&'static str]) {
    let (mut n2, mut f2) = (near.try_clone().unwrap(), far.try_clone().unwrap());
    let shut = Arc::new(Mutex::new(false));
    let shut2 = shut.clone();
    std::thread::spawn(move || { let mut b = vec![0u8; 65_536]; while let Ok(n) = f2.read(&mut b) { if n == 0 || *shut2.lock().unwrap() || n2.write_all(&b[..n]).is_err() { break; } } if !*shut2.lock().unwrap() { let _ = n2.shutdown(Shutdown::Write); } });
    std::thread::spawn(move || {
        let (mut near, mut far, mut seen, mut b) = (near, far, vec![], vec![0u8; 65_536]);
        while let Ok(n) = near.read(&mut b) {
            if n == 0 { break; }
            if seen.len() < 6 {
                seen.push(b[..n].to_vec());
                if read_names(&seen, how).iter().any(|x| blocked.contains(&x.as_str())) {
                    *shut.lock().unwrap() = true;
                    while matches!(near.read(&mut b), Ok(n) if n > 0) {} // silence until the other end gives up
                    break;
                }
            }
            if far.write_all(&b[..n]).is_err() { break; }
        }
        let _ = far.shutdown(Shutdown::Both);
    });
}
/// A socket whose other end is behind the provider.
pub fn behind(far: TcpStream, how: Reads, blocked: &'static [&'static str]) -> io::Result<TcpStream> {
    let door = TcpListener::bind("127.0.0.1:0")?;
    let s = TcpStream::connect(door.local_addr()?)?;
    s.set_nodelay(true)?;
    let (near, _) = door.accept()?;
    far.set_nodelay(true)?;
    closed_net(near, far, how, blocked);
    Ok(s)
}

/// A pretend site: puts the first message together, says "hi <name>;" and repeats everything that comes after.
pub fn site() -> TcpStream {
    let door = TcpListener::bind("127.0.0.1:0").unwrap();
    let s = TcpStream::connect(door.local_addr().unwrap()).unwrap();
    let (mut c, _) = door.accept().unwrap();
    std::thread::spawn(move || {
        let (mut all, mut b) = (vec![], vec![0u8; 65_536]);
        loop {
            let Ok(n) = c.read(&mut b) else { return };
            if n == 0 { return; }
            all.extend_from_slice(&b[..n]);
            let m = records(&all);
            if m.len() >= 4 && m.len() >= 4 + u32::from_be_bytes([0, m[1], m[2], m[3]]) as usize { break; }
        }
        let hi = format!("hi {};", name(&as_one(&records(&all))).unwrap_or("nobody".into()));
        if c.write_all(hi.as_bytes()).is_err() { return; }
        while let Ok(n) = c.read(&mut b) { if n == 0 || c.write_all(&b[..n]).is_err() { break; } }
        let _ = c.shutdown(Shutdown::Write);
    });
    s
}

pub const GOOD: IpAddr = IpAddr::V4(Ipv4Addr::new(203, 0, 113, 1));
pub const GOOD2: IpAddr = IpAddr::V4(Ipv4Addr::new(203, 0, 113, 2));
/// accepts and never says a word
pub const MUTE: IpAddr = IpAddr::V4(Ipv4Addr::new(203, 0, 113, 3));
/// breaks off when the first message comes
pub const RUDE: IpAddr = IpAddr::V4(Ipv4Addr::new(203, 0, 113, 4));
/// does not even accept
pub const DEAD: IpAddr = IpAddr::V4(Ipv4Addr::new(203, 0, 113, 5));

/// The pretend internet; `asked` collects "dial <address>", "dns <name>" and "secure <name>".
pub fn world(how: Reads, blocked: &'static [&'static str], dns: fn(&str) -> Vec<IpAddr>, secure: fn(&str) -> Vec<IpAddr>) -> (Arc<Doors>, Arc<Mutex<Vec<String>>>) {
    let asked = Arc::new(Mutex::new(vec![]));
    let (a1, a2, a3) = (asked.clone(), asked.clone(), asked.clone());
    let doors = Doors {
        dial: Box::new(move |a, _| {
            a1.lock().unwrap().push(format!("dial {a}"));
            match a.ip() {
                GOOD | GOOD2 => behind(site(), how, blocked),
                MUTE => { let d = TcpListener::bind("127.0.0.1:0")?; let s = TcpStream::connect(d.local_addr()?)?; let (mut c, _) = d.accept()?; std::thread::spawn(move || { let mut b = [0u8; 4096]; while matches!(c.read(&mut b), Ok(n) if n > 0) {} }); Ok(s) }
                RUDE => { let d = TcpListener::bind("127.0.0.1:0")?; let s = TcpStream::connect(d.local_addr()?)?; let (mut c, _) = d.accept()?; std::thread::spawn(move || { let _ = c.read(&mut [0u8; 1]); }); Ok(s) }
                _ => { std::thread::sleep(Duration::from_millis(50)); Err(ErrorKind::TimedOut.into()) }
            }
        }),
        lookup: Box::new(move |h| { a2.lock().unwrap().push(format!("dns {h}")); Ok(dns(h)) }),
        secure: Box::new(move |_, h| { a3.lock().unwrap().push(format!("secure {h}")); secure(h) }),
    };
    (Arc::new(doors), asked)
}

/// The real internet behind the pretend provider (for the tests that need it): its DNS lies about the blocked names.
pub fn real(how: Reads, blocked: &'static [&'static str], shut: fn(SocketAddr) -> bool) -> Arc<Doors> {
    let d = Doors::real();
    Arc::new(Doors {
        dial: Box::new(move |a, t| { if shut(a) { std::thread::sleep(Duration::from_millis(100)); return Err(ErrorKind::TimedOut.into()); } behind(TcpStream::connect_timeout(&a, t)?, how, blocked) }),
        lookup: Box::new(move |h| if blocked.contains(&h) { Ok(vec![IpAddr::V4(Ipv4Addr::LOCALHOST)]) } else { (d.lookup)(h) }),
        secure: d.secure,
    })
}

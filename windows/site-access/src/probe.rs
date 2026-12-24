//! Looks whether SoundCloud opens from this network, and if not, which way of cutting opens it.
use crate::dns::is_stub;
use crate::race::{race, Job, NEXT_AFTER};
use crate::split::Way;
use crate::tls::{self, Fail};
use crate::Doors;
use std::net::{IpAddr, SocketAddr};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// The page with signing in, and the covers: the two that were closed in the first report from a closed network.
pub const SITE: &str = "soundcloud.com";
pub const COVERS: &str = "i1.sndcdn.com";
/// Enough to notice the providers that let the first 16 KB through and then go silent.
const ENOUGH: usize = 48 * 1024;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Found {
    /// opens without help
    Open,
    /// closed; the way that opens it (None: nothing helped) and whether it opens the covers too
    Closed { way: Option<Way>, covers: bool },
    /// no internet at all: says nothing about the provider
    Offline,
}

/// What was tried, one line each, for the log the person can send: host names of SoundCloud and results, no addresses.
#[derive(Default)]
pub struct Notes(Mutex<Vec<String>>);
impl Notes {
    fn add(&self, host: &str, how: &str, since: Instant, r: &Result<(), Fail>) {
        let said = match r { Ok(()) => "ok".to_string(), Err(f) => format!("{f:?}") };
        if let Ok(mut n) = self.0.lock() { n.push(format!("{host} {how}: {said}, {} ms", since.elapsed().as_millis())); }
    }
    pub fn lines(&self) -> Vec<String> { self.0.lock().map(|n| n.clone()).unwrap_or_default() }
}

fn reach(doors: &Arc<Doors>, host: &'static str, addrs: &[IpAddr], way: Way) -> Result<(), Fail> {
    let why = Arc::new(Mutex::new(Fail::NoAddress));
    let jobs = addrs.iter().take(3).map(|&ip| {
        let (doors, why) = (doors.clone(), why.clone());
        Box::new(move || match tls::exchange(&doors, SocketAddr::new(ip, 443), host, way, &tls::get(host, "/"), ENOUGH) {
            Ok(_) => Some(()), // any answer with a good certificate: the site itself was reached
            Err(e) => { if let Ok(mut w) = why.lock() { *w = e; } None }
        }) as Job<()>
    });
    race(jobs.collect(), NEXT_AFTER).ok_or_else(|| why.lock().map(|w| w.clone()).unwrap_or(Fail::NoAddress))
}

/// As any program would: the system's DNS, nothing cut.
fn plain(doors: &Arc<Doors>, host: &'static str) -> Result<(), Fail> {
    let addrs = (doors.lookup)(host).unwrap_or_default();
    if !addrs.is_empty() && addrs.iter().all(is_stub) { return Err(Fail::Stub); }
    reach(doors, host, &addrs, Way::None)
}

fn both<T: Send>(f: impl Fn(&'static str) -> T + Sync) -> (T, T) {
    std::thread::scope(|s| { let covers = s.spawn(|| f(COVERS)); (f(SITE), covers.join().expect("a look does not panic")) })
}

/// The first way that opens the site and the covers; else the first that opens at least the site.
pub fn ways(doors: &Arc<Doors>, notes: &Notes) -> (Option<Way>, bool) {
    let (site, covers) = both(|h| {
        let a = (doors.secure)(doors, h);
        if !a.is_empty() { return a; }
        (doors.lookup)(h).unwrap_or_default().into_iter().filter(|a| !is_stub(a)).collect()
    });
    let mut half = None;
    for way in Way::TRIED {
        let (s, c) = both(|h| {
            let addrs = if h == SITE { &site } else { &covers };
            let t = Instant::now();
            let mut r = reach(doors, h, addrs, way);
            if r.is_err() && way == Way::Both && !addrs.is_empty() { r = reach(doors, h, addrs, way); }
            notes.add(h, way.code(), t, &r);
            r.is_ok()
        });
        if s && c { return (Some(way), true); }
        if s && half.is_none() { half = Some(way); }
    }
    (half, false)
}

/// The whole look. On an open network: one page and one answer of the picture server, and nothing more.
pub fn look(doors: &Arc<Doors>, notes: &Notes) -> Found {
    let once = |h| { let t = Instant::now(); let r = plain(doors, h); notes.add(h, "plain", t, &r); r.is_ok() };
    let (site, covers) = both(once);
    if site && covers { return Found::Open; }
    // One failure may be an accident: the closed ones are asked again, and the ways are tried meanwhile.
    let (again, (way, whole)) = std::thread::scope(|s| {
        let again = s.spawn(|| { std::thread::sleep(Duration::from_millis(700)); let (a, b) = both(|h| if h == SITE { site || once(h) } else { covers || once(h) }); a && b });
        let help = ways(doors, notes);
        (again.join().expect("a look does not panic"), help)
    });
    if again { return Found::Open; }
    if way.is_none() && !online(doors) { return Found::Offline; }
    Found::Closed { way, covers: whole }
}

/// Is there internet at all? The update server's address is the only other one the app uses anyway.
fn online(doors: &Arc<Doors>) -> bool {
    !(doors.secure)(doors, SITE).is_empty() || plain(doors, "github.com").is_ok()
}

#[cfg(test)]
mod tests;

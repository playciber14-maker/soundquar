use super::*;
use crate::tls::hello;
use crate::world::*;

const CLOSED: &[&str] = &["soundcloud.com", "i1.sndcdn.com"];
fn good(_: &str) -> Vec<IpAddr> { vec![GOOD] }
fn none(_: &str) -> Vec<IpAddr> { vec![] }

fn say(r: &Relay, line: &str) -> (TcpStream, String) {
    let mut s = TcpStream::connect(("127.0.0.1", r.port())).unwrap();
    s.set_read_timeout(Some(Duration::from_millis(2500))).unwrap();
    s.write_all(format!("{line}\r\nHost: x\r\n\r\n").as_bytes()).unwrap();
    let head = read_head(&mut s).unwrap_or_default();
    (s, head.lines().next().unwrap_or("").to_string())
}
/// Goes to the site as a window does; what the site answered, or why not.
fn visit(r: &Relay, host: &str) -> Result<(TcpStream, String), String> {
    let (mut s, status) = say(r, &format!("CONNECT {host}:443 HTTP/1.1"));
    if !status.contains(" 200 ") { return Err(status); }
    s.write_all(&hello(host)).unwrap();
    let (mut said, mut b) = (vec![], [0u8; 1]);
    while !said.ends_with(b";") { if s.read(&mut b).map_err(|_| "silence")? == 0 { return Err("closed".into()); } said.push(b[0]); }
    Ok((s, String::from_utf8(said).unwrap()))
}
fn start(d: Arc<Doors>, way: Way) -> Relay { Relay::with(d, way, 0, Duration::from_millis(400)).unwrap() }
fn count(asked: &Mutex<Vec<String>>, what: &str) -> usize { asked.lock().unwrap().iter().filter(|a| a.starts_with(what)).count() }

#[test]
fn the_site_gets_the_whole_message_and_five_megabytes_pass_both_ways() {
    for way in [Way::None, Way::Packets, Way::Records, Way::Both, Way::Late] {
        let r = start(world(Reads::Nothing, CLOSED, none, good).0, way);
        let (mut s, hi) = visit(&r, "soundcloud.com").unwrap();
        assert_eq!(hi, "hi soundcloud.com;", "{way:?}");
        if way != Way::Both { continue; }
        let sent: Vec<u8> = (0..5_000_000u32).map(|i| (i * 7 + i / 251) as u8).collect();
        let (mut w, copy) = (s.try_clone().unwrap(), sent.clone());
        let t = std::thread::spawn(move || w.write_all(&copy).unwrap());
        let mut got = vec![0u8; sent.len()];
        s.read_exact(&mut got).unwrap();
        t.join().unwrap();
        assert!(got == sent, "the bytes changed on the way");
    }
}

#[test]
fn which_way_gets_past_which_provider() {
    // rows: how the provider reads; columns: as it is, packets, records, both
    let table = [
        (Reads::Nothing, [true, true, true, true]),
        (Reads::Packet, [false, true, true, true]),
        (Reads::FirstRecord, [false, false, true, true]),
        (Reads::Either, [false, false, false, true]),
        (Reads::All, [false, false, false, false]),
    ];
    std::thread::scope(|s| for (reads, row) in table {
        s.spawn(move || for (way, passes) in [Way::None, Way::Packets, Way::Records, Way::Both].into_iter().zip(row) {
            let r = start(world(reads, CLOSED, none, good).0, way);
            assert_eq!(visit(&r, "soundcloud.com").is_ok(), passes, "{reads:?} {way:?}");
            assert!(visit(&r, "api-v2.soundcloud.com").is_ok(), "an open address stays open: {reads:?} {way:?}");
        });
    });
}

#[test]
fn a_changed_way_works_at_once() {
    let r = start(world(Reads::Either, CLOSED, none, good).0, Way::Packets);
    assert!(visit(&r, "soundcloud.com").is_err());
    r.set_way(Way::Both);
    assert_eq!(r.way(), Way::Both);
    assert!(visit(&r, "soundcloud.com").is_ok());
}

#[test]
fn a_silent_or_broken_server_is_replaced_without_the_window_noticing() {
    fn mute_first(_: &str) -> Vec<IpAddr> { vec![MUTE, GOOD] }
    fn rude_first(_: &str) -> Vec<IpAddr> { vec![RUDE, GOOD] }
    fn dead_first(_: &str) -> Vec<IpAddr> { vec![DEAD, DEAD, GOOD] }
    for (secure, limit) in [(mute_first as fn(&str) -> Vec<IpAddr>, 1500), (rude_first, 1000), (dead_first, 1000)] {
        let (d, asked) = world(Reads::Nothing, CLOSED, none, secure);
        let r = start(d, Way::Both);
        let t = Instant::now();
        assert_eq!(visit(&r, "soundcloud.com").unwrap().1, "hi soundcloud.com;");
        assert!(t.elapsed() < Duration::from_millis(limit), "{:?}", t.elapsed());
        // the next connection already knows which server is alive
        asked.lock().unwrap().clear();
        if limit == 1500 { visit(&r, "soundcloud.com").unwrap(); assert_eq!(asked.lock().unwrap()[0], format!("dial {GOOD}:443")); }
    }
}

#[test]
fn when_every_server_is_silent_the_window_is_not_cut_off_and_nothing_is_left_behind() {
    fn mute(_: &str) -> Vec<IpAddr> { vec![MUTE] }
    let (d, asked) = world(Reads::Nothing, CLOSED, none, mute);
    let r = start(d, Way::Both);
    let (mut s, status) = say(&r, "CONNECT soundcloud.com:443 HTTP/1.1");
    assert!(status.contains(" 200 "));
    s.write_all(&hello("soundcloud.com")).unwrap();
    s.set_read_timeout(Some(Duration::from_millis(1800))).unwrap();
    assert!(matches!(s.read(&mut [0u8; 1]), Err(e) if e.kind() == io::ErrorKind::WouldBlock || e.kind() == io::ErrorKind::TimedOut));
    assert_eq!(count(&asked, "dial"), TRIES);
    let gone = |r: &Relay| { let t = Instant::now(); while r.inner.open.load(Ordering::SeqCst) > 0 { assert!(t.elapsed() < Duration::from_secs(3), "a closed window leaves its connection"); std::thread::sleep(Duration::from_millis(10)); } };
    drop(s);
    gone(&r);
    let r = start(world(Reads::Nothing, CLOSED, none, good).0, Way::Both);
    drop(visit(&r, "soundcloud.com").unwrap());
    gone(&r);
}

#[test]
fn an_answer_of_the_ordinary_dns_is_not_kept() {
    use std::sync::atomic::AtomicBool;
    static SHUT: AtomicBool = AtomicBool::new(true);
    fn late(_: &str) -> Vec<IpAddr> { if SHUT.load(Ordering::SeqCst) { vec![] } else { vec![GOOD2] } }
    let (d, _) = world(Reads::Nothing, CLOSED, good, late);
    let names = Names::default();
    assert_eq!(names.get(&d, "soundcloud.com"), [GOOD], "the protected servers are shut");
    SHUT.store(false, Ordering::SeqCst);
    let kept = names.slot("soundcloud.com").lock().unwrap().as_ref().unwrap().1.saturating_duration_since(Instant::now());
    assert!(kept <= DOUBTFUL, "{kept:?}");
    names.forget("soundcloud.com");
    assert_eq!(names.get(&d, "soundcloud.com"), [GOOD2]);
    let kept = names.slot("soundcloud.com").lock().unwrap().as_ref().unwrap().1.saturating_duration_since(Instant::now());
    assert!(kept > DOUBTFUL * 10, "{kept:?}");
}

#[test]
fn the_providers_dns_is_not_believed() {
    fn lie(_: &str) -> Vec<IpAddr> { vec!["127.0.0.1".parse().unwrap(), "10.0.0.7".parse().unwrap()] }
    let (d, asked) = world(Reads::Nothing, CLOSED, lie, good);
    assert!(visit(&start(d, Way::Both), "soundcloud.com").is_ok());
    assert_eq!(count(&asked, "dns"), 0);
    // the protected servers are shut: a stub from the system is refused, a real address is used
    let (d, asked) = world(Reads::Nothing, CLOSED, lie, none);
    assert_eq!(visit(&start(d, Way::Both), "soundcloud.com").unwrap_err(), "HTTP/1.1 502 Bad Gateway");
    assert_eq!(count(&asked, "dial"), 0);
    assert!(visit(&start(world(Reads::Nothing, CLOSED, good, none).0, Way::Both), "soundcloud.com").is_ok());
}

#[test]
fn other_sites_pass_as_they_are() {
    // this provider would let a cut message through, so a refusal shows that the message was not cut
    let (d, asked) = world(Reads::Packet, &["accounts.google.com"], good, none);
    let r = start(d, Way::Both);
    assert!(visit(&r, "accounts.google.com").is_err());
    assert_eq!(visit(&r, "www.google.com").unwrap().1, "hi www.google.com;");
    assert_eq!(count(&asked, "secure"), 0);
}

#[test]
fn only_https_and_never_back_into_this_computer() {
    fn home(_: &str) -> Vec<IpAddr> { vec!["127.0.0.1".parse().unwrap(), "::1".parse().unwrap()] }
    let (d, asked) = world(Reads::Nothing, CLOSED, home, good);
    let r = start(d, Way::Both);
    for (line, status) in [
        ("CONNECT soundcloud.com:80 HTTP/1.1", "403"), ("CONNECT 192.168.1.1:22 HTTP/1.1", "403"), ("GET http://soundcloud.com/ HTTP/1.1", "405"),
        ("CONNECT soundcloud.com HTTP/1.1", "400"), ("CONNECT :443 HTTP/1.1", "400"), ("CONNECT a/b?c:443 HTTP/1.1", "400"), ("hello", "405"),
        ("CONNECT localhost:443 HTTP/1.1", "502"), ("CONNECT 127.0.0.1:443 HTTP/1.1", "502"), ("CONNECT [::1]:443 HTTP/1.1", "502"),
    ] { let got = say(&r, line).1; assert!(got.starts_with(&format!("HTTP/1.1 {status}")), "{line}: {got}"); }
    assert_eq!(count(&asked, "dial"), 0);
    assert!(say(&r, &format!("CONNECT {}:443 HTTP/1.1", "a".repeat(9000))).1.is_empty(), "an endless request is dropped");
}

#[test]
fn it_listens_on_this_computer_only_and_keeps_its_port() {
    let (d, _) = world(Reads::Nothing, CLOSED, none, good);
    let r = start(d.clone(), Way::Both);
    // the address this computer has in its network, found without sending anything
    let u = std::net::UdpSocket::bind("0.0.0.0:0").unwrap();
    if u.connect("192.0.2.1:9").is_ok() {
        let me = u.local_addr().unwrap().ip();
        if !me.is_loopback() { assert!(TcpStream::connect_timeout(&SocketAddr::new(me, r.port()), Duration::from_secs(1)).is_err(), "reachable from the network"); }
    }
    let other = Relay::start(d.clone(), Way::Both, r.port()).unwrap();
    assert_ne!(other.port(), r.port(), "a taken port is not fought for");
    let free = { let l = TcpListener::bind("127.0.0.1:0").unwrap(); l.local_addr().unwrap().port() };
    assert_eq!(Relay::start(d, Way::Both, free).unwrap().port(), free);
}

#[test]
fn thirty_connections_at_once_ask_for_the_address_once() {
    fn slow(_: &str) -> Vec<IpAddr> { std::thread::sleep(Duration::from_millis(200)); vec![GOOD, GOOD2] }
    let (d, asked) = world(Reads::Either, CLOSED, none, slow);
    let r = start(d, Way::Both);
    std::thread::scope(|s| for _ in 0..30 { s.spawn(|| assert!(visit(&r, "i1.sndcdn.com").is_ok())); });
    assert_eq!(count(&asked, "secure"), 1);
}

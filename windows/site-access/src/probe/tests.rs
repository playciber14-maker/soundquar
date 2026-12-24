use super::*;
use crate::world::*;

const CLOSED: &[&str] = &[SITE, COVERS];
fn nobody(_: SocketAddr) -> bool { false }
fn everybody(_: SocketAddr) -> bool { true }
fn dns_servers(a: SocketAddr) -> bool { crate::dns::DOH.iter().any(|d| IpAddr::V4(d.ip) == a.ip()) }

fn judge(reads: Reads, blocked: &'static [&'static str], shut: fn(SocketAddr) -> bool) -> Found {
    let (notes, t) = (Notes::default(), Instant::now());
    let found = look(&real(reads, blocked, shut), &notes);
    println!("{reads:?}: {found:?} in {:?}\n  {}", t.elapsed(), notes.lines().join("\n  "));
    found
}

#[test]
fn a_computer_without_internet_blames_nobody() {
    fn none(_: &str) -> Vec<IpAddr> { vec![] }
    fn dead(_: &str) -> Vec<IpAddr> { vec![DEAD] }
    for dns in [none, dead] { assert_eq!(look(&world(Reads::Nothing, CLOSED, dns, none).0, &Notes::default()), Found::Offline); }
}

// The rest needs the internet: cargo test -- --ignored --test-threads=2
#[test] #[ignore = "needs the internet"]
fn an_open_network() { assert_eq!(judge(Reads::Nothing, &[], nobody), Found::Open); }
#[test] #[ignore = "needs the internet"]
fn the_provider_of_the_first_report() { assert_eq!(judge(Reads::Either, CLOSED, nobody), Found::Closed { way: Some(Way::Both), covers: true }); }
#[test] #[ignore = "needs the internet"]
fn only_the_covers_are_closed() { assert_eq!(judge(Reads::Packet, &[COVERS], nobody), Found::Closed { way: Some(Way::Both), covers: true }); }
#[test] #[ignore = "needs the internet"]
fn a_provider_that_reads_everything() { assert_eq!(judge(Reads::All, CLOSED, nobody), Found::Closed { way: None, covers: false }); }
#[test] #[ignore = "needs the internet"]
fn a_lying_dns_and_the_protected_one_shut() { assert_eq!(judge(Reads::Nothing, CLOSED, dns_servers), Found::Closed { way: None, covers: false }); }
#[test] #[ignore = "needs the internet"]
fn no_cable() { assert_eq!(judge(Reads::Nothing, &[], everybody), Found::Offline); }

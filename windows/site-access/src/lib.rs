//! Reaches SoundCloud from networks where the provider closes it (0.11.0). Nothing of ours stands on the internet: a small
//! go-between on this computer (relay.rs, 127.0.0.1) takes the connections of the app's windows and of its player,
//! - asks a protected DNS for SoundCloud's addresses (dns.rs), because the provider's own DNS may give false ones;
//! - sends the first message of each connection, the one that names the site, in pieces (split.rs).
//!   Everything after that passes as it is, encrypted between the window and SoundCloud: the go-between cannot read it.
//!
//! probe.rs looks whether SoundCloud opens without help and, if not, which way of cutting helps. memory.rs keeps the
//! person's choice and the way that worked. The first report from a closed network (24.12.2026) is why `Way::Both` is tried first.

pub mod dns;
pub mod memory;
pub mod probe;
pub mod race;
pub mod relay;
pub mod split;
pub mod tls;
/// for the tests, here and in the app
#[cfg(any(test, feature = "pretend"))]
pub mod world;

pub use split::Way;

use std::io;
use std::net::{IpAddr, SocketAddr, TcpStream, ToSocketAddrs};
use std::sync::Arc;
use std::time::Duration;

pub const CONNECT: Duration = Duration::from_secs(4);
pub const SILENCE: Duration = Duration::from_secs(5);

/// The addresses that get protected DNS and a cut first message. Everything else (signing in through Google) passes as it is.
pub fn is_ours(host: &str) -> bool {
    let h = host.to_ascii_lowercase();
    ["soundcloud.com", "sndcdn.com", "soundcloud.cloud"].iter().any(|d| h == *d || h.strip_suffix(d).is_some_and(|rest| rest.ends_with('.')))
}

type Dial = dyn Fn(SocketAddr, Duration) -> io::Result<TcpStream> + Send + Sync;
type Lookup = dyn Fn(&str) -> io::Result<Vec<IpAddr>> + Send + Sync;
type Secure = dyn Fn(&Arc<Doors>, &str) -> Vec<IpAddr> + Send + Sync;

/// The ways out of this computer; the tests put a pretend closed network behind them.
pub struct Doors {
    pub dial: Box<Dial>,
    /// the system's own DNS
    pub lookup: Box<Lookup>,
    /// protected DNS; empty when none of its servers answers
    pub secure: Box<Secure>,
}

impl Doors {
    pub fn real() -> Doors {
        Doors {
            dial: Box::new(|a, t| TcpStream::connect_timeout(&a, t)),
            lookup: Box::new(|h| Ok((h, 443).to_socket_addrs()?.map(|a| a.ip()).collect())),
            secure: Box::new(dns::ask_any),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::is_ours;
    #[test]
    fn only_soundcloud_is_helped() {
        for h in ["soundcloud.com", "API-v2.soundcloud.com", "i1.sndcdn.com", "playback.media-streaming.soundcloud.cloud"] {
            assert!(is_ours(h), "{h}");
        }
        for h in ["accounts.google.com", "notsoundcloud.com", "soundcloud.com.evil.example", "sndcdn.com.", "", "github.com"] {
            assert!(!is_ours(h), "{h}");
        }
    }
}

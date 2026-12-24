//! Downloads. `Fetcher` is a trait so the pipeline can be tested without a network; `HttpFetcher` is the real one (ureq, rustls).
use crate::error::{EngineError, Result};
use crate::retry::RetryPolicy;
use std::time::Duration;

pub trait Fetcher: Send + Sync {
    /// The whole body of `url`. Errors: `Http(status)`, `Network(..)`.
    fn get(&self, url: &str) -> Result<Vec<u8>>;
}

/// The biggest answer we accept (a segment is about 200 KB; a playlist 12 KB).
pub const MAX_BODY: u64 = 16 * 1024 * 1024;

pub struct HttpFetcher {
    agent: ureq::Agent,
}

impl HttpFetcher {
    /// Connect and read timeouts come from the policy (5 s and 20 s, as in SoundCloud-Desktop).
    pub fn new(policy: &RetryPolicy) -> HttpFetcher {
        HttpFetcher::through(policy, None)
    }
    /// The same through the app's own go-between on this computer (site-access), listening on `port`.
    pub fn through(policy: &RetryPolicy, port: Option<u16>) -> HttpFetcher {
        let proxy = match port {
            Some(p) => ureq::Proxy::new(&format!("http://127.0.0.1:{p}")).ok(),
            None => ureq::Proxy::try_from_env(), // ureq's own default
        };
        let agent: ureq::Agent = ureq::Agent::config_builder()
            .proxy(proxy)
            .timeout_connect(Some(Duration::from_secs_f64(policy.connect_timeout)))
            .timeout_per_read(Some(Duration::from_secs_f64(policy.read_timeout)))
            .timeout_global(Some(Duration::from_secs_f64(policy.open_timeout.max(policy.read_timeout) * 2.0)))
            .build()
            .into();
        HttpFetcher { agent }
    }
}

impl Fetcher for HttpFetcher {
    fn get(&self, url: &str) -> Result<Vec<u8>> {
        if !(url.starts_with("https://") || url.starts_with("http://")) {
            return Err(EngineError::Unsupported("only http and https addresses".into()));
        }
        let mut res = self.agent.get(url).call().map_err(map_error)?;
        res.body_mut().with_config().limit(MAX_BODY).read_to_vec().map_err(map_error)
    }
}

fn map_error(e: ureq::Error) -> EngineError {
    match e {
        ureq::Error::StatusCode(c) => EngineError::Http(c),
        ureq::Error::Timeout(_) => EngineError::Network("timeout".into()),
        other => EngineError::Network(other.to_string()),
    }
}

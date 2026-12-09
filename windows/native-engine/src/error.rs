use std::fmt;

/// Everything that can go wrong while loading or playing a stream.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EngineError {
    /// The server answered with this HTTP status.
    Http(u16),
    /// The connection failed or timed out.
    Network(String),
    /// The data is damaged or truncated (a new download may fix it).
    Format(String),
    /// A valid stream that we do not play (encrypted, live, not AAC-LC, ...). Retrying cannot help.
    Unsupported(String),
    /// The caller cancelled (another track was chosen).
    Cancelled,
}

impl EngineError {
    /// True when retrying cannot help: the load fails at once and the caller hands the track to the site.
    /// Same rule as the Mac player: HTTP 403, 404, 451 and unsupported streams.
    pub fn is_permanent(&self) -> bool {
        match self {
            EngineError::Http(c) => matches!(c, 403 | 404 | 451),
            EngineError::Unsupported(_) => true,
            _ => false,
        }
    }
}

impl fmt::Display for EngineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            EngineError::Http(c) => write!(f, "http_{c}"),
            EngineError::Network(s) => write!(f, "network: {s}"),
            EngineError::Format(s) => write!(f, "format: {s}"),
            EngineError::Unsupported(s) => write!(f, "unsupported: {s}"),
            EngineError::Cancelled => write!(f, "cancelled"),
        }
    }
}

impl std::error::Error for EngineError {}

pub type Result<T> = std::result::Result<T, EngineError>;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn permanent_errors() {
        for c in [403, 404, 451] { assert!(EngineError::Http(c).is_permanent(), "{c}"); }
        for c in [400, 401, 429, 500, 502, 503] { assert!(!EngineError::Http(c).is_permanent(), "{c}"); }
        assert!(EngineError::Unsupported("x".into()).is_permanent());
        assert!(!EngineError::Network("x".into()).is_permanent());
        assert!(!EngineError::Format("x".into()).is_permanent());
        assert!(!EngineError::Cancelled.is_permanent());
    }
}

//! One question to LRCLIB (https://lrclib.net), the open base of song words, for the big "Сейчас играет" screen (0.15.0).
//! What to ask and which answer fits is decided in app/src/lib/lyrics.ts; here is only the way there. The page cannot ask by
//! itself: with the access help on (access.rs) its go-between lets nothing but SoundCloud through. So the question goes straight
//! from here, only to this one host, with nothing in it but the title, the artist and the length, and no cookies.
use serde::Serialize;
use std::sync::OnceLock;
use std::time::Duration;

const BASE: &str = "https://lrclib.net";
/// LRCLIB wants every program to name itself with its version and a page (https://lrclib.net/docs).
const AGENT: &str = concat!("SoundQuar v", env!("CARGO_PKG_VERSION"), " (https://github.com/playciber14-maker/soundquar)");
const KEYS: [&str; 4] = ["track_name", "artist_name", "duration", "q"];
const MAX_BODY: u64 = 8 * 1024 * 1024;

#[derive(Serialize, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Reply {
    status: u16,
    body: String,
    retry_after: Option<String>,
}

/// The address of a question; None: not a question for this base.
fn address(base: &str, path: &str, query: &[(String, String)]) -> Option<String> {
    if !matches!(path, "get" | "search") || query.is_empty() || !query.iter().all(|(k, v)| KEYS.contains(&k.as_str()) && v.len() < 2000) {
        return None;
    }
    let q: Vec<String> = query.iter().map(|(k, v)| format!("{k}={}", escape(v))).collect();
    Some(format!("{base}/api/{path}?{}", q.join("&")))
}
/// Every byte but letters, digits and `-._~` as %XX: a plus or an ampersand in a title stays a part of the title.
fn escape(s: &str) -> String {
    s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-._~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
}

fn agent(only_https: bool, whole: Duration) -> ureq::Agent {
    ureq::Agent::config_builder()
        .https_only(only_https)
        .http_status_as_error(false)
        .max_redirects(0) // the question goes to the base and nowhere else
        .max_redirects_will_error(false)
        .user_agent(AGENT)
        .timeout_connect(Some(Duration::from_secs(10).min(whole)))
        .timeout_global(Some(whole))
        .build()
        .into()
}

fn ask(agent: &ureq::Agent, url: &str) -> Result<Reply, String> {
    let mut res = agent.get(url).header("Accept", "application/json").call().map_err(|e| e.to_string())?;
    let status = res.status().as_u16();
    let retry_after = res.headers().get("retry-after").and_then(|v| v.to_str().ok()).map(String::from);
    let body = res.body_mut().with_config().limit(MAX_BODY).read_to_vec().map_err(|e| e.to_string())?;
    Ok(Reply { status, body: String::from_utf8_lossy(&body).into_owned(), retry_after })
}

/// Async, and the waiting is done on a thread made for it: a slow base must hold up neither the window nor other commands.
#[tauri::command]
pub async fn lyrics_ask(path: String, query: Vec<(String, String)>) -> Result<Reply, String> {
    static AGENTS: OnceLock<ureq::Agent> = OnceLock::new();
    let url = address(BASE, &path, &query).ok_or("bad_question")?;
    let agent = AGENTS.get_or_init(|| agent(true, Duration::from_secs(20))).clone();
    tauri::async_runtime::spawn_blocking(move || ask(&agent, &url)).await.map_err(|e| e.to_string())?
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Read, Write};
    use std::net::TcpListener;

    fn q(v: &[(&str, &str)]) -> Vec<(String, String)> {
        v.iter().map(|(a, b)| (a.to_string(), b.to_string())).collect()
    }
    /// A base that gives this one answer; what it was asked comes back.
    fn base(answer: Vec<u8>, stay: Duration) -> (String, std::thread::JoinHandle<String>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let at = format!("http://{}", l.local_addr().unwrap());
        let t = std::thread::spawn(move || {
            let (mut s, _) = l.accept().unwrap();
            let (mut seen, mut b) = (Vec::new(), [0u8; 1024]);
            while !seen.windows(4).any(|w| w == b"\r\n\r\n") {
                let n = s.read(&mut b).unwrap();
                if n == 0 { break; }
                seen.extend_from_slice(&b[..n]);
            }
            std::thread::sleep(stay);
            let _ = s.write_all(&answer);
            String::from_utf8_lossy(&seen).into_owned()
        });
        (at, t)
    }
    fn http(status: &str, more: &str, body: &[u8]) -> Vec<u8> {
        let mut v = format!("HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n{more}\r\n", body.len()).into_bytes();
        v.extend_from_slice(body);
        v
    }
    fn there(answer: Vec<u8>) -> (Result<Reply, String>, String) {
        let (at, t) = base(answer, Duration::ZERO);
        let url = address(&at, "get", &q(&[("track_name", "Paper Boats"), ("duration", "200")])).unwrap();
        (ask(&agent(false, Duration::from_secs(5)), &url), t.join().unwrap())
    }

    #[test]
    fn the_address_is_only_a_question_to_the_base() {
        let a = address(BASE, "get", &q(&[("track_name", "1+1 & more=yes #2 / лодка"), ("artist_name", "Mira?"), ("duration", "200")])).unwrap();
        assert_eq!(a, "https://lrclib.net/api/get?track_name=1%2B1%20%26%20more%3Dyes%20%232%20%2F%20%D0%BB%D0%BE%D0%B4%D0%BA%D0%B0&artist_name=Mira%3F&duration=200");
        for (path, query) in [("publish", q(&[("q", "x")])), ("../x", q(&[("q", "x")])), ("get", vec![]), ("get", q(&[("user", "me")])), ("search", q(&[("q", &"x".repeat(5000))]))] {
            assert_eq!(address(BASE, path, &query), None, "{path}");
        }
    }

    #[test]
    fn asks_and_brings_the_answer_as_it_is() {
        let (r, seen) = there(http("200 OK", "", "{\"trackName\":\"Лодки\"}".as_bytes()));
        assert_eq!(r.unwrap(), Reply { status: 200, body: "{\"trackName\":\"Лодки\"}".into(), retry_after: None });
        let low = seen.to_lowercase();
        assert!(seen.starts_with("GET /api/get?track_name=Paper%20Boats&duration=200 HTTP/1.1\r\n"), "{seen}");
        assert!(low.contains(&format!("user-agent: soundquar v{} (https://github.com/playciber14-maker/soundquar)\r\n", env!("CARGO_PKG_VERSION"))), "{seen}");
        for no in ["cookie:", "authorization:", "referer:", "@"] { assert!(!low.contains(no), "{no} in {seen}"); }
        assert_eq!(serde_json::to_value(Reply { status: 429, body: String::new(), retry_after: Some("7".into()) }).unwrap(), serde_json::json!({ "status": 429, "body": "", "retryAfter": "7" }));
    }

    #[test]
    fn refusals_are_answers_too() {
        assert_eq!(there(http("404 Not Found", "", b"{}")).0.unwrap().status, 404);
        assert_eq!(there(http("429 Too Many Requests", "Retry-After: 7\r\n", b"busy")).0.unwrap(), Reply { status: 429, body: "busy".into(), retry_after: Some("7".into()) });
        // nobody is followed to another place
        assert_eq!(there(http("302 Found", "Location: http://127.0.0.1:9/elsewhere\r\n", b"")).0.unwrap().status, 302);
        assert_eq!(there(http("200 OK", "", &[0xff, 0xfe, b'x'])).0.unwrap().status, 200);
    }

    #[test]
    fn a_broken_or_slow_base_is_an_error() {
        let mut cut = http("200 OK", "", b"{\"trackName\":\"Paper Boats\"}");
        cut.truncate(cut.len() - 9);
        assert!(there(cut).0.is_err(), "half an answer");
        assert!(there(b"hello".to_vec()).0.is_err(), "not HTTP");
        assert!(there(Vec::new()).0.is_err(), "hung up");
        assert!(there(http("200 OK", "", &vec![b'x'; MAX_BODY as usize + 10])).0.is_err(), "endless");
        let (at, t) = base(http("200 OK", "", b"{}"), Duration::from_millis(900));
        let begin = std::time::Instant::now();
        assert!(ask(&agent(false, Duration::from_millis(250)), &format!("{at}/api/get?q=x")).is_err(), "too slow");
        assert!(begin.elapsed() < Duration::from_millis(800));
        let _ = t.join();
        assert!(ask(&agent(true, Duration::from_secs(1)), "http://127.0.0.1:9/api/get?q=x").is_err(), "only https");
    }

    /// By hand only (`cargo test --lib real_base -- --ignored`): the real base answers this program.
    #[test]
    #[ignore]
    fn real_base() {
        let r = tauri::async_runtime::block_on(lyrics_ask("search".into(), q(&[("track_name", "Yesterday"), ("artist_name", "The Beatles")]))).unwrap();
        assert_eq!(r.status, 200);
        assert!(serde_json::from_str::<serde_json::Value>(&r.body).unwrap().as_array().unwrap().iter().any(|x| x["syncedLyrics"].is_string()));
    }
}

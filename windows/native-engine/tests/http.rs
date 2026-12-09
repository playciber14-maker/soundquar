//! The real downloader against a tiny local HTTP server (no internet).
use native_engine::error::EngineError;
use native_engine::fetch::{Fetcher, HttpFetcher};
use native_engine::retry::RetryPolicy;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::time::{Duration, Instant};

/// Serves `n` connections: path decides the answer.
fn serve(n: usize) -> String {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = l.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for _ in 0..n {
            let (mut s, _) = match l.accept() { Ok(x) => x, Err(_) => return };
            std::thread::spawn(move || {
                let mut buf = [0u8; 2048];
                let k = s.read(&mut buf).unwrap_or(0);
                let req = String::from_utf8_lossy(&buf[..k]).to_string();
                let path = req.split_whitespace().nth(1).unwrap_or("/").to_string();
                let (head, body): (&str, Vec<u8>) = match path.as_str() {
                    "/ok" => ("200 OK", (0..=255u8).cycle().take(300_000).collect()),
                    "/missing" => ("404 Not Found", b"no".to_vec()),
                    "/forbidden" => ("403 Forbidden", vec![]),
                    "/boom" => ("500 Internal Server Error", vec![]),
                    "/slow" => { std::thread::sleep(Duration::from_secs(4)); ("200 OK", b"late".to_vec()) }
                    "/huge" => {
                        let _ = s.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 20000000\r\nConnection: close\r\n\r\n");
                        let chunk = vec![0u8; 1 << 20];
                        for _ in 0..20 { if s.write_all(&chunk).is_err() { break; } }
                        return;
                    }
                    _ => ("400 Bad Request", vec![]),
                };
                let _ = s.write_all(format!("HTTP/1.1 {head}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len()).as_bytes());
                let _ = s.write_all(&body);
            });
        }
    });
    format!("http://127.0.0.1:{port}")
}

fn fetcher() -> HttpFetcher {
    HttpFetcher::new(&RetryPolicy { read_timeout: 1.0, connect_timeout: 1.0, ..RetryPolicy::default() })
}

#[test]
fn body_and_statuses() {
    let base = serve(8);
    let f = fetcher();
    let ok = f.get(&format!("{base}/ok")).unwrap();
    assert_eq!(ok.len(), 300_000);
    assert!(ok.iter().enumerate().all(|(i, b)| *b == (i % 256) as u8));
    assert_eq!(f.get(&format!("{base}/missing")), Err(EngineError::Http(404)));
    assert_eq!(f.get(&format!("{base}/forbidden")), Err(EngineError::Http(403)));
    assert_eq!(f.get(&format!("{base}/boom")), Err(EngineError::Http(500)));
}

#[test]
fn a_silent_server_times_out_in_about_the_read_timeout() {
    let base = serve(2);
    let t0 = Instant::now();
    let r = fetcher().get(&format!("{base}/slow"));
    assert!(matches!(r, Err(EngineError::Network(_))), "{r:?}");
    assert!(t0.elapsed() < Duration::from_secs(3), "{:?}", t0.elapsed());
}

#[test]
fn nothing_listening_is_a_network_error() {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = l.local_addr().unwrap().port();
    drop(l);
    let r = fetcher().get(&format!("http://127.0.0.1:{port}/x"));
    assert!(matches!(r, Err(EngineError::Network(_))), "{r:?}");
}

#[test]
fn too_big_answers_and_odd_schemes_are_refused() {
    let base = serve(2);
    let f = fetcher();
    assert!(f.get(&format!("{base}/huge")).is_err());
    assert!(matches!(f.get("file:///etc/passwd"), Err(EngineError::Unsupported(_))));
    assert!(matches!(f.get("ftp://x/y"), Err(EngineError::Unsupported(_))));
}

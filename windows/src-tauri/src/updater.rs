//! Updates (0.9.0). The app reads `latest.json` of the latest published GitHub release (address and public key in
//! tauri.conf.json → plugins.updater), and only when the user presses the button downloads the installer, checks its
//! minisign signature with the built-in public key (and that the signature was made for the announced version,
//! `requireSignedVersion`), runs it (NSIS, passive: a small progress window, no questions, no console) and quits;
//! the installer starts the new version. Everything is done by Tauri's own updater plugin; this file only decides
//! which versions count (plain X.Y.Z, strictly newer) and turns its errors into short codes for the interface
//! (app/src/lib/update.ts).

use serde::Serialize;
use std::sync::Mutex;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use tauri_plugin_updater::{Error as UpdError, Update, Updater, UpdaterBuilder, UpdaterExt};

/// A version is offered only if it is a plain release (no "-beta", no "+build") and strictly newer than the running one.
pub fn is_newer(current: &semver::Version, offered: &semver::Version) -> bool {
    offered.pre.is_empty() && offered.build.is_empty() && offered > current
}

/// The rules every check uses (the app and the test): which versions count.
pub fn configure(b: UpdaterBuilder) -> UpdaterBuilder {
    b.version_comparator(|current, release| is_newer(&current, &release.version))
}

/// What the interface shows on the button and in its panel.
#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Offer {
    pub version: String,
    pub notes: String,
    pub current: String,
}

/// Short error codes; app/src/lib/update.ts turns them into text.
pub fn error_code(e: &UpdError) -> &'static str {
    match e {
        // a manifest that is not JSON comes back from reqwest as a decoding error
        UpdError::Reqwest(e) if e.is_decode() => "bad_manifest",
        UpdError::Network(_) | UpdError::Reqwest(_) => "network",
        UpdError::Minisign(_)
        | UpdError::Base64(_)
        | UpdError::SignatureUtf8(_)
        | UpdError::SignedVersionMismatch { .. }
        | UpdError::MissingSignedVersion => "signature",
        UpdError::TargetNotFound(_) | UpdError::TargetsNotFound(_) => "no_platform",
        // the address answered with an error status (for example a release without latest.json)
        UpdError::ReleaseNotFound => "not_found",
        UpdError::Serialization(_) | UpdError::Semver(_) | UpdError::UrlParse(_) => "bad_manifest",
        UpdError::InvalidUpdaterFormat => "bad_file",
        UpdError::Io(_) => "installer",
        UpdError::InsecureTransportProtocol => "insecure",
        _ => "other",
    }
}

/// Asks the manifest; a release without a Windows entry is "nothing new", not an error.
pub async fn check_with(updater: &Updater) -> Result<Option<(Update, Offer)>, &'static str> {
    match updater.check().await {
        Ok(Some(u)) => {
            let offer = Offer {
                version: u.version.clone(),
                notes: u.body.clone().unwrap_or_default().chars().take(4000).collect(),
                current: u.current_version.clone(),
            };
            Ok(Some((u, offer)))
        }
        Ok(None) => Ok(None),
        Err(e) => match error_code(&e) {
            "no_platform" => Ok(None),
            code => Err(code),
        },
    }
}

/// The update found by the last check, kept until the user presses "Update".
#[derive(Default)]
pub struct PendingUpdate(Mutex<Option<Update>>);

fn updater<R: Runtime>(app: &AppHandle<R>) -> Result<Updater, &'static str> {
    let handle = app.clone();
    // Before the app quits for the installer: stop the music and clear the Discord status.
    let b = configure(app.updater_builder()).on_before_exit(move || before_exit(&handle));
    // A debug build may be pointed at a test server; a release build always uses the address in tauri.conf.json.
    #[cfg(debug_assertions)]
    let b = match std::env::var("SQ_UPDATE_ENDPOINT").ok().and_then(|s| s.parse().ok()) {
        Some(u) => b.endpoints(vec![u]).map_err(|e| error_code(&e))?,
        None => b,
    };
    b.build().map_err(|e| error_code(&e))
}

fn before_exit<R: Runtime>(app: &AppHandle<R>) {
    if let Some(engine) = app.try_state::<crate::engine::NativeEngine>() {
        crate::engine::stop_all(&engine);
    }
    if let Some(d) = app.try_state::<crate::discord::Discord>() {
        d.shutdown();
        std::thread::sleep(std::time::Duration::from_millis(300));
    }
}

/// Is there a newer version? (None: no.) Errors are codes; the interface stays quiet about them on automatic checks.
#[tauri::command]
pub async fn update_check(app: AppHandle, pending: State<'_, PendingUpdate>) -> Result<Option<Offer>, String> {
    let u = updater(&app).map_err(String::from)?;
    let found = check_with(&u).await.map_err(String::from)?;
    let mut slot = pending.0.lock().map_err(|_| "other".to_string())?;
    match found {
        Some((update, offer)) => {
            *slot = Some(update);
            Ok(Some(offer))
        }
        None => {
            *slot = None;
            Ok(None)
        }
    }
}

#[derive(Serialize, Clone)]
struct Progress {
    phase: &'static str,
    done: u64,
    total: Option<u64>,
}

/// Downloads the offered installer (progress as `update-progress` events to the main window), checks its signature,
/// starts it and quits. Returns only on failure, with a code: the app then keeps running as it was.
#[tauri::command]
pub async fn update_install(app: AppHandle, pending: State<'_, PendingUpdate>) -> Result<(), String> {
    let update = pending.0.lock().map_err(|_| "other".to_string())?.clone().ok_or("no_update")?;
    let mut done: u64 = 0;
    let mut last_emit: u64 = 0;
    let progress_app = app.clone();
    let bytes = update
        .download(
            |chunk, total| {
                done += chunk as u64;
                // about every 1% (and never more often than every 64 KB)
                let step = total.map(|t| (t / 100).max(65_536)).unwrap_or(262_144);
                if done - last_emit >= step || Some(done) == total {
                    last_emit = done;
                    let _ = progress_app.emit_to("main", "update-progress", Progress { phase: "download", done, total });
                }
            },
            || {},
        )
        .await
        .map_err(|e| error_code(&e).to_string())?;
    let _ = app.emit_to("main", "update-progress", Progress { phase: "install", done, total: Some(done) });
    // Checks the signature again, writes the installer to a temporary folder, starts it and exits the app.
    // It comes back only if the installer could not be started.
    update.install(bytes).map_err(|e| error_code(&e).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(s: &str) -> semver::Version {
        semver::Version::parse(s).unwrap()
    }

    #[test]
    fn newer_versions_only() {
        assert!(is_newer(&v("0.9.0"), &v("0.9.1")));
        assert!(is_newer(&v("0.8.1"), &v("0.8.10")));
        assert!(is_newer(&v("0.9.9"), &v("0.10.0")));
        assert!(!is_newer(&v("0.9.0"), &v("0.9.0")), "same version");
        assert!(!is_newer(&v("0.9.1"), &v("0.9.0")), "older version");
        assert!(!is_newer(&v("0.8.10"), &v("0.8.9")), "numbers, not text");
        assert!(!is_newer(&v("0.9.0"), &v("0.9.1-beta.1")), "pre-release");
        assert!(!is_newer(&v("0.9.0"), &v("1.0.0-rc.1")), "pre-release of a major version");
        assert!(!is_newer(&v("0.9.0"), &v("0.9.1+build.5")), "build metadata");
    }

    #[test]
    fn error_codes() {
        assert_eq!(error_code(&UpdError::Network("x".into())), "network");
        assert_eq!(error_code(&UpdError::MissingSignedVersion), "signature");
        assert_eq!(error_code(&UpdError::Minisign(minisign_verify::Error::InvalidSignature)), "signature");
        assert_eq!(error_code(&UpdError::SignedVersionMismatch { signed: "0.9.0".into(), announced: "0.9.1".into() }), "signature");
        assert_eq!(error_code(&UpdError::TargetNotFound("windows-x86_64".into())), "no_platform");
        assert_eq!(error_code(&UpdError::ReleaseNotFound), "not_found");
        assert_eq!(error_code(&UpdError::InvalidUpdaterFormat), "bad_file");
        assert_eq!(error_code(&UpdError::Io(std::io::Error::other("x"))), "installer");
    }

    /// The updater settings in tauri.conf.json: our address, our key, the signed version required, no test shortcuts.
    #[test]
    fn config_is_safe() {
        let conf: serde_json::Value = serde_json::from_str(include_str!("../tauri.conf.json")).unwrap();
        let u = &conf["plugins"]["updater"];
        assert_eq!(u["endpoints"], serde_json::json!(["https://github.com/playciber14-maker/soundquar/releases/latest/download/latest.json"]));
        assert_eq!(u["requireSignedVersion"], true);
        assert_eq!(u["windows"]["installMode"], "passive");
        for k in ["dangerousInsecureTransportProtocol", "dangerousAcceptInvalidCerts", "dangerousAcceptInvalidHostnames", "allowDowngrades"] {
            assert!(u.get(k).is_none() || u[k] == false, "{k} must be off");
        }
        let pk = u["pubkey"].as_str().unwrap();
        let text = String::from_utf8(base64_decode(pk)).unwrap();
        // our key (id 6F1A5D34256E4EF7; its secret half is kept outside the project, see tmp/plans/soundquar-update-release.md)
        assert!(text.starts_with("untrusted comment: minisign public key: 6F1A5D34256E4EF7\n"), "our minisign public key");
        assert_eq!(text.lines().nth(1), Some("RWT3Tm4lNF0ab8FTZyhhtmHJChHLjthCrePLDgAw4uJA5iY4gzoZbPpY"), "our key, not another one");
    }

    fn base64_decode(s: &str) -> Vec<u8> {
        const T: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        let mut out = Vec::new();
        let (mut buf, mut bits) = (0u32, 0);
        for c in s.bytes().filter(|&c| c != b'=') {
            buf = (buf << 6) | T.iter().position(|&x| x == c).expect("base64") as u32;
            bits += 6;
            if bits >= 8 {
                bits -= 8;
                out.push((buf >> bits) as u8);
            }
        }
        out
    }

    /// Run by scripts/make-update.sh before a release: the signed installer (SQ_VERIFY_FILE, its .sig next to it) must pass
    /// the same check the updater makes, with the public key in tauri.conf.json, and be signed for SQ_VERIFY_VERSION.
    #[test]
    #[ignore = "run by scripts/make-update.sh"]
    fn verify_release_file() {
        let file = std::env::var("SQ_VERIFY_FILE").expect("SQ_VERIFY_FILE");
        let version = std::env::var("SQ_VERIFY_VERSION").expect("SQ_VERIFY_VERSION");
        let conf: serde_json::Value = serde_json::from_str(include_str!("../tauri.conf.json")).unwrap();
        let pubkey = String::from_utf8(base64_decode(conf["plugins"]["updater"]["pubkey"].as_str().unwrap())).unwrap();
        let sig = std::fs::read_to_string(format!("{file}.sig")).expect("the .sig file");
        let sig = String::from_utf8(base64_decode(sig.trim())).expect("signature text");
        let pk = minisign_verify::PublicKey::decode(&pubkey).expect("public key");
        let sig = minisign_verify::Signature::decode(&sig).expect("signature");
        let data = std::fs::read(&file).expect("the file");
        pk.verify(&data, &sig, true).expect("the signature does not match the public key in tauri.conf.json");
        let signed = sig.trusted_comment().split('\t').find_map(|f| f.strip_prefix("version:"));
        assert_eq!(signed, Some(version.as_str()), "signed for another version");
        println!("signature OK for {version}");
    }

    // ---- the whole path through Tauri's real updater, against a local server ----------------------------------
    // Run by scripts/test-update.sh, which makes a throwaway key and signed test files in a folder (SQ_UPDATE_TEST_DIR):
    //   pub.txt (base64 public key), new.exe + new.exe.sig (0.9.1), other.sig (new.exe by another key),
    //   wrongver.sig (new.exe signed as 0.9.0), nover.sig (new.exe signed without a version).

    struct Server {
        port: u16,
    }

    /// Serves files of `dir`; a path starting with /cut/ sends half the file and hangs up.
    fn serve(dir: std::path::PathBuf) -> Server {
        use std::io::{Read, Write};
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = l.local_addr().unwrap().port();
        std::thread::spawn(move || {
            for s in l.incoming() {
                let Ok(mut s) = s else { continue };
                let dir = dir.clone();
                std::thread::spawn(move || {
                    let mut req = [0u8; 4096];
                    let n = s.read(&mut req).unwrap_or(0);
                    let line = String::from_utf8_lossy(&req[..n]).lines().next().unwrap_or("").to_string();
                    let path = line.split_whitespace().nth(1).unwrap_or("/").to_string();
                    let (cut, rel) = match path.strip_prefix("/cut/") {
                        Some(r) => (true, r.to_string()),
                        None => (false, path.trim_start_matches('/').to_string()),
                    };
                    match std::fs::read(dir.join(&rel)) {
                        Ok(body) => {
                            let send = if cut { &body[..body.len() / 2] } else { &body[..] };
                            let _ = write!(s, "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len());
                            let _ = s.write_all(send);
                        }
                        Err(_) => {
                            let _ = write!(s, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                        }
                    }
                });
            }
        });
        Server { port }
    }

    fn app(pubkey: &str) -> tauri::App<tauri::test::MockRuntime> {
        let mut ctx = tauri::test::mock_context(tauri::test::noop_assets());
        ctx.package_info_mut().version = v("0.9.0");
        let conf: serde_json::Value = serde_json::from_str(include_str!("../tauri.conf.json")).unwrap();
        let mut updater = conf["plugins"]["updater"].clone();
        updater["pubkey"] = serde_json::Value::String(pubkey.to_string());
        ctx.config_mut().plugins.0.insert("updater".into(), updater);
        tauri::test::mock_builder()
            .plugin(tauri_plugin_updater::Builder::new().build())
            .build(ctx)
            .unwrap()
    }

    #[test]
    #[ignore = "run by scripts/test-update.sh"]
    fn update_end_to_end() {
        let dir = std::path::PathBuf::from(std::env::var("SQ_UPDATE_TEST_DIR").expect("SQ_UPDATE_TEST_DIR"));
        let read = |f: &str| std::fs::read_to_string(dir.join(f)).unwrap().trim().to_string();
        let new_exe = std::fs::read(dir.join("new.exe")).unwrap();
        let mut tampered = new_exe.clone();
        let mid = tampered.len() / 2;
        tampered[mid] ^= 0xff;
        std::fs::write(dir.join("tampered.exe"), &tampered).unwrap();
        let srv = serve(dir.clone());
        let base = format!("http://127.0.0.1:{}", srv.port);
        let app = app(&read("pub.txt"));

        let manifest = |name: &str, version: &str, url: &str, sig: &str, platform: &str| {
            let m = serde_json::json!({
                "version": version, "notes": "Что нового", "pub_date": "2026-12-16T00:00:00Z",
                "platforms": { platform: { "url": url, "signature": sig },
                               "darwin-aarch64": { "url": "https://x/a.zip", "signature": "AAAA", "sha256": "ab", "size": 1 } }
            });
            std::fs::write(dir.join(format!("{name}.json")), m.to_string()).unwrap();
            format!("{base}/{name}.json")
        };
        let rt = tokio_rt();
        let check = |endpoint: String| {
            let u = configure(app.updater_builder())
                .target("windows-x86_64")
                .endpoints(vec![endpoint.parse().unwrap()])
                .unwrap()
                .build()
                .unwrap();
            rt.block_on(check_with(&u))
        };
        let download = |u: &Update| rt.block_on(u.download(|_, _| {}, || {})).map_err(|e| error_code(&e));
        let good_sig = read("new.exe.sig");
        let exe_url = format!("{base}/new.exe");

        // the good update: offered, downloaded, signature accepted, bytes unchanged
        let (u, offer) = check(manifest("good", "0.9.1", &exe_url, &good_sig, "windows-x86_64")).unwrap().expect("offered");
        assert_eq!(offer, Offer { version: "0.9.1".into(), notes: "Что нового".into(), current: "0.9.0".into() });
        assert_eq!(download(&u).expect("good download"), new_exe);
        assert!(u.verify(&new_exe).is_ok());

        // refused at the download: the file changed, another key, empty signature, signed for another version or none
        let refused = |name: &str, url: &str, sig: &str| {
            let (u, _) = check(manifest(name, "0.9.1", url, sig, "windows-x86_64")).unwrap().expect("offered");
            download(&u)
        };
        assert_eq!(refused("tampered", &format!("{base}/tampered.exe"), &good_sig), Err("signature"), "changed file");
        assert_eq!(refused("otherkey", &exe_url, &read("other.sig")), Err("signature"), "another key");
        assert_eq!(refused("empty", &exe_url, ""), Err("signature"), "empty signature");
        assert_eq!(refused("wrongver", &exe_url, &read("wrongver.sig")), Err("signature"), "0.9.0 signature under 0.9.1");
        assert_eq!(refused("nover", &exe_url, &read("nover.sig")), Err("signature"), "signature without a version");
        assert!(refused("cut", &format!("{base}/cut/new.exe"), &good_sig).is_err(), "interrupted download");
        assert!(u.verify(&tampered).is_err(), "verify refuses a changed file");

        // not offered: older, same, pre-release, no Windows file
        assert!(check(manifest("older", "0.8.9", &exe_url, &good_sig, "windows-x86_64")).unwrap().is_none(), "older");
        assert!(check(manifest("same", "0.9.0", &exe_url, &good_sig, "windows-x86_64")).unwrap().is_none(), "same");
        assert!(check(manifest("beta", "0.9.1-beta.1", &exe_url, &good_sig, "windows-x86_64")).unwrap().is_none(), "pre-release");
        assert!(check(manifest("maconly", "0.9.1", &exe_url, &good_sig, "linux-x86_64")).unwrap().is_none(), "no Windows entry");

        // errors: a broken manifest, a missing one
        std::fs::write(dir.join("broken.json"), "{\"version\": \"0.9.1\", \"platf").unwrap();
        assert_eq!(check(format!("{base}/broken.json")).err(), Some("bad_manifest"), "broken manifest");
        assert_eq!(check(format!("{base}/missing.json")).err(), Some("not_found"), "missing manifest");
        // a manifest that is JSON but not a release
        std::fs::write(dir.join("odd.json"), "{\"version\": 5}").unwrap();
        assert_eq!(check(format!("{base}/odd.json")).err(), Some("bad_manifest"), "JSON that is not a release");
        // a manifest with a version that is not a number
        std::fs::write(dir.join("words.json"), "{\"version\": \"new\", \"platforms\": {}}").unwrap();
        assert!(check(format!("{base}/words.json")).is_err(), "a version that is not X.Y.Z");
    }

    fn tokio_rt() -> tauri::async_runtime::TokioHandle {
        tauri::async_runtime::handle().inner().clone()
    }
}

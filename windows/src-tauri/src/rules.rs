//! Pure rules (no window, no WebView2), so they can be tested on any machine:
//! - which calls the app's own window may make on the site, with checked arguments;
//! - when the site page may ask for a real mouse click.

use serde_json::Value;
use std::time::{Duration, Instant};

/// How long after a command the page may ask for a real click, and how many clicks.
const PLAY_WINDOW: Duration = Duration::from_secs(30); // page load + button search + a retry
const PLAY_CLICKS: u8 = 4;
const ACTION_WINDOW: Duration = Duration::from_millis(1500);
const ACTION_CLICKS: u8 = 2;

#[derive(Default, Debug)]
pub struct ClickGrants {
    play_until: Option<Instant>,
    play_left: u8,
    action_until: Option<Instant>,
    action_left: u8,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClickKind {
    Play,
    Action,
}

impl ClickGrants {
    /// Called when the app's own window sends a command that may need a real click.
    pub fn grant(&mut self, kind: ClickKind, now: Instant) {
        match kind {
            ClickKind::Play => {
                self.play_until = Some(now + PLAY_WINDOW);
                self.play_left = PLAY_CLICKS;
            }
            ClickKind::Action => {
                self.action_until = Some(now + ACTION_WINDOW);
                self.action_left = ACTION_CLICKS;
            }
        }
    }

    /// Called when the page asks for a click. True once per grant click; false if nobody asked for it.
    pub fn take(&mut self, kind: ClickKind, now: Instant) -> bool {
        let (until, left) = match kind {
            ClickKind::Play => (&mut self.play_until, &mut self.play_left),
            ClickKind::Action => (&mut self.action_until, &mut self.action_left),
        };
        match *until {
            Some(t) if now <= t && *left > 0 => {
                *left -= 1;
                true
            }
            _ => false,
        }
    }
}

/// A start-by-address command that arrived while the site page was still loading (or was just reloaded
/// for a retry). Run by the page-load handler once the page has finished loading, or by a fallback timer
/// if it never reports that. `set` hands out a number, so a late timer of an older request cannot run a
/// newer request before its page has loaded.
const PENDING_WINDOW: Duration = Duration::from_secs(40);

#[derive(Default, Debug)]
pub struct PendingPlay {
    js: Option<String>,
    until: Option<Instant>,
    id: u64,
}

impl PendingPlay {
    pub fn set(&mut self, js: String, now: Instant) -> u64 {
        self.id += 1;
        self.js = Some(js);
        self.until = Some(now + PENDING_WINDOW);
        self.id
    }
    /// The waiting command, if there is one that has not expired. `only` restricts it to one request (the timer's).
    pub fn take(&mut self, only: Option<u64>, now: Instant) -> Option<String> {
        if only.is_some_and(|i| i != self.id) {
            return None;
        }
        let fresh = self.until.is_some_and(|t| now <= t);
        let js = self.js.take();
        self.until = None;
        if fresh { js } else { None }
    }
    #[cfg(test)]
    pub fn waiting(&self) -> bool {
        self.js.is_some()
    }
}

/// "reloadPlay" is a start-by-address command that first reloads the site page (the one automatic retry
/// of the app's own window). Returns whether it is one and the name whose arguments are checked.
pub fn split_reload(name: &str) -> (bool, &str) {
    if name == "reloadPlay" { (true, "playUrl") } else { (false, name) }
}

/// What a command needs from the click permission.
pub fn click_kind_of(name: &str) -> Option<ClickKind> {
    match name {
        "playUrl" => Some(ClickKind::Play),
        "seekTo" | "toggleLike" | "setShuffle" => Some(ClickKind::Action),
        _ => None,
    }
}

fn is_soundcloud(url: &tauri::Url) -> bool {
    let host = url.host_str().unwrap_or("");
    url.scheme() == "https" && (host == "soundcloud.com" || host.ends_with(".soundcloud.com"))
}

// ---- Reading the user's data through the site's own session (apiGet) ---------------------------------

fn is_safe_query(q: &str) -> bool {
    q.len() <= 1500 && !q.chars().any(|c| c.is_control() || c == ' ' || c == '#' || c == '\\')
}

/// Paths of api-v2.soundcloud.com the app may read (GET only). Everything else is refused.
fn api_path_allowed(path: &str) -> bool {
    const EXACT: [&str; 10] = [
        "/me", "/me/artist-shortcuts", "/me/library/all", "/me/play-history/tracks", "/me/play-history/contexts",
        "/me/track_likes/ids", "/mixed-selections", "/tracks", "/resolve", "/me/followings/ids",
    ];
    if EXACT.contains(&path) {
        return true;
    }
    let seg: Vec<&str> = path.trim_start_matches('/').split('/').collect();
    let digits = |x: &str| !x.is_empty() && x.len() <= 15 && x.bytes().all(|b| b.is_ascii_digit());
    match seg.as_slice() {
        ["users", id] | ["playlists", id] => digits(id),
        ["users", id, "track_likes" | "followings" | "tracks"] => digits(id),
        // the app's own player (0.7.0): one track, the tracks that go well after it, and a stream address of a track
        ["tracks", id] => digits(id),
        ["tracks", id, "related"] => digits(id),
        ["media", urn, uuid, "stream", "hls" | "progressive"] => {
            let rest = urn.strip_prefix("soundcloud:tracks:").or_else(|| urn.strip_prefix("soundcloud%3Atracks%3A"));
            rest.is_some_and(digits) && !uuid.is_empty() && uuid.len() <= 64 && uuid.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
        }
        ["search", "tracks" | "playlists" | "albums" | "users"] => true,
        ["system-playlists", urn] => {
            !urn.is_empty() && urn.len() <= 200 && urn.bytes().all(|b| b.is_ascii_alphanumeric() || b"%:_.-".contains(&b))
        }
        _ => false,
    }
}

/// Where an apiGet target leads: the site's API (read with its session) or a waveform file.
#[derive(Debug, PartialEq, Eq)]
pub enum ApiKind {
    Api,
    Wave,
}

pub fn classify_api_target(target: &str) -> Result<ApiKind, String> {
    if target.len() > 1700 || target.chars().any(|c| c.is_control() || c == ' ') {
        return Err("bad_target".into());
    }
    if target.starts_with('/') {
        let (path, query) = match target.split_once('?') {
            Some((p, q)) => (p, q),
            None => (target, ""),
        };
        return if api_path_allowed(path) && is_safe_query(query) { Ok(ApiKind::Api) } else { Err("path_not_allowed".into()) };
    }
    let u: tauri::Url = target.parse().map_err(|_| "bad_target".to_string())?;
    if u.scheme() != "https" || u.username() != "" || u.password().is_some() || u.port().is_some() {
        return Err("bad_target".into());
    }
    match u.host_str() {
        Some("api-v2.soundcloud.com") => {
            if api_path_allowed(u.path()) && is_safe_query(u.query().unwrap_or("")) { Ok(ApiKind::Api) } else { Err("path_not_allowed".into()) }
        }
        Some("wave.sndcdn.com") => {
            let p = u.path().trim_start_matches('/');
            let ok = !p.is_empty() && p.len() <= 120 && p.ends_with(".json") && p.bytes().all(|b| b.is_ascii_alphanumeric() || b"_-.".contains(&b));
            if ok && u.query().is_none() { Ok(ApiKind::Wave) } else { Err("path_not_allowed".into()) }
        }
        _ => Err("host_not_allowed".into()),
    }
}

/// Builds the one line of JavaScript for a command of the app's window, or says why it is refused.
/// Names and argument shapes are fixed; strings and numbers are written with serde_json, so nothing
/// from the arguments can turn into code.
pub fn build_call(name: &str, args: &Value) -> Result<String, String> {
    let arr: &[Value] = match args {
        Value::Null => &[],
        Value::Array(a) => a,
        _ => return Err("bad_args".into()),
    };
    let lit = |v: &Value| serde_json::to_string(v).map_err(|e| e.to_string());
    match name {
        "command" => {
            let n = arr.first().and_then(Value::as_str).ok_or("bad_args")?;
            if !matches!(n, "play" | "pause" | "toggle" | "next" | "previous") {
                return Err("unknown_command".into());
            }
            Ok(format!("window.__cumulus && window.__cumulus.command({})", lit(&arr[0])?))
        }
        "resend" | "toggleLike" => {
            if !arr.is_empty() {
                return Err("bad_args".into());
            }
            Ok(format!("window.__cumulus && window.__cumulus.{name}()"))
        }
        "playUrl" => {
            let s = arr.first().and_then(Value::as_str).ok_or("bad_args")?;
            if s.len() > 600 {
                return Err("bad_url".into());
            }
            let u: tauri::Url = s.parse().map_err(|_| "bad_url".to_string())?;
            if !is_soundcloud(&u) {
                return Err("host_not_allowed".into());
            }
            Ok(format!("window.__cumulus && window.__cumulus.playUrl({})", lit(&arr[0])?))
        }
        "seekTo" => {
            let f = arr.first().and_then(Value::as_f64).ok_or("bad_args")?;
            if !f.is_finite() || !(0.0..=1.0).contains(&f) {
                return Err("bad_args".into());
            }
            Ok(format!("window.__cumulus && window.__cumulus.seekTo({f})"))
        }
        "apiGet" => {
            let id = arr.first().and_then(Value::as_str).ok_or("bad_args")?;
            let target = arr.get(1).and_then(Value::as_str).ok_or("bad_args")?;
            if arr.len() != 2 || id.is_empty() || id.len() > 40 || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-') {
                return Err("bad_args".into());
            }
            let kind = match classify_api_target(target)? {
                ApiKind::Api => "api",
                ApiKind::Wave => "wave",
            };
            Ok(format!("window.__sqFetch ? window.__sqFetch({}, {}, \"{kind}\") : 0", lit(&arr[0])?, lit(&arr[1])?))
        }
        // The own player's two writes (0.7.0): a played track and a like. Plain positive numbers only; the page side checks again.
        "apiWrite" => {
            let id = arr.first().and_then(Value::as_str).ok_or("bad_args")?;
            let op = arr.get(1).and_then(Value::as_str).ok_or("bad_args")?;
            if id.is_empty() || id.len() > 40 || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-') {
                return Err("bad_args".into());
            }
            let num = |i: usize| -> Result<u64, String> {
                match arr.get(i).and_then(Value::as_u64) {
                    Some(n) if (1..=999_999_999_999_999).contains(&n) => Ok(n),
                    _ => Err("bad_args".into()),
                }
            };
            match op {
                "play" if arr.len() == 3 => {
                    let track = num(2)?;
                    Ok(format!("window.__sqWrite ? window.__sqWrite({}, \"play\", {track}, 0, false) : 0", lit(&arr[0])?))
                }
                "like" if arr.len() == 5 => {
                    let (user, track) = (num(2)?, num(3)?);
                    let on = arr.get(4).and_then(Value::as_bool).ok_or("bad_args")?;
                    Ok(format!("window.__sqWrite ? window.__sqWrite({}, \"like\", {user}, {track}, {on}) : 0", lit(&arr[0])?))
                }
                _ => Err("bad_args".into()),
            }
        }
        "setShuffle" => {
            let b = arr.first().and_then(Value::as_bool).ok_or("bad_args")?;
            Ok(format!("window.__cumulus && window.__cumulus.setShuffle({b})"))
        }
        "setVolume" => {
            let v = arr.first().and_then(Value::as_f64).ok_or("bad_args")?;
            let m = arr.get(1).and_then(Value::as_bool).ok_or("bad_args")?;
            if !v.is_finite() || !(0.0..=1.0).contains(&v) {
                return Err("bad_args".into());
            }
            Ok(format!("window.__sqSetVolume && window.__sqSetVolume({v}, {m})"))
        }
        _ => Err("unknown_call".into()),
    }
}

/// Reads a click request out of a page message: `{playClick:[x,y]}` or `{actionClick:[x,y]}`.
pub fn click_request(payload: &Value) -> Option<(ClickKind, f64, f64)> {
    for (key, kind) in [("playClick", ClickKind::Play), ("actionClick", ClickKind::Action)] {
        if let Some(a) = payload.get(key).and_then(Value::as_array) {
            let x = a.first().and_then(Value::as_f64)?;
            let y = a.get(1).and_then(Value::as_f64)?;
            if x.is_finite() && y.is_finite() && (0.0..=4000.0).contains(&x) && (0.0..=4000.0).contains(&y) {
                return Some((kind, x, y));
            }
            return None;
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn clicks_need_a_fresh_grant() {
        let t0 = Instant::now();
        let mut g = ClickGrants::default();
        assert!(!g.take(ClickKind::Action, t0), "no grant, no click");
        g.grant(ClickKind::Action, t0);
        assert!(g.take(ClickKind::Action, t0 + Duration::from_millis(500)));
        assert!(g.take(ClickKind::Action, t0 + Duration::from_millis(900)));
        assert!(!g.take(ClickKind::Action, t0 + Duration::from_millis(1000)), "only 2 clicks per grant");
        g.grant(ClickKind::Action, t0);
        assert!(!g.take(ClickKind::Action, t0 + Duration::from_millis(1600)), "expired");
    }

    #[test]
    fn play_and_action_grants_are_separate() {
        let t0 = Instant::now();
        let mut g = ClickGrants::default();
        g.grant(ClickKind::Play, t0);
        assert!(!g.take(ClickKind::Action, t0));
        assert!(g.take(ClickKind::Play, t0 + Duration::from_secs(10)));
        assert!(!g.take(ClickKind::Play, t0 + Duration::from_secs(31)), "play window is 30 s");
    }

    #[test]
    fn a_new_grant_after_the_old_one_ran_out() {
        // The retry gives a fresh grant: the old one is long gone, the new one works again.
        let t0 = Instant::now();
        let mut g = ClickGrants::default();
        g.grant(ClickKind::Play, t0);
        assert!(!g.take(ClickKind::Play, t0 + Duration::from_secs(31)));
        let t1 = t0 + Duration::from_secs(40);
        g.grant(ClickKind::Play, t1);
        for i in 0..4 {
            assert!(g.take(ClickKind::Play, t1 + Duration::from_secs(i)), "click {i} of 4");
        }
        assert!(!g.take(ClickKind::Play, t1 + Duration::from_secs(5)), "only 4 play clicks per grant");
    }

    #[test]
    fn pending_play_waits_for_the_page() {
        let t0 = Instant::now();
        let mut p = PendingPlay::default();
        assert!(p.take(None, t0).is_none(), "nothing waiting");
        let id = p.set("a()".into(), t0);
        assert!(p.waiting());
        assert_eq!(p.take(None, t0 + Duration::from_secs(3)).as_deref(), Some("a()"));
        assert!(!p.waiting());
        assert!(p.take(None, t0 + Duration::from_secs(4)).is_none(), "taken once");
        let _ = id;
    }

    #[test]
    fn pending_play_expires_and_a_late_timer_cannot_run_a_newer_request() {
        let t0 = Instant::now();
        let mut p = PendingPlay::default();
        let old = p.set("old()".into(), t0);
        let new = p.set("new()".into(), t0 + Duration::from_secs(5));
        assert_ne!(old, new);
        assert!(p.take(Some(old), t0 + Duration::from_secs(8)).is_none(), "the timer of the older request does nothing");
        assert!(p.waiting(), "the newer request is still waiting");
        assert_eq!(p.take(Some(new), t0 + Duration::from_secs(20)).as_deref(), Some("new()"));
        let id = p.set("x()".into(), t0);
        assert!(p.take(Some(id), t0 + Duration::from_secs(41)).is_none(), "expired after 40 s");
        assert!(!p.waiting(), "an expired request is dropped");
    }

    #[test]
    fn reload_play_is_a_play_url_with_checked_arguments() {
        assert_eq!(split_reload("reloadPlay"), (true, "playUrl"));
        assert_eq!(split_reload("playUrl"), (false, "playUrl"));
        assert_eq!(split_reload("command"), (false, "command"));
        // the arguments are checked as for playUrl
        let (_, n) = split_reload("reloadPlay");
        assert!(build_call(n, &json!(["https://soundcloud.com/a/b"])).is_ok());
        assert!(build_call(n, &json!(["https://evil.example/a/b"])).is_err());
        assert_eq!(click_kind_of(n), Some(ClickKind::Play), "a retried start gets a play grant too");
    }

    #[test]
    fn click_kinds_of_commands() {
        assert_eq!(click_kind_of("playUrl"), Some(ClickKind::Play));
        assert_eq!(click_kind_of("seekTo"), Some(ClickKind::Action));
        assert_eq!(click_kind_of("toggleLike"), Some(ClickKind::Action));
        assert_eq!(click_kind_of("setShuffle"), Some(ClickKind::Action));
        assert_eq!(click_kind_of("command"), None);
        assert_eq!(click_kind_of("setVolume"), None);
    }

    #[test]
    fn builds_known_calls() {
        assert_eq!(build_call("command", &json!(["toggle"])).unwrap(), "window.__cumulus && window.__cumulus.command(\"toggle\")");
        assert_eq!(build_call("seekTo", &json!([0.25])).unwrap(), "window.__cumulus && window.__cumulus.seekTo(0.25)");
        assert_eq!(build_call("setShuffle", &json!([false])).unwrap(), "window.__cumulus && window.__cumulus.setShuffle(false)");
        assert_eq!(build_call("toggleLike", &Value::Null).unwrap(), "window.__cumulus && window.__cumulus.toggleLike()");
        assert_eq!(build_call("setVolume", &json!([0.5, true])).unwrap(), "window.__sqSetVolume && window.__sqSetVolume(0.5, true)");
        let url = "https://soundcloud.com/a/b?in=a/sets/c#sq-row=/a/b";
        let js = build_call("playUrl", &json!([url])).unwrap();
        assert!(js.starts_with("window.__cumulus && window.__cumulus.playUrl(\"https://soundcloud.com/a/b"));
    }

    #[test]
    fn refuses_everything_else() {
        assert!(build_call("eval", &json!(["alert(1)"])).is_err());
        assert!(build_call("command", &json!(["alert(1)"])).is_err());
        assert!(build_call("command", &json!([5])).is_err());
        assert!(build_call("seekTo", &json!([1.5])).is_err());
        assert!(build_call("seekTo", &json!([-0.1])).is_err());
        assert!(build_call("seekTo", &json!(["0.5"])).is_err());
        assert!(build_call("setVolume", &json!([0.5])).is_err());
        assert!(build_call("setVolume", &json!([2.0, false])).is_err());
        assert!(build_call("playUrl", &json!(["https://evil.example/soundcloud.com"])).is_err());
        assert!(build_call("playUrl", &json!(["http://soundcloud.com/a/b"])).is_err());
        assert!(build_call("playUrl", &json!(["https://soundcloud.com.evil.example/a"])).is_err());
        assert!(build_call("playUrl", &json!(["javascript:alert(1)"])).is_err());
        assert!(build_call("resend", &json!([1])).is_err());
        assert!(build_call("toggleLike", &json!({"a": 1})).is_err());
    }

    #[test]
    fn quotes_in_arguments_stay_data() {
        let url = "https://soundcloud.com/a\"+alert(1)+\"/b";
        let js = build_call("playUrl", &json!([url])).unwrap();
        assert!(js.contains("\\\"+alert(1)+\\\""), "the quote is escaped: {js}");
    }

    #[test]
    fn api_targets() {
        use ApiKind::*;
        for (t, k) in [
            ("/me", Api), ("/me/library/all?limit=50&linked_partitioning=1", Api), ("/users/123/track_likes?limit=50", Api),
            ("/users/123/followings", Api), ("/users/123/tracks?limit=5&offset=0", Api), ("/users/123", Api),
            ("/tracks?ids=1%2C2%2C3", Api), ("/playlists/77", Api), ("/system-playlists/soundcloud%3Asystem-playlists%3Atrending-music%3Aall-music", Api),
            ("/search/tracks?q=abc&limit=30", Api), ("/mixed-selections?limit=10", Api), ("/me/artist-shortcuts?limit=50", Api),
            ("https://api-v2.soundcloud.com/users/5/track_likes?limit=50&offset=abc", Api),
            ("https://wave.sndcdn.com/AbC_12-x.json", Wave),
            // the exact shapes the app sends (W3): search with an encoded query, a mix by urn, ids in batches
            ("/search/tracks?q=a%26b%3Dc%20d%23e&limit=30&offset=0&linked_partitioning=1", Api),
            ("/search/users?q=%D0%BF%D1%80%D0%B8%D0%B2%D0%B5%D1%82&limit=30&offset=0&linked_partitioning=1", Api),
            ("/system-playlists/soundcloud%3Asystem-playlists%3Apersonalized-tracks%3A1", Api),
            ("/tracks?ids=1%2C2%2C3", Api), ("/users/71/tracks?limit=1&offset=0&linked_partitioning=1", Api),
            ("/mixed-selections?limit=10&linked_partitioning=1", Api),
            // the app's own player: a track, its related tracks, the address of a stream (the way SoundCloud writes it)
            ("/tracks/123456", Api), ("/tracks/123456/related?limit=20&linked_partitioning=1", Api),
            ("https://api-v2.soundcloud.com/media/soundcloud:tracks:123456/0a1b2c3d-4e5f-6789-abcd-ef0123456789/stream/hls?track_authorization=abc.def-ghi_jkl", Api),
            ("https://api-v2.soundcloud.com/media/soundcloud%3Atracks%3A123456/abc-1/stream/progressive", Api),
        ] {
            assert_eq!(classify_api_target(t), Ok(k), "{t}");
        }
        for t in [
            "", "me", "/", "/me/delete", "/me/", "/users/abc", "/users/1/likes", "/users/1/track_likes/extra", "/oauth/token",
            "/me?x=a b", "/me?x=#y", "/playlists/1;rm", "/system-playlists/a/b", "/search/everything?q=x",
            "https://evil.example/me", "https://api-v2.soundcloud.com.evil.example/me", "http://api-v2.soundcloud.com/me",
            "https://user@api-v2.soundcloud.com/me", "https://api-v2.soundcloud.com:444/me", "https://api-v2.soundcloud.com/oauth/token",
            "https://wave.sndcdn.com/a.json?x=1", "https://wave.sndcdn.com/a/b.json", "https://wave.sndcdn.com/a.png",
            "https://i1.sndcdn.com/a.json", "javascript:alert(1)", "//evil.example/x",
            "/tracks/abc", "/tracks/1/related/x", "/tracks/1/comments", "/tracks/1/", "/media", "/media/x/y/stream/hls",
            "/media/soundcloud:tracks:1/u/stream/dash", "/media/soundcloud:users:1/u/stream/hls", "/media/soundcloud:tracks:abc/u/stream/hls",
            "/media/soundcloud:tracks:1/u.v/stream/hls", "/media/soundcloud:tracks:1//stream/hls", "/media/soundcloud:tracks:1/u/stream/hls/x",
            "/media/soundcloud:tracks:1/u/download/hls",
        ] {
            assert!(classify_api_target(t).is_err(), "{t} must be refused");
        }
    }

    #[test]
    fn api_get_calls() {
        let js = build_call("apiGet", &json!(["r1_a", "/me"])).unwrap();
        assert_eq!(js, "window.__sqFetch ? window.__sqFetch(\"r1_a\", \"/me\", \"api\") : 0");
        assert!(build_call("apiGet", &json!(["w-2", "https://wave.sndcdn.com/x.json"])).unwrap().contains("\"wave\""));
        assert!(build_call("apiGet", &json!(["bad id", "/me"])).is_err());
        assert!(build_call("apiGet", &json!(["", "/me"])).is_err());
        assert!(build_call("apiGet", &json!(["a\"+alert(1)+\"", "/me"])).is_err());
        assert!(build_call("apiGet", &json!(["x", "/oauth/token"])).is_err());
        assert!(build_call("apiGet", &json!(["x"])).is_err());
        assert!(build_call("apiGet", &json!(["x", "/me", "extra"])).is_err());
        assert!(build_call("apiGet", &json!([1, "/me"])).is_err());
    }

    #[test]
    fn api_write_calls() {
        assert_eq!(build_call("apiWrite", &json!(["w1_a", "play", 123])).unwrap(), "window.__sqWrite ? window.__sqWrite(\"w1_a\", \"play\", 123, 0, false) : 0");
        assert_eq!(build_call("apiWrite", &json!(["w2", "like", 5, 123, true])).unwrap(), "window.__sqWrite ? window.__sqWrite(\"w2\", \"like\", 5, 123, true) : 0");
        assert!(build_call("apiWrite", &json!(["w2", "like", 5, 123, false])).unwrap().ends_with("false) : 0"));
        for bad in [
            json!(["w", "delete", 1]), json!(["w", "play"]), json!(["w", "play", 0]), json!(["w", "play", -1]), json!(["w", "play", 1.5]),
            json!(["w", "play", "12"]), json!(["w", "play", 1, 2]), json!(["w", "play", 1000000000000000u64]),
            json!(["w", "like", 5, 123]), json!(["w", "like", 5, 123, "true"]), json!(["w", "like", 0, 123, true]),
            json!(["w", "like", 5, 0, true]), json!(["w", "like", 5, 123, true, 1]),
            json!(["bad id", "play", 1]), json!(["", "play", 1]), json!([1, "play", 1]), json!(["a\"+alert(1)+\"", "play", 1]),
        ] {
            assert!(build_call("apiWrite", &bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn reads_click_requests() {
        assert_eq!(click_request(&json!({"playClick": [10.5, 20.0]})), Some((ClickKind::Play, 10.5, 20.0)));
        assert_eq!(click_request(&json!({"actionClick": [1, 2]})), Some((ClickKind::Action, 1.0, 2.0)));
        assert_eq!(click_request(&json!({"playClick": [-1, 2]})), None);
        assert_eq!(click_request(&json!({"playClick": [99999, 2]})), None);
        assert_eq!(click_request(&json!({"playClick": "x"})), None);
        assert_eq!(click_request(&json!({"title": "t"})), None);
    }
}

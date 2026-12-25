//! Pure rules (no window, no WebView2), so they can be tested on any machine: which calls the app's own window may make on
//! the site, with checked arguments. Since 0.8.0 the site never plays music (the app's own player does): it may only be told to
//! pause and to keep its sound at zero, be asked for its state, and serve the app's API reads and writes. It can no longer be
//! told to start, seek, like or shuffle, and it may not ask for real mouse clicks.

use serde_json::Value;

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

/// The site's own limits for a playlist (its public code, 2026-12-25).
const MAX_PLAYLIST_TRACKS: usize = 500;
const MAX_PLAYLIST_TITLE: usize = 255;
/// The largest number the app sends as an id.
const MAX_ID: u64 = 999_999_999_999_999;

/// Track numbers written out again as "[1,2,3]": positive, each once, no more than a playlist can hold.
fn track_list(v: &Value) -> Option<String> {
    let list = v.as_array()?;
    if list.len() > MAX_PLAYLIST_TRACKS {
        return None;
    }
    let ids: Vec<u64> = list.iter().map(|x| x.as_u64().filter(|n| (1..=MAX_ID).contains(n))).collect::<Option<_>>()?;
    let once: std::collections::HashSet<u64> = ids.iter().copied().collect();
    if once.len() != ids.len() {
        return None;
    }
    Some(format!("[{}]", ids.iter().map(u64::to_string).collect::<Vec<_>>().join(",")))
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
        // The site never plays: "pause" is the only command left (used when someone pressed Play in the site window).
        "command" => {
            let n = arr.first().and_then(Value::as_str).ok_or("bad_args")?;
            if n != "pause" || arr.len() != 1 {
                return Err("unknown_command".into());
            }
            Ok("window.__cumulus && window.__cumulus.command(\"pause\")".into())
        }
        "resend" => {
            if !arr.is_empty() {
                return Err("bad_args".into());
            }
            Ok("window.__cumulus && window.__cumulus.resend()".into())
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
        // The writes to the account: a played track and a like (0.7.0), a new playlist and the tracks of an own one (0.14.0).
        // Plain positive numbers, a title and yes/no only; the page side checks again.
        "apiWrite" => {
            let id = arr.first().and_then(Value::as_str).ok_or("bad_args")?;
            let op = arr.get(1).and_then(Value::as_str).ok_or("bad_args")?;
            if id.is_empty() || id.len() > 40 || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-') {
                return Err("bad_args".into());
            }
            let num = |i: usize| -> Result<u64, String> {
                match arr.get(i).and_then(Value::as_u64) {
                    Some(n) if (1..=MAX_ID).contains(&n) => Ok(n),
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
                "newPlaylist" if arr.len() == 5 => {
                    let title = arr.get(2).and_then(Value::as_str).ok_or("bad_args")?;
                    if title.trim().is_empty() || title.encode_utf16().count() > MAX_PLAYLIST_TITLE || title.chars().any(char::is_control) {
                        return Err("bad_title".into());
                    }
                    let private = arr.get(3).and_then(Value::as_bool).ok_or("bad_args")?;
                    let tracks = track_list(&arr[4]).ok_or("bad_args")?;
                    Ok(format!("window.__sqWrite ? window.__sqWrite({}, \"newPlaylist\", {}, {tracks}, {private}) : 0", lit(&arr[0])?, lit(&arr[2])?))
                }
                "setTracks" if arr.len() == 4 => {
                    let playlist = num(2)?;
                    let tracks = track_list(&arr[3]).filter(|t| t != "[]").ok_or("bad_args")?;
                    Ok(format!("window.__sqWrite ? window.__sqWrite({}, \"setTracks\", {playlist}, {tracks}, false) : 0", lit(&arr[0])?))
                }
                _ => Err("bad_args".into()),
            }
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

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn builds_known_calls() {
        assert_eq!(build_call("command", &json!(["pause"])).unwrap(), "window.__cumulus && window.__cumulus.command(\"pause\")");
        assert_eq!(build_call("resend", &Value::Null).unwrap(), "window.__cumulus && window.__cumulus.resend()");
        assert_eq!(build_call("setVolume", &json!([0.5, true])).unwrap(), "window.__sqSetVolume && window.__sqSetVolume(0.5, true)");
        assert_eq!(build_call("setVolume", &json!([0, true])).unwrap(), "window.__sqSetVolume && window.__sqSetVolume(0, true)");
    }

    #[test]
    fn the_site_can_no_longer_be_told_to_play() {
        // 0.8.0: the app's own player plays everything; the site may only be paused
        for c in ["play", "toggle", "next", "previous"] {
            assert!(build_call("command", &json!([c])).is_err(), "{c}");
        }
        assert!(build_call("command", &json!(["pause", "x"])).is_err());
        assert!(build_call("playUrl", &json!(["https://soundcloud.com/a/b"])).is_err());
        assert!(build_call("reloadPlay", &json!(["https://soundcloud.com/a/b"])).is_err());
        assert!(build_call("seekTo", &json!([0.5])).is_err());
        assert!(build_call("toggleLike", &Value::Null).is_err());
        assert!(build_call("setShuffle", &json!([true])).is_err());
    }

    #[test]
    fn refuses_everything_else() {
        assert!(build_call("eval", &json!(["alert(1)"])).is_err());
        assert!(build_call("command", &json!(["alert(1)"])).is_err());
        assert!(build_call("command", &json!([5])).is_err());
        assert!(build_call("setVolume", &json!([0.5])).is_err());
        assert!(build_call("setVolume", &json!([2.0, false])).is_err());
        assert!(build_call("resend", &json!([1])).is_err());
    }

    #[test]
    fn quotes_in_arguments_stay_data() {
        let js = build_call("apiGet", &json!(["r1", "/search/tracks?q=a\"+alert(1)+\""])).unwrap();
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
    fn playlist_write_calls() {
        assert_eq!(build_call("apiWrite", &json!(["w1", "newPlaylist", "Ночь \"1\"", true, [3, 1]])).unwrap(),
            "window.__sqWrite ? window.__sqWrite(\"w1\", \"newPlaylist\", \"Ночь \\\"1\\\"\", [3,1], true) : 0");
        assert!(build_call("apiWrite", &json!(["w1", "newPlaylist", "a", false, []])).unwrap().ends_with("\"a\", [], false) : 0"));
        assert_eq!(build_call("apiWrite", &json!(["w2", "setTracks", 44, [3, 1, 2]])).unwrap(), "window.__sqWrite ? window.__sqWrite(\"w2\", \"setTracks\", 44, [3,1,2], false) : 0");
        let full: Vec<u64> = (1..=500).collect();
        assert!(build_call("apiWrite", &json!(["w", "setTracks", 44, full])).is_ok());
        assert!(build_call("apiWrite", &json!(["w", "newPlaylist", "я".repeat(255), true, []])).is_ok());
        let more: Vec<u64> = (1..=501).collect();
        for bad in [
            json!(["w", "setTracks", 44, []]), json!(["w", "setTracks", 0, [1]]), json!(["w", "setTracks", "44/../me", [1]]), json!(["w", "setTracks", 44, more]),
            json!(["w", "setTracks", 44, [1, 1]]), json!(["w", "setTracks", 44, [1, "2"]]), json!(["w", "setTracks", 44, [1.5]]), json!(["w", "setTracks", 44, [0]]),
            json!(["w", "setTracks", 44, 1]), json!(["w", "setTracks", 44]), json!(["w", "setTracks", 44, [1], 2]), json!(["w", "setTracks", 44, null]),
            json!(["w", "newPlaylist", "", true, []]), json!(["w", "newPlaylist", "  ", true, []]), json!(["w", "newPlaylist", "a\nb", true, []]),
            json!(["w", "newPlaylist", "я".repeat(256), true, []]), json!(["w", "newPlaylist", 5, true, []]), json!(["w", "newPlaylist", "a", "true", []]),
            json!(["w", "newPlaylist", "a", true]), json!(["w", "newPlaylist", "a", true, [1, 1]]), json!(["w", "newPlaylist", "a", true, "x"]),
            json!(["w", "deletePlaylist", 44]), json!(["bad id", "setTracks", 44, [1]]),
        ] {
            assert!(build_call("apiWrite", &bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn playlist_reads() {
        assert_eq!(classify_api_target("/playlists/77?representation=full"), Ok(ApiKind::Api));
    }
}

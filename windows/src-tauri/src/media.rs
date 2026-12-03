//! Windows' system media panel (SMTC: the volume flyout, the lock screen, the media keys).
//! The app's own window tells what is playing (`media_update`, only title, artist, cover, time and
//! play state); the panel's buttons come back as the same player commands the tray uses (rules.rs).

use serde::Deserialize;

/// What the interface reports about the current track.
#[derive(Debug, Clone, Deserialize, PartialEq, Default)]
#[serde(default)]
pub struct MediaInfo {
    pub title: String,
    pub artist: String,
    pub cover: String,
    pub duration: f64,
    pub position: f64,
    pub playing: bool,
}

/// The same, trimmed and checked before it reaches Windows.
#[derive(Debug, Clone, PartialEq)]
pub struct Clean {
    pub title: String,
    pub artist: String,
    pub cover: Option<String>,
    pub duration: f64,
    pub position: f64,
    pub playing: bool,
    pub has_track: bool,
}

fn clip(s: &str, max: usize) -> String {
    s.chars().filter(|c| !c.is_control()).take(max).collect::<String>().trim().to_string()
}

/// Windows fetches the cover itself, so only SoundCloud's own picture hosts over https are allowed.
pub fn cover_ok(url: &str) -> bool {
    if url.len() > 400 { return false; }
    let Ok(u) = url.parse::<tauri::Url>() else { return false };
    let host = u.host_str().unwrap_or("");
    u.scheme() == "https" && (host == "sndcdn.com" || host.ends_with(".sndcdn.com") || host == "soundcloud.com" || host.ends_with(".soundcloud.com"))
}

pub fn clean(i: &MediaInfo) -> Clean {
    let finite = |x: f64| if x.is_finite() && x > 0.0 { x.min(86_400.0) } else { 0.0 };
    let duration = finite(i.duration);
    let position = finite(i.position).min(if duration > 0.0 { duration } else { f64::MAX });
    let title = clip(&i.title, 300);
    Clean {
        has_track: !title.is_empty(),
        title,
        artist: clip(&i.artist, 300),
        cover: if cover_ok(&i.cover) { Some(i.cover.clone()) } else { None },
        duration, position, playing: i.playing,
    }
}

/// The panel's buttons that the app answers.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Key { Play, Pause, Toggle, Next, Previous }

pub fn key_command(k: Key) -> &'static str {
    match k { Key::Play => "play", Key::Pause => "pause", Key::Toggle => "toggle", Key::Next => "next", Key::Previous => "previous" }
}

#[cfg(windows)]
mod imp {
    use super::*;
    use souvlaki::{MediaControlEvent, MediaControls, MediaMetadata, MediaPlayback, MediaPosition, PlatformConfig};
    use std::sync::Mutex;
    use std::time::Duration;
    use tauri::{AppHandle, Manager};

    pub struct Media(pub Mutex<Option<SendControls>>);
    /// SMTC objects are agile WinRT objects; they are only touched under the mutex.
    pub struct SendControls(pub MediaControls);
    unsafe impl Send for SendControls {}

    impl Default for Media { fn default() -> Self { Media(Mutex::new(None)) } }

    pub fn start(app: &AppHandle) {
        let Some(w) = app.get_webview_window("main") else { return };
        let Ok(hwnd) = w.hwnd() else { return };
        let mut c = match MediaControls::new(PlatformConfig { dbus_name: "soundquar", display_name: "SoundQuar", hwnd: Some(hwnd.0 as *mut std::ffi::c_void) }) {
            Ok(c) => c,
            Err(_) => return,                       // no system panel: the app works without it
        };
        let handle = app.clone();
        let attached = c.attach(move |e| {
            let key = match e {
                MediaControlEvent::Play => Key::Play,
                MediaControlEvent::Pause => Key::Pause,
                MediaControlEvent::Toggle => Key::Toggle,
                MediaControlEvent::Next => Key::Next,
                MediaControlEvent::Previous => Key::Previous,
                _ => return,
            };
            crate::tray::run_command(&handle, key_command(key));
        });
        if attached.is_err() { return; }
        if let Some(m) = app.try_state::<Media>() {
            if let Ok(mut g) = m.0.lock() { *g = Some(SendControls(c)); }
        }
    }

    pub fn update(app: &AppHandle, info: &MediaInfo) {
        let Some(m) = app.try_state::<Media>() else { return };
        let Ok(mut g) = m.0.lock() else { return };
        let Some(SendControls(c)) = g.as_mut() else { return };
        let i = clean(info);
        if !i.has_track {
            let _ = c.set_playback(MediaPlayback::Stopped);
            return;
        }
        let _ = c.set_metadata(MediaMetadata {
            title: Some(&i.title),
            artist: if i.artist.is_empty() { None } else { Some(&i.artist) },
            album: None,
            cover_url: i.cover.as_deref(),
            duration: if i.duration > 0.0 { Some(Duration::from_secs_f64(i.duration)) } else { None },
        });
        let progress = Some(MediaPosition(Duration::from_secs_f64(i.position)));
        let _ = c.set_playback(if i.playing { MediaPlayback::Playing { progress } } else { MediaPlayback::Paused { progress } });
    }
}

#[cfg(windows)]
pub use imp::{start, update, Media};

#[cfg(not(windows))]
#[derive(Default)]
pub struct Media;
#[cfg(not(windows))]
pub fn start(_app: &tauri::AppHandle) {}
#[cfg(not(windows))]
pub fn update(_app: &tauri::AppHandle, _info: &MediaInfo) {}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::rules::build_call;
    use serde_json::json;

    fn info(title: &str) -> MediaInfo {
        MediaInfo { title: title.into(), artist: "Art".into(), cover: "https://i1.sndcdn.com/artworks-x-t500x500.jpg".into(), duration: 200.0, position: 50.0, playing: true }
    }
    #[test]
    fn a_normal_track_passes_unchanged() {
        let c = clean(&info("Song"));
        assert!(c.has_track && c.playing);
        assert_eq!((c.title.as_str(), c.artist.as_str(), c.duration, c.position), ("Song", "Art", 200.0, 50.0));
        assert!(c.cover.is_some());
    }
    #[test]
    fn nothing_playing_means_no_track() {
        assert!(!clean(&MediaInfo::default()).has_track);
        assert!(!clean(&info("  \n ")).has_track);
    }
    #[test]
    fn covers_only_from_soundcloud_hosts_over_https() {
        assert!(cover_ok("https://i1.sndcdn.com/a.jpg"));
        assert!(cover_ok("https://a.soundcloud.com/a.jpg"));
        assert!(!cover_ok("http://i1.sndcdn.com/a.jpg"));
        assert!(!cover_ok("https://evil.example/a.jpg"));
        assert!(!cover_ok("https://sndcdn.com.evil.example/a.jpg"));
        assert!(!cover_ok("file:///C:/secret.png"));
        assert!(!cover_ok(""));
        assert!(clean(&MediaInfo { cover: "https://evil.example/a.jpg".into(), ..info("S") }).cover.is_none());
    }
    #[test]
    fn odd_numbers_and_long_text_are_trimmed() {
        let c = clean(&MediaInfo { duration: f64::NAN, position: -5.0, title: "x".repeat(1000), artist: "a\u{0}b".into(), ..info("S") });
        assert_eq!((c.duration, c.position), (0.0, 0.0));
        assert_eq!(c.title.chars().count(), 300);
        assert_eq!(c.artist, "ab");
        let d = clean(&MediaInfo { duration: 100.0, position: 500.0, ..info("S") });
        assert_eq!(d.position, 100.0);
    }
    #[test]
    fn every_panel_button_becomes_a_command_the_checked_list_accepts() {
        for k in [Key::Play, Key::Pause, Key::Toggle, Key::Next, Key::Previous] {
            assert!(build_call("command", &json!([key_command(k)])).is_ok(), "{k:?}");
        }
    }
    #[test]
    fn the_interface_message_parses_with_missing_fields() {
        let i: MediaInfo = serde_json::from_value(json!({ "title": "T", "playing": true })).unwrap();
        assert_eq!((i.title.as_str(), i.playing, i.duration), ("T", true, 0.0));
    }
}

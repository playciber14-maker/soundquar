//! The app's own player (beta): thin Tauri commands around the `native-engine` crate. The stream address always comes from
//! the app's window (it asks the site's API through the page); this side only plays it. No token ever reaches Rust.
use native_engine::duo::Duo;
use native_engine::engine::{Event, Status};
use native_engine::eq::Setting;
use native_engine::fetch::HttpFetcher;
use native_engine::retry::RetryPolicy;
use native_engine::sink::{CpalSink, Sink};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, Emitter, State};

#[derive(Default)]
pub struct NativeEngine(Mutex<Option<Duo>>);

/// Only addresses of SoundCloud's own stream hosts, over https.
pub fn stream_url_ok(s: &str) -> bool {
    if s.len() > 2000 || s.chars().any(|c| c.is_control() || c == ' ') {
        return false;
    }
    let Ok(u) = s.parse::<tauri::Url>() else { return false };
    if u.scheme() != "https" || u.username() != "" || u.password().is_some() || u.port().is_some() {
        return false;
    }
    match u.host_str() {
        Some(h) => ["soundcloud.cloud", "sndcdn.com", "soundcloud.com"].iter().any(|d| h == *d || h.ends_with(&format!(".{d}"))),
        None => false,
    }
}

pub fn status_name(s: Status) -> &'static str {
    match s {
        Status::Idle => "idle",
        Status::Loading => "loading",
        Status::Playing => "playing",
        Status::Paused => "paused",
        Status::Buffering => "buffering",
        Status::Ended => "ended",
        Status::Failed => "failed",
    }
}

pub fn event_json(e: &Event) -> Value {
    json!({
        "status": status_name(e.status),
        "position": e.position,
        "duration": e.duration,
        "error": e.error.as_ref().map(|x| json!({ "message": x.message, "permanent": x.permanent })),
    })
}

/// One `Duo` (two engines behind one: the second one only exists once a crossfade needs it), made on first use.
fn with_engine<R>(app: &AppHandle, state: &NativeEngine, f: impl FnOnce(&mut Duo) -> Result<R, String>) -> Result<R, String> {
    let mut g = state.0.lock().map_err(|_| "engine_locked".to_string())?;
    if g.is_none() {
        let policy = RetryPolicy::default();
        let handle = app.clone();
        let make_sink: native_engine::duo::SinkFactory = Box::new(|| CpalSink::open().map(|s| Box::new(s) as Box<dyn Sink>).map_err(|e| format!("no_sound_device: {e}")));
        let duo = Duo::new(Arc::new(HttpFetcher::through(&policy, crate::access::port(app))), policy, make_sink, move |e| {
            let _ = handle.emit_to("main", "engine-event", event_json(&e));
        });
        *g = Some(duo);
    }
    f(g.as_mut().expect("just made"))
}

#[tauri::command]
pub fn engine_load(app: AppHandle, state: State<'_, NativeEngine>, url: String, start_at: f64, autoplay: bool) -> Result<(), String> {
    if !stream_url_ok(&url) {
        return Err("host_not_allowed".into());
    }
    if !start_at.is_finite() || !(0.0..=86_400.0).contains(&start_at) {
        return Err("bad_args".into());
    }
    with_engine(&app, &state, |e| e.load(&url, start_at, autoplay))
}

/// The next track starts under the end of the current one (a crossfade of `seconds`). An error means the current track is untouched.
#[tauri::command]
pub fn engine_crossfade(app: AppHandle, state: State<'_, NativeEngine>, url: String, seconds: f64) -> Result<(), String> {
    if !stream_url_ok(&url) {
        return Err("host_not_allowed".into());
    }
    if !seconds.is_finite() || !(0.5..=12.0).contains(&seconds) {
        return Err("bad_args".into());
    }
    with_engine(&app, &state, |e| e.crossfade(&url, seconds))
}

/// The next track of a crossfade is not wanted after all. False: it is already heard, nothing changes.
#[tauri::command]
pub fn engine_stay(app: AppHandle, state: State<'_, NativeEngine>) -> Result<bool, String> {
    with_engine(&app, &state, |e| Ok(e.stay()))
}

#[tauri::command]
pub fn engine_play(app: AppHandle, state: State<'_, NativeEngine>) -> Result<(), String> {
    with_engine(&app, &state, |e| { e.play(); Ok(()) })
}

#[tauri::command]
pub fn engine_pause(app: AppHandle, state: State<'_, NativeEngine>) -> Result<(), String> {
    with_engine(&app, &state, |e| { e.pause(); Ok(()) })
}

#[tauri::command]
pub fn engine_seek(app: AppHandle, state: State<'_, NativeEngine>, seconds: f64) -> Result<(), String> {
    if !seconds.is_finite() || !(0.0..=86_400.0).contains(&seconds) {
        return Err("bad_args".into());
    }
    with_engine(&app, &state, |e| { e.seek(seconds); Ok(()) })
}

#[tauri::command]
pub fn engine_volume(app: AppHandle, state: State<'_, NativeEngine>, volume: f64) -> Result<(), String> {
    if !volume.is_finite() || !(0.0..=1.0).contains(&volume) {
        return Err("bad_args".into());
    }
    with_engine(&app, &state, |e| { e.set_volume(volume as f32); Ok(()) })
}

/// The equalizer: ten sliders in dB, or none while it is off.
#[tauri::command]
pub fn engine_equalizer(app: AppHandle, state: State<'_, NativeEngine>, gains: Option<Vec<f64>>) -> Result<(), String> {
    let s = Setting::of(gains.as_deref()).ok_or("bad_args")?;
    with_engine(&app, &state, |e| { e.set_equalizer(s); Ok(()) })
}

#[tauri::command]
pub fn engine_stop(state: State<'_, NativeEngine>) {
    stop_all(&state);
}

/// Stops both players (the interface's Stop, and before the app quits for an update installer, updater.rs).
pub fn stop_all(engine: &NativeEngine) {
    if let Ok(g) = engine.0.lock() {
        if let Some(e) = g.as_ref() {
            e.stop();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use native_engine::engine::ErrorInfo;

    #[test]
    fn only_soundcloud_stream_hosts_over_https() {
        for ok in [
            "https://playback.media-streaming.soundcloud.cloud/abc/aac_160k/x/playlist.m3u8?sig=1",
            "https://cf-hls-media.sndcdn.com/media/1/2/3.m3u8",
            "https://soundcloud.com/x.m3u8",
        ] {
            assert!(stream_url_ok(ok), "{ok}");
        }
        for bad in [
            "http://playback.media-streaming.soundcloud.cloud/a.m3u8",
            "https://evil.example/a.m3u8",
            "https://soundcloud.com.evil.example/a.m3u8",
            "https://notsoundcloud.com/a.m3u8",
            "https://user:pw@soundcloud.com/a.m3u8",
            "https://soundcloud.com:8443/a.m3u8",
            "file:///etc/passwd",
            "https://soundcloud.com/a b",
            "",
            "not a url",
        ] {
            assert!(!stream_url_ok(bad), "{bad}");
        }
        assert!(!stream_url_ok(&format!("https://soundcloud.com/{}", "a".repeat(2100))));
    }

    #[test]
    fn events_carry_status_position_duration_and_error() {
        let e = Event { status: Status::Failed, position: 12.5, duration: 200.0, error: Some(ErrorInfo { message: "http 403".into(), permanent: true }) };
        let j = event_json(&e);
        assert_eq!(j["status"], "failed");
        assert_eq!(j["position"], 12.5);
        assert_eq!(j["duration"], 200.0);
        assert_eq!(j["error"]["permanent"], true);
        assert_eq!(j["error"]["message"], "http 403");
        let ok = event_json(&Event { status: Status::Buffering, position: 0.0, duration: 0.0, error: None });
        assert_eq!(ok["status"], "buffering");
        assert!(ok["error"].is_null());
        for (s, n) in [(Status::Idle, "idle"), (Status::Loading, "loading"), (Status::Playing, "playing"), (Status::Paused, "paused"), (Status::Ended, "ended")] {
            assert_eq!(status_name(s), n);
        }
    }
}

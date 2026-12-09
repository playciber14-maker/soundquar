//! SoundQuar for Windows (stage W1: interface shell and player).
//!
//! Two windows:
//! - "main": the app's own interface (app/dist, React); /diag.html is the W0 check page;
//! - "site": soundcloud.com, kept off screen. The music plays there; our scripts run inside it.
//!
//! The site window may call exactly one command, `sq_post` (see capabilities/site.json), which only
//! forwards a small JSON message to the main window. Everything else is for the main window only.

mod discord;
mod engine;
mod media;
mod playdiag;
mod rules;
mod sitestyle;
mod tray;
mod window;

use rules::{build_call, click_kind_of, click_request, split_reload, ClickGrants, ClickKind, PendingPlay};
use serde_json::Value;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use tauri::{
    AppHandle, Emitter, LogicalPosition, LogicalSize, Manager, State, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder, WindowEvent,
};

/// Real-click permissions: the site page may ask for a click only right after the app's own window
/// sent a command that needs one (see rules.rs).
#[derive(Default)]
struct Grants(Mutex<ClickGrants>);

/// A start command that waits for the site page to finish loading (0.6.2, see rules.rs PendingPlay).
#[derive(Default)]
struct Pending(Mutex<PendingPlay>);

/// Whether the site page has finished loading (set by the page-load handler). A start command sent
/// while it is still loading would run on a page that has not got our scripts yet and be lost.
#[derive(Default)]
struct PageState {
    loaded: AtomicBool,
}

const API_BRIDGE_JS: &str = include_str!("../hooks/api-bridge.js");
const VOLUME_JS: &str = include_str!("../hooks/volume-hook.js");
const BRIDGE_JS: &str = include_str!("../hooks/bridge.js");
const SITE_JS: &str = include_str!("../hooks/site.js");
const STYLE_JS: &str = include_str!("../hooks/style.js");
const DEBUG_JS: &str = include_str!("../hooks/debug-hook.js");

/// Where the site window waits while it is not shown. Far outside any screen, but not -32000
/// (Windows puts minimized windows there, and that could make the page count as minimized).
const OFFSCREEN: f64 = -20000.0;

fn site(app: &AppHandle) -> Result<WebviewWindow, String> {
    app.get_webview_window("site").ok_or_else(|| "site window missing".to_string())
}

/// From the soundcloud.com page: a small message (player state, play result, a report). Forwarded as
/// data to the main window, which shows it as text only. A click request ({playClick:[x,y]} or
/// {actionClick:[x,y]}) is not forwarded: it is carried out as a real click, but only if the app's own
/// window asked for something that needs one a moment ago.
#[tauri::command]
async fn sq_post(app: AppHandle, grants: State<'_, Grants>, style: State<'_, sitestyle::SiteStyle>, payload: Value) -> Result<(), String> {
    if payload.to_string().len() > 32_000 {
        return Err("too_big".into());
    }
    // A line of the API path log: checked and written to a file here, never forwarded (sitestyle.rs).
    if payload.get("type").and_then(Value::as_str) == Some("apilog") {
        style.log_api(&payload);
        return Ok(());
    }
    if let Some((kind, x, y)) = click_request(&payload) {
        let allowed = {
            let mut g = grants.0.lock().map_err(|_| "lock")?;
            g.take(kind, Instant::now())
        };
        if !allowed {
            return Err("click_not_requested".into());
        }
        // The page waits for this answer (0.6.2): a refusal or a failed click is reported back to it, so it
        // does not think a click was made when none was. The DevTools call waits for WebView2's answer, so it
        // runs on a blocking thread, not on the window's thread.
        let w = site(&app)?;
        let done = tauri::async_runtime::spawn_blocking(move || do_click(&w, x, y)).await.map_err(|e| format!("click_thread {e}"))?;
        return done.map(|_| ()).map_err(|e| format!("click_failed {e}"));
    }
    app.emit_to("main", "site-message", payload).map_err(|e| e.to_string())
}

/// A command of the app's own window for the player inside the site (play, seek, like, volume, ...).
/// Only fixed names with checked arguments are accepted (rules.rs).
#[tauri::command]
fn site_call(app: AppHandle, grants: State<'_, Grants>, page: State<'_, PageState>, name: String, args: Value) -> Result<(), String> {
    // "reloadPlay": the one automatic retry of a start that failed (reload the site page, then start again).
    let (reload, name) = split_reload(&name);
    let js = build_call(name, &args)?;
    let kind = click_kind_of(name);
    if reload {
        return reload_and_play(&app, js);
    }
    // A start while the page is still loading waits for the end of the load (the click permission is given then).
    if kind == Some(ClickKind::Play) && !page.loaded.load(Ordering::SeqCst) {
        return queue_play(&app, js, Duration::from_secs(8));
    }
    if let Some(kind) = kind {
        grants.0.lock().map_err(|_| "lock")?.grant(kind, Instant::now());
    }
    site(&app)?.eval(&js).map_err(|e| e.to_string())
}

/// Keeps a start command until the site page has loaded. If the load handler never reports it, a timer runs it anyway.
fn queue_play(app: &AppHandle, js: String, fallback: Duration) -> Result<(), String> {
    let id = app.state::<Pending>().0.lock().map_err(|_| "lock")?.set(js, Instant::now());
    let handle = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(fallback);
        run_pending(&handle, Some(id));
    });
    Ok(())
}

/// Runs the waiting start command (if any, and not expired) with a fresh click permission.
fn run_pending(app: &AppHandle, only: Option<u64>) {
    if only.is_some() {
        // the timer ran out: whatever the page reported, it has had its time
        app.state::<PageState>().loaded.store(true, Ordering::SeqCst);
    }
    let js = match app.state::<Pending>().0.lock() {
        Ok(mut p) => p.take(only, Instant::now()),
        Err(_) => None,
    };
    let Some(js) = js else { return };
    if let Ok(mut g) = app.state::<Grants>().0.lock() {
        g.grant(ClickKind::Play, Instant::now());
    }
    if let Ok(w) = site(app) {
        let _ = w.eval(&js);
    }
}

/// The retry: the site page is loaded again from its front page (the state a fresh start of the app has),
/// and the start command runs when that load has finished.
fn reload_and_play(app: &AppHandle, js: String) -> Result<(), String> {
    app.state::<PageState>().loaded.store(false, Ordering::SeqCst);
    queue_play(app, js, Duration::from_secs(15))?;
    let home: tauri::Url = "https://soundcloud.com/".parse().map_err(|_| "bad_url".to_string())?;
    site(app)?.navigate(home).map_err(|e| e.to_string())
}

/// One failed start attempt goes to %LOCALAPPDATA%\SoundQuar\Logs\play-diag.txt (playdiag.rs cleans the text).
#[tauri::command]
async fn play_diag(app: AppHandle, entry: playdiag::DiagIn) -> Result<(), String> {
    if !playdiag::outcome_ok(&entry.outcome) || entry.code.len() > 40_000 {
        return Err("bad_entry".into());
    }
    let secs = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let text = playdiag::format_entry(&env_info(&app), &entry, secs);
    if playdiag::write(&text) { Ok(()) } else { Err("write_failed".into()) }
}

fn env_info(app: &AppHandle) -> playdiag::EnvInfo {
    let scale = |label: &str| app.get_webview_window(label).and_then(|w| w.scale_factor().ok()).map(|f| format!("{f:.2}")).unwrap_or_else(|| "unknown".into());
    playdiag::EnvInfo {
        app: env!("CARGO_PKG_VERSION").into(),
        windows: windows_version(),
        arch: std::env::consts::ARCH.into(),
        webview2: tauri::webview_version().unwrap_or_else(|e| format!("unknown ({e})")),
        scale_site: scale("site"),
        scale_main: scale("main"),
    }
}

#[cfg(windows)]
fn windows_version() -> String {
    use std::os::windows::process::CommandExt;
    // `ver` prints "Microsoft Windows [Version 10.0.xxxxx.yyyy]"; no console window is opened for it.
    let out = std::process::Command::new("cmd").args(["/C", "ver"]).creation_flags(0x0800_0000).output();
    out.ok()
        .and_then(|o| playdiag::extract_version(&String::from_utf8_lossy(&o.stdout)))
        .map(|v| format!("Windows {v}"))
        .unwrap_or_else(|| "unknown".into())
}
#[cfg(not(windows))]
fn windows_version() -> String {
    "not Windows".into()
}

/// The app's own window tells whether closing it should hide the app to the tray.
#[tauri::command]
fn set_close_to_tray(flag: State<'_, tray::CloseToTray>, enabled: bool) {
    flag.set(enabled);
}

/// What is playing, for the system media panel. Only these few fields are accepted (media.rs).
#[tauri::command]
fn media_update(app: AppHandle, info: media::MediaInfo) {
    media::update(&app, &info);
}

/// What is playing, for the Discord status. Only these few fields are accepted (discord.rs).
#[tauri::command]
fn discord_update(discord: State<'_, discord::Discord>, info: discord::DiscordInfo) {
    discord.update(info);
}

/// Turns the Discord status on or off and sets the Application ID (not a secret).
#[tauri::command]
fn discord_config(discord: State<'_, discord::Discord>, enabled: bool, client_id: String) {
    discord.configure(enabled, client_id);
}

/// The stylesheet for soundcloud.com (site theme, accent, user CSS): kept, and applied to the page now and after every load.
#[tauri::command]
fn site_style(app: AppHandle, style: State<'_, sitestyle::SiteStyle>, page: String, frames: String) -> Result<(), String> {
    style.set_css(page, frames)?;
    if let Some(js) = style.apply_script() {
        site(&app)?.eval(&js).map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// The user's own CSS file (%APPDATA%\SoundQuar\custom.css) and when it last changed.
#[tauri::command]
fn custom_css_read() -> Result<(String, u64), String> {
    sitestyle::read_custom_css()
}

#[tauri::command]
fn custom_css_write(text: String) -> Result<u64, String> {
    sitestyle::write_custom_css(&text)
}

/// Shows a file of ours in Explorer ("css", "log") or opens the logs folder ("logs").
#[tauri::command]
fn reveal_file(which: String) -> Result<(), String> {
    let (path, is_dir) = match which.as_str() {
        "css" => (sitestyle::custom_css_path(), false),
        "log" => (sitestyle::log_path(), false),
        "logs" => (sitestyle::logs_dir(), true),
        _ => return Err("unknown_file".into()),
    };
    let path = path.ok_or("no_path")?;
    if is_dir {
        let _ = std::fs::create_dir_all(&path);
    }
    let arg = playdiag::explorer_arg(&path, is_dir, path.exists());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        std::process::Command::new("explorer.exe").raw_arg(arg).spawn().map_err(|e| e.to_string())?;
    }
    #[cfg(not(windows))]
    let _ = arg;
    Ok(())
}

/// Turns the API path log on or off (paths and parameter names only, see hooks/debug-hook.js).
#[tauri::command]
fn api_log_set(app: AppHandle, style: State<'_, sitestyle::SiteStyle>, enabled: bool) -> Result<(), String> {
    style.set_api_log(enabled);
    site(&app)?.eval(&style.flag_script()).map_err(|e| e.to_string())
}

/// Runs a call of our own page script (`window.__sqSpike.*`) inside the site. Only those calls are
/// accepted, so the main window cannot be used to run arbitrary code on the site.
#[tauri::command]
fn site_eval(app: AppHandle, call: String) -> Result<(), String> {
    let ok = matches!(call.as_str(), "report" | "api" | "findPlay" | "frames");
    if !ok {
        return Err("unknown_call".into());
    }
    site(&app)?
        .eval(&format!("window.__sqSpike && window.__sqSpike.{call}()"))
        .map_err(|e| e.to_string())
}

/// Opens a soundcloud.com address in the site window.
#[tauri::command]
fn site_navigate(app: AppHandle, url: String) -> Result<(), String> {
    let u: tauri::Url = url.parse().map_err(|_| "bad_url".to_string())?;
    let host = u.host_str().unwrap_or("");
    if u.scheme() != "https" || !(host == "soundcloud.com" || host.ends_with(".soundcloud.com")) {
        return Err("host_not_allowed".into());
    }
    site(&app)?.navigate(u).map_err(|e| e.to_string())
}

/// Shows the site as a normal window (to sign in), or puts it back off screen.
#[tauri::command]
fn site_show(app: AppHandle, visible: bool) -> Result<(), String> {
    let w = site(&app)?;
    if visible {
        w.set_size(LogicalSize::new(1100.0, 800.0)).map_err(|e| e.to_string())?;
        w.center().map_err(|e| e.to_string())?;
        w.set_skip_taskbar(false).map_err(|e| e.to_string())?;
        w.set_focus().map_err(|e| e.to_string())?;
    } else {
        w.set_size(LogicalSize::new(1280.0, 800.0)).map_err(|e| e.to_string())?;
        w.set_position(LogicalPosition::new(OFFSCREEN, OFFSCREEN)).map_err(|e| e.to_string())?;
        w.set_skip_taskbar(true).map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// A real mouse click at (x, y) in CSS pixels of the site's page: WebView2's DevTools protocol
/// (Input.dispatchMouseEvent), which the page sees as a trusted click. Answers what WebView2 said.
#[tauri::command]
async fn site_click(app: AppHandle, x: f64, y: f64) -> Result<String, String> {
    if !(x.is_finite() && y.is_finite() && (0.0..=4000.0).contains(&x) && (0.0..=4000.0).contains(&y)) {
        return Err("bad_point".into());
    }
    let w = site(&app)?;
    do_click(&w, x, y)
}

fn do_click(w: &WebviewWindow, x: f64, y: f64) -> Result<String, String> {
    let mut out = Vec::new();
    for kind in ["mouseMoved", "mousePressed", "mouseReleased"] {
        let params = serde_json::json!({
            "type": kind, "x": x, "y": y, "button": if kind == "mouseMoved" { "none" } else { "left" },
            "buttons": if kind == "mousePressed" { 1 } else { 0 }, "clickCount": 1
        });
        out.push(format!("{kind}:{}", cdp(w, "Input.dispatchMouseEvent", params.to_string())?));
    }
    Ok(out.join(" "))
}

#[cfg(windows)]
fn cdp(w: &WebviewWindow, method: &str, params: String) -> Result<String, String> {
    use std::sync::mpsc;
    use std::time::Duration;
    use webview2_com::CallDevToolsProtocolMethodCompletedHandler;
    use windows::core::HSTRING;

    let (tx, rx) = mpsc::channel::<String>();
    let method = method.to_string();
    // with_webview runs on the window's thread; the answer comes back later on that thread, so this
    // (command) thread waits for it instead of the window's thread.
    w.with_webview(move |wv| unsafe {
        let tx2 = tx.clone();
        let core = match wv.controller().CoreWebView2() {
            Ok(c) => c,
            Err(e) => {
                let _ = tx.send(format!("no_core {e}"));
                return;
            }
        };
        let handler = CallDevToolsProtocolMethodCompletedHandler::create(Box::new(move |res, _json| {
            let _ = tx2.send(if res.is_ok() { "ok".into() } else { format!("err {res:?}") });
            Ok(())
        }));
        if let Err(e) = core.CallDevToolsProtocolMethod(&HSTRING::from(method), &HSTRING::from(params), &handler) {
            let _ = tx.send(format!("call_failed {e}"));
        }
    })
    .map_err(|e| e.to_string())?;
    rx.recv_timeout(Duration::from_secs(3)).map_err(|_| "timeout".to_string())
}

#[cfg(not(windows))]
fn cdp(_w: &WebviewWindow, _method: &str, _params: String) -> Result<String, String> {
    Err("windows_only".into())
}

fn create_site_window(app: &AppHandle) -> tauri::Result<()> {
    let url = WebviewUrl::External("https://soundcloud.com/".parse().expect("static url"));
    let builder = WebviewWindowBuilder::new(app, "site", url)
        .title("SoundCloud (SoundQuar)")
        .inner_size(1280.0, 800.0)
        .position(OFFSCREEN, OFFSCREEN)
        .skip_taskbar(true)
        .focused(false)
        // Created hidden and moved off screen BEFORE it is shown, so it never flashes on screen at start.
        .visible(false)
        .initialization_script(API_BRIDGE_JS)
        .initialization_script(VOLUME_JS)
        .initialization_script(BRIDGE_JS)
        .initialization_script(SITE_JS)
        .initialization_script_for_all_frames(STYLE_JS)
        .initialization_script_for_all_frames(DEBUG_JS)
        .on_page_load(|w, payload| {
            // A start command sent while the page was loading waits for the end of the load (see queue_play).
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Started) {
                if let Some(p) = w.app_handle().try_state::<PageState>() {
                    p.loaded.store(false, Ordering::SeqCst);
                }
            }
            // After every load the page gets the stylesheet and the log option again (the page starts empty).
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                if let Some(st) = w.app_handle().try_state::<sitestyle::SiteStyle>() {
                    if let Some(js) = st.apply_script() {
                        let _ = w.eval(&js);
                    }
                    let _ = w.eval(&st.flag_script());
                }
                if let Some(p) = w.app_handle().try_state::<PageState>() {
                    p.loaded.store(true, Ordering::SeqCst);
                }
                run_pending(w.app_handle(), None);
            }
        });
    // Chromium slows down or stops drawing windows it thinks nobody sees; the site window is off screen
    // on purpose, so that detection is switched off. (Tauri's own default flags are kept.)
    // On Windows every window that shares a data folder must use exactly the same flags, otherwise
    // WebView2 refuses to create the second one: the main window gets the same string in
    // tauri.conf.json (the test below checks the two match).
    #[cfg(windows)]
    let builder = builder.additional_browser_args(BROWSER_ARGS);
    let site = builder.build()?;
    let _ = site.set_skip_taskbar(true);
    let _ = site.set_position(LogicalPosition::new(OFFSCREEN, OFFSCREEN));
    // Shown only now, already far away: a hidden window would be treated as invisible and the music could stall.
    let _ = site.show();
    let _ = site.set_position(LogicalPosition::new(OFFSCREEN, OFFSCREEN));
    // Closing the site window only puts it back off screen (the music lives there).
    let handle = app.clone();
    site.on_window_event(move |e| {
        if let WindowEvent::CloseRequested { api, .. } = e {
            api.prevent_close();
            let _ = site_show(handle.clone(), false);
        }
    });
    Ok(())
}

/// WebView2 flags for both windows. Must equal `additionalBrowserArgs` of the main window in
/// tauri.conf.json (checked by the test below).
pub const BROWSER_ARGS: &str = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection,CalculateNativeWinOcclusion,IntensiveWakeUpThrottling \
--disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling --autoplay-policy=no-user-gesture-required";

/// Startup failures go to %LOCALAPPDATA%\SoundQuar\startup-error.txt and a message box, so a window
/// that closes at once still says why. Only the error text, no personal data.
fn report_startup_error(text: &str) {
    if let Some(base) = std::env::var_os("LOCALAPPDATA") {
        let dir = std::path::Path::new(&base).join("SoundQuar");
        let _ = std::fs::create_dir_all(&dir);
        let _ = std::fs::write(dir.join("startup-error.txt"), text);
    }
    #[cfg(windows)]
    unsafe {
        use windows::core::HSTRING;
        use windows::Win32::UI::WindowsAndMessaging::{MessageBoxW, MB_ICONERROR, MB_OK};
        let msg = format!("SoundQuar остановился с ошибкой:\n\n{text}\n\nТекст сохранён в %LOCALAPPDATA%\\SoundQuar\\startup-error.txt");
        MessageBoxW(None, &HSTRING::from(msg), &HSTRING::from("SoundQuar"), MB_OK | MB_ICONERROR);
    }
}

/// Quits the app: the Discord status is cleared first, so it does not stay up after the app is gone.
pub(crate) fn quit(app: &AppHandle) {
    if let Some(d) = app.try_state::<discord::Discord>() {
        d.shutdown();
        std::thread::sleep(std::time::Duration::from_millis(300));
    }
    app.exit(0);
}

/// Brings the app's own window to the front (a second launch, the tray).
pub(crate) fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

/// If the restored window is out of reach (its monitor is gone), put it in the middle of the screen.
fn keep_main_reachable(app: &AppHandle) {
    let Some(w) = app.get_webview_window("main") else { return };
    let (Ok(p), Ok(s)) = (w.outer_position(), w.outer_size()) else { return };
    let screens: Vec<window::Rect> = app
        .available_monitors()
        .unwrap_or_default()
        .iter()
        .map(|m| (m.position().x, m.position().y, m.size().width as i32, m.size().height as i32))
        .collect();
    if !window::reachable((p.x, p.y, s.width as i32, s.height as i32), &screens) {
        let _ = w.center();
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    std::panic::set_hook(Box::new(|info| report_startup_error(&format!("panic: {info}"))));
    let result = tauri::Builder::default()
        // A second launch shows the running app instead of starting another process (two processes
        // would fight over the WebView2 data folder).
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        // The main window remembers its size and place; the site window (off screen on purpose) must not.
        .plugin(
            tauri_plugin_window_state::Builder::default()
                .with_denylist(&["site"])
                .with_state_flags(
                    tauri_plugin_window_state::StateFlags::SIZE
                        | tauri_plugin_window_state::StateFlags::POSITION
                        | tauri_plugin_window_state::StateFlags::MAXIMIZED,
                )
                .build(),
        )
        .manage(Grants::default())
        .manage(Pending::default())
        .manage(PageState::default())
        .manage(tray::CloseToTray::default())
        .manage(media::Media::default())
        .manage(discord::Discord::start())
        .manage(sitestyle::SiteStyle::default())
        .manage(engine::NativeEngine::default())
        .invoke_handler(tauri::generate_handler![sq_post, site_call, set_close_to_tray, media_update, discord_update, discord_config, site_style, custom_css_read, custom_css_write, reveal_file, play_diag, api_log_set, engine::engine_load, engine::engine_play, engine::engine_pause, engine::engine_seek, engine::engine_volume, engine::engine_stop, site_eval, site_navigate, site_show, site_click])
        .setup(|app| {
            create_site_window(app.handle())?;
            tray::create(app.handle())?;
            media::start(app.handle());
            keep_main_reachable(app.handle());
            // The saved place is applied as the window appears; check once more a moment later.
            let handle = app.handle().clone();
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(1500));
                keep_main_reachable(&handle);
            });
            Ok(())
        })
        .on_window_event(|w, e| {
            // Closing the app's own window hides it to the tray (when the setting is on, music goes on)
            // or quits everything, including the hidden site window.
            if w.label() == "main" {
                if let WindowEvent::CloseRequested { api, .. } = e {
                    if w.app_handle().state::<tray::CloseToTray>().get() {
                        api.prevent_close();
                        let _ = w.hide();
                    } else {
                        quit(w.app_handle());
                    }
                }
            }
        })
        .run(tauri::generate_context!());
    if let Err(e) = result {
        report_startup_error(&format!("{e}"));
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn main_window_uses_same_browser_args() {
        let conf: serde_json::Value = serde_json::from_str(include_str!("../tauri.conf.json")).unwrap();
        let main = &conf["app"]["windows"][0];
        assert_eq!(main["label"], "main");
        assert_eq!(main["additionalBrowserArgs"].as_str(), Some(super::BROWSER_ARGS));
    }
}

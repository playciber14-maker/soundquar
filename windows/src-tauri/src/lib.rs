//! SoundQuar for Windows (stage W1: interface shell and player).
//!
//! Two windows:
//! - "main": the app's own interface (app/dist, React); /diag.html is the W0 check page;
//! - "site": soundcloud.com, kept off screen: the signed-in session for the app's API reads and writes. Since 0.8.0 no
//!   music plays there (the app's own player, engine.rs, plays everything); our scripts run inside it.
//!
//! The site window may call exactly one command, `sq_post` (see capabilities/site.json), which only
//! forwards a small JSON message to the main window. Everything else is for the main window only.

mod access;
mod discord;
mod engine;
mod lyrics;
mod media;
mod mini;
mod notice;
mod playdiag;
mod rules;
mod seen;
mod sitestyle;
mod tray;
mod updater;
mod window;

use rules::build_call;
use serde_json::Value;
use tauri::{
    AppHandle, Emitter, LogicalPosition, LogicalSize, Manager, State, WebviewUrl, WebviewWindow,
    WebviewWindowBuilder, WindowEvent,
};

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

/// From the soundcloud.com page: a small message (its player state, an API answer, a report). Forwarded as
/// data to the main window, which reads it as data only. Since 0.8.0 the page may not ask for real mouse clicks
/// ({playClick} / {actionClick}): the site never plays, so such a request is refused and not forwarded.
#[tauri::command]
async fn sq_post(app: AppHandle, style: State<'_, sitestyle::SiteStyle>, payload: Value) -> Result<(), String> {
    if payload.to_string().len() > 32_000 {
        return Err("too_big".into());
    }
    // A line of the API path log: checked and written to a file here, never forwarded (sitestyle.rs).
    if payload.get("type").and_then(Value::as_str) == Some("apilog") {
        style.log_api(&payload);
        return Ok(());
    }
    if payload.get("playClick").is_some() || payload.get("actionClick").is_some() {
        return Err("click_not_allowed".into());
    }
    app.emit_to("main", "site-message", payload).map_err(|e| e.to_string())
}

/// A call of the app's own window into the site page: its API (apiGet, apiWrite), its sound kept at zero, a pause when
/// it tries to play. Only fixed names with checked arguments are accepted (rules.rs).
#[tauri::command]
fn site_call(app: AppHandle, name: String, args: Value) -> Result<(), String> {
    let js = build_call(&name, &args)?;
    site(&app)?.eval(&js).map_err(|e| e.to_string())
}

/// One line of the player's log goes to %LOCALAPPDATA%\SoundQuar\Logs\play-diag.txt (playdiag.rs cleans the text).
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

/// The mini player's small window (mini.rs): open, close, back to the main window with the card, settings.
/// The first three must stay `async`: a window made or closed inside a plain command hangs the app on Windows (mini.rs).
#[tauri::command]
async fn mini_open(app: AppHandle) -> Result<(), String> {
    mini::open(&app)
}
#[tauri::command]
async fn mini_close(app: AppHandle) {
    mini::close(&app);
}
#[tauri::command]
async fn mini_back(app: AppHandle) {
    mini::back(&app);
}
#[tauri::command]
fn mini_config(app: AppHandle, on_top: bool, hotkey: bool) -> bool {
    mini::configure(&app, on_top, hotkey)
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

/// Turns the Discord status on or off and sets the Application ID (not a secret): SoundQuar's own, built into the interface
/// (app/src/lib/discord.ts), or one an older version saved.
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
            // After every load the page gets the stylesheet and the log option again (the page starts empty).
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                if let Some(st) = w.app_handle().try_state::<sitestyle::SiteStyle>() {
                    if let Some(js) = st.apply_script() {
                        let _ = w.eval(&js);
                    }
                    let _ = w.eval(&st.flag_script());
                }
            }
        });
    // Chromium slows down or stops drawing windows it thinks nobody sees; the site window is off screen
    // on purpose, so that detection is switched off. (Tauri's own default flags are kept.)
    // On Windows every window that shares a data folder must use exactly the same flags, otherwise
    // WebView2 refuses to create the second one: the main window gets the same string in
    // tauri.conf.json (the test below checks the two match).
    #[cfg(windows)]
    let builder = builder.additional_browser_args(&browser_args(app));
    let site = builder.build()?;
    let _ = site.set_skip_taskbar(true);
    let _ = site.set_position(LogicalPosition::new(OFFSCREEN, OFFSCREEN));
    // Shown only now, already far away: a hidden window would be treated as invisible and its page could stall.
    let _ = site.show();
    let _ = site.set_position(LogicalPosition::new(OFFSCREEN, OFFSCREEN));
    // Closing the site window only puts it back off screen (the app's sign-in and API live there).
    let handle = app.clone();
    site.on_window_event(move |e| {
        if let WindowEvent::CloseRequested { api, .. } = e {
            api.prevent_close();
            let _ = site_show(handle.clone(), false);
        }
    });
    Ok(())
}

/// WebView2 flags for all windows. HardwareMediaKeyHandling is off since 0.16.0: the media keys and the system's panel belong to
/// SoundQuar (media.rs), also while SoundCloud's own player sounds in the page (app/src/lib/native/widget.ts). Must equal `additionalBrowserArgs` of the main window in
/// tauri.conf.json (checked by the test below).
pub const BROWSER_ARGS: &str = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection,CalculateNativeWinOcclusion,IntensiveWakeUpThrottling,HardwareMediaKeyHandling \
--disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling --autoplay-policy=no-user-gesture-required";

/// The same flags for every window, plus the go-between's address when it is in use (access.rs).
pub(crate) fn browser_args(app: &AppHandle) -> String {
    match access::port(app) {
        Some(p) => format!("{BROWSER_ARGS} --proxy-server=http://127.0.0.1:{p}"),
        None => BROWSER_ARGS.to_string(),
    }
}

/// The app's own window, as described in tauri.conf.json. It is made here and not by Tauri itself, because its flags depend
/// on access.rs, and that must run after the check for a second launch.
fn create_main_window(app: &AppHandle) -> tauri::Result<()> {
    let conf = app.config().app.windows.iter().find(|w| w.label == "main").expect("in tauri.conf.json").clone();
    let make = || WebviewWindowBuilder::from_config(app, &conf)?.additional_browser_args(&browser_args(app)).build();
    let mut made = make();
    // WebView2 refuses other flags while the browser of the last start is still closing (0x8007139F)
    let until = std::time::Instant::now() + std::time::Duration::from_secs(8);
    while made.is_err() && access::flags_changed(app) && std::time::Instant::now() < until {
        std::thread::sleep(std::time::Duration::from_millis(400));
        made = make();
    }
    made.map(|_| ())
}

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
    say_goodbye(app);
    app.exit(0);
}
pub(crate) fn say_goodbye(app: &AppHandle) {
    if let Some(d) = app.try_state::<discord::Discord>() {
        d.shutdown();
        std::thread::sleep(std::time::Duration::from_millis(300));
    }
}

/// Brings the app's own window to the front (a second launch, the tray).
pub(crate) fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
        seen::check(app, None);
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
        // Ctrl+Alt+M from any program opens or closes the mini player (registered when the main window asks, mini.rs).
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, s, e| mini::on_shortcut(app, s, e.state == tauri_plugin_global_shortcut::ShortcutState::Pressed))
                .build(),
        )
        // The main window remembers its size and place; the site window (off screen on purpose) must not.
        .plugin(
            tauri_plugin_window_state::Builder::default()
                .with_denylist(&["site", mini::LABEL])
                .with_state_flags(
                    tauri_plugin_window_state::StateFlags::SIZE
                        | tauri_plugin_window_state::StateFlags::POSITION
                        | tauri_plugin_window_state::StateFlags::MAXIMIZED,
                )
                .build(),
        )
        .manage(tray::CloseToTray::default())
        .manage(seen::Seen::default())
        .manage(media::Media::default())
        .manage(discord::Discord::start())
        .manage(sitestyle::SiteStyle::default())
        .manage(engine::NativeEngine::default())
        .manage(mini::MiniState::default())
        .manage(updater::PendingUpdate::default())
        .manage(notice::Notice::default())
        // Updates (updater.rs): the address and the public key are in tauri.conf.json → plugins.updater
        .plugin(tauri_plugin_updater::Builder::new().build())
        .invoke_handler(tauri::generate_handler![sq_post, site_call, set_close_to_tray, media_update, discord_update, discord_config, site_style, custom_css_read, custom_css_write, reveal_file, play_diag, api_log_set, engine::engine_load, engine::engine_crossfade, engine::engine_stay, engine::engine_play, engine::engine_pause, engine::engine_seek, engine::engine_volume, engine::engine_equalizer, engine::engine_stop, mini_open, mini_close, mini_back, mini_config, site_eval, site_navigate, site_show, updater::update_check, updater::update_install, notice::update_notice, access::access_status, access::access_mode, access::access_restart, lyrics::lyrics_ask])
        .setup(|app| {
            access::start(app.handle());
            create_main_window(app.handle())?;
            create_site_window(app.handle())?;
            access::watch(app.handle());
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
                match e {
                    WindowEvent::CloseRequested { api, .. } => {
                        if w.app_handle().state::<tray::CloseToTray>().get() {
                            api.prevent_close();
                            let _ = w.hide();
                            seen::check(w.app_handle(), None);
                        } else {
                            quit(w.app_handle());
                        }
                    }
                    // minimised or brought back: the page stops or goes on drawing (seen.rs)
                    WindowEvent::Resized(s) => seen::check(w.app_handle(), Some((s.width, s.height))),
                    WindowEvent::Focused(_) => seen::check(w.app_handle(), None),
                    _ => {}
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
        assert_eq!(main["create"], false, "made by create_main_window, after access.rs has decided about the flags");
    }
}

//! The mini player's small window over other programs (Mac: MiniPlayerWindow.swift).
//!
//! It is our own page (the same files as the main window, told by a start script to show only the mini player). It has no
//! player: the main window sends it what plays and runs the commands it sends back (app/src/lib/mini.ts). Its rights are in
//! capabilities/mini.json: events, dragging itself and the three commands below; nothing of the site, the files or the engine.
//!
//! It is created each time it opens and closed completely: a new window can be shown without taking the focus from the program
//! the person works in, and closed it costs no memory. Its place is kept in %APPDATA%\SoundQuar\mini-place.txt.
//!
//! On Windows a window must never be made on the main thread here. A plain (not `async`) command runs inside a WebView2
//! callback, and WebView2 answers nothing until that callback returns, so making a window there waits for ever: the window
//! appears empty and the whole app stops obeying (0.8.0 to 0.11.0, seen on Windows 10). So the commands that open and close
//! this window are `async`, the tray and the shortcut go through `aside`, and `open` refuses the main thread.

use crate::window::{reachable, Rect};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::thread::ThreadId;
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut};

pub const LABEL: &str = "mini";
pub const WIDTH: f64 = 340.0;
pub const HEIGHT: f64 = 118.0;
const MARGIN: f64 = 16.0;
/// Runs before the page's own scripts: main.tsx then shows only the mini player.
const START_JS: &str = "window.__SQ_MINI = true;";

/// A rectangle in logical pixels: x, y, width, height.
pub type LRect = (f64, f64, f64, f64);

/// Ctrl+Alt+M.
pub fn hotkey() -> Shortcut {
    Shortcut::new(Some(Modifiers::CONTROL | Modifiers::ALT), Code::KeyM)
}

pub struct MiniState {
    on_top: AtomicBool,
    hotkey: AtomicBool,
    place: Mutex<Option<(f64, f64)>>,
    loaded: AtomicBool,
    /// The thread that runs the windows: the state is made there, in `run`.
    main: ThreadId,
    /// Opening and closing go one after another. Never taken on the main thread: opening waits for it.
    turn: Mutex<()>,
}

impl Default for MiniState {
    fn default() -> Self {
        // on top unless the main window says otherwise; the shortcut only once the main window asks for it
        Self { on_top: AtomicBool::new(true), hotkey: AtomicBool::new(false), place: Mutex::new(None), loaded: AtomicBool::new(false), main: std::thread::current().id(), turn: Mutex::new(()) }
    }
}

/// Where the window goes: the saved place if the window can still be reached there (its monitor may be gone),
/// otherwise the bottom right corner of the main screen's work area (above the taskbar).
pub fn place(saved: Option<(f64, f64)>, screens: &[LRect], work: LRect) -> (f64, f64) {
    if let Some((x, y)) = saved {
        let r = |v: f64| v.round() as i32;
        let scr: Vec<Rect> = screens.iter().map(|s| (r(s.0), r(s.1), r(s.2), r(s.3))).collect();
        if reachable((r(x), r(y), WIDTH as i32, HEIGHT as i32), &scr) {
            return (x, y);
        }
    }
    (work.0 + work.2 - WIDTH - MARGIN, work.1 + work.3 - HEIGHT - MARGIN)
}

/// "x,y" in logical pixels, as saved.
pub fn parse_place(text: &str) -> Option<(f64, f64)> {
    let (a, b) = text.trim().split_once(',')?;
    let (x, y): (f64, f64) = (a.trim().parse().ok()?, b.trim().parse().ok()?);
    let ok = |v: f64| v.is_finite() && v.abs() < 100_000.0;
    (ok(x) && ok(y)).then_some((x, y))
}
pub fn format_place((x, y): (f64, f64)) -> String {
    format!("{x:.0},{y:.0}")
}

fn place_file() -> Option<PathBuf> {
    std::env::var_os("APPDATA").map(|b| PathBuf::from(b).join("SoundQuar").join("mini-place.txt"))
}
fn saved_place(st: &MiniState) -> Option<(f64, f64)> {
    if !st.loaded.swap(true, Ordering::SeqCst) {
        let from_file = place_file().and_then(|p| std::fs::read_to_string(p).ok()).and_then(|t| parse_place(&t));
        if let Ok(mut p) = st.place.lock() {
            *p = from_file;
        }
    }
    st.place.lock().ok().and_then(|p| *p)
}
fn remember_place(st: &MiniState, xy: (f64, f64)) {
    if let Ok(mut p) = st.place.lock() {
        *p = Some(xy);
    }
}
fn write_place(st: &MiniState) {
    let (Some(path), Some(xy)) = (place_file(), st.place.lock().ok().and_then(|p| *p)) else { return };
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let _ = std::fs::write(path, format_place(xy));
}

/// The screens and the main screen's work area, in logical pixels.
fn screens(app: &AppHandle) -> (Vec<LRect>, LRect) {
    let l = |x: i32, y: i32, w: u32, h: u32, f: f64| (x as f64 / f, y as f64 / f, w as f64 / f, h as f64 / f);
    let all: Vec<LRect> = app
        .available_monitors()
        .unwrap_or_default()
        .iter()
        .map(|m| l(m.position().x, m.position().y, m.size().width, m.size().height, m.scale_factor()))
        .collect();
    let work = app
        .primary_monitor()
        .ok()
        .flatten()
        .map(|m| {
            let a = m.work_area();
            l(a.position.x, a.position.y, a.size.width, a.size.height, m.scale_factor())
        })
        .or_else(|| all.first().copied())
        .unwrap_or((0.0, 0.0, 1280.0, 720.0));
    (all, work)
}

fn is_open(app: &AppHandle) -> bool {
    app.get_webview_window(LABEL).is_some()
}

impl MiniState {
    /// An error instead of an app that hangs, see the top of the file.
    fn not_on_the_main_thread(&self) -> Result<(), String> {
        if std::thread::current().id() == self.main { Err("mini_on_main_thread".into()) } else { Ok(()) }
    }
}

/// Runs `f` away from the main thread, for the tray and the shortcut.
fn aside(app: &AppHandle, f: fn(&AppHandle)) {
    let app = app.clone();
    std::thread::spawn(move || f(&app));
}

/// Opens the small window (it appears without taking the focus). Already open: brought to the front. Not from the main thread.
pub fn open(app: &AppHandle) -> Result<(), String> {
    let st = app.state::<MiniState>();
    st.not_on_the_main_thread()?;
    let _turn = st.turn.lock();
    open_now(app, &st)
}
fn open_now(app: &AppHandle, st: &MiniState) -> Result<(), String> {
    let on_top = st.on_top.load(Ordering::Relaxed);
    if let Some(w) = app.get_webview_window(LABEL) {
        let _ = w.set_always_on_top(on_top);
        let _ = w.show();
        return Ok(());
    }
    let (all, work) = screens(app);
    let (x, y) = place(saved_place(st), &all, work);
    let builder = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("index.html".into()))
        .title("SoundQuar: мини-плеер")
        .inner_size(WIDTH, HEIGHT)
        .position(x, y)
        .resizable(false)
        .maximizable(false)
        .minimizable(false)
        .decorations(false)
        .shadow(true)
        .always_on_top(on_top)
        .skip_taskbar(true)
        .focused(false)
        .visible(true)
        .background_color(tauri::window::Color(18, 12, 25, 255))
        .initialization_script(START_JS);
    // Every window that shares the WebView2 data folder must use the same flags (see lib.rs BROWSER_ARGS).
    #[cfg(windows)]
    let builder = builder.additional_browser_args(&crate::browser_args(app));
    let w = builder.build().map_err(|e| e.to_string())?;
    let handle = app.clone();
    w.on_window_event(move |e| match e {
        WindowEvent::Moved(p) => {
            if let Some(w) = handle.get_webview_window(LABEL) {
                let f = w.scale_factor().unwrap_or(1.0);
                remember_place(&handle.state::<MiniState>(), (p.x as f64 / f, p.y as f64 / f));
            }
        }
        WindowEvent::Destroyed => {
            write_place(&handle.state::<MiniState>());
            let _ = handle.emit_to("main", "mini-closed", ());
        }
        _ => {}
    });
    Ok(())
}

pub fn close(app: &AppHandle) {
    if let Some(w) = app.get_webview_window(LABEL) {
        let _ = w.close();
    }
}

/// The shortcut and the tray: open when closed, close when open.
pub fn toggle(app: &AppHandle) {
    aside(app, |app| {
        let st = app.state::<MiniState>();
        let _turn = st.turn.lock();
        if is_open(app) {
            close(app);
        } else {
            let _ = open_now(app, &st);
        }
    });
}

/// "Back to the app": the small window closes, the main window comes to the front with the card open.
pub fn back(app: &AppHandle) {
    close(app);
    crate::show_main(app);
    let _ = app.emit_to("main", "mini-back", ());
}

/// Settings from the main window. Answers whether the shortcut works (true when it is not wanted).
pub fn configure(app: &AppHandle, on_top: bool, want_hotkey: bool) -> bool {
    let st = app.state::<MiniState>();
    st.on_top.store(on_top, Ordering::Relaxed);
    if let Some(w) = app.get_webview_window(LABEL) {
        let _ = w.set_always_on_top(on_top);
    }
    st.hotkey.store(want_hotkey, Ordering::Relaxed);
    let gs = app.global_shortcut();
    let key = hotkey();
    let ours = gs.is_registered(key);
    if !want_hotkey {
        if ours {
            let _ = gs.unregister(key);
        }
        return true;
    }
    ours || gs.register(key).is_ok()
}

/// The handler of the global shortcut plugin: only our one shortcut, on the key press.
pub fn on_shortcut(app: &AppHandle, s: &Shortcut, pressed: bool) {
    if pressed && *s == hotkey() && app.state::<MiniState>().hotkey.load(Ordering::Relaxed) {
        toggle(app);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const SCREEN: LRect = (0.0, 0.0, 1920.0, 1080.0);
    const WORK: LRect = (0.0, 0.0, 1920.0, 1032.0); // a taskbar of 48 px at the bottom

    #[test]
    fn the_first_time_it_goes_to_the_bottom_right_above_the_taskbar() {
        assert_eq!(place(None, &[SCREEN], WORK), (1920.0 - WIDTH - 16.0, 1032.0 - HEIGHT - 16.0));
    }
    #[test]
    fn it_comes_back_where_it_was_left() {
        assert_eq!(place(Some((100.0, 200.0)), &[SCREEN], WORK), (100.0, 200.0));
        let two = [SCREEN, (1920.0, 0.0, 2560.0, 1440.0)];
        assert_eq!(place(Some((3000.0, 900.0)), &two, WORK), (3000.0, 900.0)); // on the second monitor
    }
    #[test]
    fn a_place_on_a_removed_monitor_or_off_every_screen_is_not_used() {
        let corner = place(None, &[SCREEN], WORK);
        assert_eq!(place(Some((3000.0, 900.0)), &[SCREEN], WORK), corner);
        assert_eq!(place(Some((-5000.0, -5000.0)), &[SCREEN], WORK), corner);
        assert_eq!(place(Some((1850.0, 500.0)), &[SCREEN], WORK), corner); // 70 px left on screen
        assert_eq!(place(Some((100.0, 200.0)), &[], WORK), corner);
    }
    #[test]
    fn the_saved_place_is_read_back_and_bad_text_is_ignored() {
        assert_eq!(parse_place(&format_place((1557.4, 898.6))), Some((1557.0, 899.0)));
        assert_eq!(parse_place(" -20,  30 \n"), Some((-20.0, 30.0)));
        for bad in ["", "12", "a,b", "1,2,3", "NaN,1", "1e9,2", "inf,0"] {
            assert_eq!(parse_place(bad), None, "{bad}");
        }
    }
    #[test]
    fn the_shortcut_is_ctrl_alt_m() {
        assert_eq!(hotkey(), "Ctrl+Alt+M".parse::<Shortcut>().unwrap());
        assert_ne!(hotkey(), "Ctrl+Shift+M".parse::<Shortcut>().unwrap());
    }
    #[test]
    fn the_main_thread_is_refused() {
        let st = MiniState::default();
        assert!(st.not_on_the_main_thread().is_err());
        std::thread::scope(|s| { s.spawn(|| assert!(st.not_on_the_main_thread().is_ok())); });
    }
    /// What the rule above rests on: Tauri runs a plain command on the thread that got the page's message, an async one elsewhere.
    #[test]
    fn an_async_command_leaves_the_main_thread_and_a_plain_one_does_not() {
        #[tauri::command]
        fn plain() -> String { format!("{:?}", std::thread::current().id()) }
        #[tauri::command]
        async fn aside() -> String { format!("{:?}", std::thread::current().id()) }
        let app = tauri::test::mock_builder()
            .invoke_handler(tauri::generate_handler![plain, aside])
            .build(tauri::test::mock_context(tauri::test::noop_assets()))
            .unwrap();
        let w = WebviewWindowBuilder::new(&app, "main", WebviewUrl::default()).build().unwrap();
        let ask = |cmd: &str| {
            let r = tauri::webview::InvokeRequest {
                cmd: cmd.into(),
                callback: tauri::ipc::CallbackFn(0),
                error: tauri::ipc::CallbackFn(1),
                url: if cfg!(windows) { "http://tauri.localhost" } else { "tauri://localhost" }.parse().unwrap(),
                body: tauri::ipc::InvokeBody::default(),
                headers: Default::default(),
                invoke_key: tauri::test::INVOKE_KEY.to_string(),
            };
            tauri::test::get_ipc_response(&w, r).unwrap().deserialize::<String>().unwrap()
        };
        let here = format!("{:?}", std::thread::current().id());
        assert_eq!(ask("plain"), here);
        assert_ne!(ask("aside"), here);
    }
    /// Every command that makes or closes a window is async (all sources are read, so a new one is checked too).
    #[test]
    fn no_plain_command_touches_a_window() {
        let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/src");
        let mut seen = 0;
        for f in std::fs::read_dir(dir).unwrap() {
            let text = std::fs::read_to_string(f.unwrap().path()).unwrap();
            let text = text.split("#[cfg(test)]\nmod tests").next().unwrap();
            for part in text.split("#[tauri::command]").skip(1) {
                let body = &part[..part.find("\n}").unwrap()];
                if ["mini::open", "mini::close", "mini::back", "mini::toggle", "WindowBuilder", ".close()", ".destroy()"].iter().any(|x| body.contains(x)) {
                    seen += 1;
                    assert!(body.contains("async fn "), "must be async:{body}");
                }
            }
        }
        assert_eq!(seen, 3, "mini_open, mini_close, mini_back");
    }
    #[test]
    fn the_mini_window_uses_the_same_start_flag_as_the_page_reads() {
        let main = include_str!("../../app/src/main.tsx");
        assert!(main.contains("__SQ_MINI"));
        assert!(START_JS.contains("__SQ_MINI = true"));
    }
}

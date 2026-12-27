//! Access to SoundCloud where a provider closes it (0.11.0). The work is done by ../site-access; here it is decided at start
//! whether its go-between is used, and the windows, the player and Settings are told about it.
//!
//! WebView2 takes a proxy only as a flag at start, so the go-between is either on from the start or not at all:
//! - on an open network it is not started, and one quiet look in the background confirms that nothing is needed;
//! - a network where SoundCloud turns out to be closed: the way that helps is remembered and the app starts anew with it
//!   (app/src/lib/access.ts does that by itself when no music plays).
//! Kept in %APPDATA%\SoundQuar\access.txt; the last look in %LOCALAPPDATA%\SoundQuar\Logs\access.txt (host names of
//! SoundCloud and results; no addresses, no pages, no keys).

use serde::Serialize;
use site_access::memory::{Memory, Mode};
use site_access::probe::{self, Found, Notes};
use site_access::relay::Relay;
use site_access::Doors;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, Runtime, State};

/// Set for the process that replaces this one, so that it never replaces itself again.
const RESTARTED: &str = "SOUNDQUAR_RESTARTED";
/// Without internet the look is repeated, for ten minutes.
const AGAIN: Duration = Duration::from_secs(20);
const TIMES: usize = 30;

pub struct Access {
    memory: Mutex<Memory>,
    file: Option<PathBuf>,
    relay: Option<Relay>,
    doors: Arc<Doors>,
    /// Windows has a proxy of its own: "auto" leaves it alone
    system_proxy: bool,
    flags_changed: bool,
    restarted: bool,
    looking: AtomicBool,
    now: Mutex<(&'static str, bool)>,
}

/// What Settings show. `state`: off, checking, open, spare (opens by itself, the help is on just in case), helped,
/// restart (a way was found, it works from the next start), nothing (no way helped), proxy, offline, failed.
#[derive(Serialize, Clone, PartialEq, Debug)]
pub struct Report {
    mode: &'static str,
    state: &'static str,
    /// the go-between is in use now
    active: bool,
    /// the covers open too
    covers: bool,
    /// the choice made in Settings works only after a restart
    pending: bool,
    /// the app may restart by itself
    auto: bool,
}

fn state_of(found: Found, active: bool) -> &'static str {
    match (found, active) {
        (Found::Offline, _) => "offline",
        (Found::Open, false) => "open",
        (Found::Open, true) => "spare",
        (Found::Closed { way: None, .. }, _) => "nothing",
        (Found::Closed { .. }, true) => "helped",
        (Found::Closed { .. }, false) => "restart",
    }
}

fn first_state(mode: Mode, system_proxy: bool, wanted: bool, active: bool) -> &'static str {
    match mode {
        Mode::Off => "off",
        _ if wanted && !active => "failed",
        Mode::Auto if system_proxy => "proxy",
        _ => "checking",
    }
}

fn pending(mode: Mode, active: bool, state: &str) -> bool {
    match mode {
        Mode::Off => active,
        Mode::Always => !active && state != "failed",
        Mode::Auto => !active && state == "restart",
    }
}

impl Access {
    fn report(&self) -> Report {
        let mode = self.memory.lock().map(|m| m.mode).unwrap_or(Mode::Auto);
        let (state, covers) = *self.now.lock().unwrap_or_else(|e| e.into_inner());
        let active = self.relay.is_some();
        Report { mode: mode.code(), state, active, covers, pending: pending(mode, active, state), auto: !self.restarted }
    }
    fn set<R: Runtime>(&self, app: &AppHandle<R>, state: &'static str, covers: bool) {
        *self.now.lock().unwrap_or_else(|e| e.into_inner()) = (state, covers);
        let _ = app.emit_to("main", "access-state", self.report());
    }
    /// Changes what is remembered and writes it down.
    fn remember(&self, change: impl FnOnce(&mut Memory)) {
        if let Ok(mut m) = self.memory.lock() {
            change(&mut m);
            save(self.file.as_ref(), &m);
        }
    }
}

fn file() -> Option<PathBuf> {
    std::env::var_os("APPDATA").map(|b| PathBuf::from(b).join("SoundQuar").join("access.txt"))
}
fn save(file: Option<&PathBuf>, m: &Memory) {
    if let Some(p) = file {
        if let Some(dir) = p.parent() { let _ = std::fs::create_dir_all(dir); }
        let _ = std::fs::write(p, m.text());
    }
}

/// The go-between's port, when the windows and the player are to use it.
pub fn port<R: Runtime>(app: &AppHandle<R>) -> Option<u16> {
    app.try_state::<Access>().and_then(|a| a.relay.as_ref().map(Relay::port))
}
/// The windows' flags differ from those of the last start (then WebView2 may refuse them for a moment, see lib.rs).
pub fn flags_changed(app: &AppHandle) -> bool {
    app.try_state::<Access>().is_some_and(|a| a.flags_changed)
}

/// Before the windows are made: decides about the go-between and starts it.
pub fn start(app: &AppHandle) {
    app.manage(decide(Arc::new(Doors::real()), file(), system_proxy()));
}
fn decide(doors: Arc<Doors>, file: Option<PathBuf>, system_proxy: bool) -> Access {
    let mut m = file.as_ref().and_then(|p| std::fs::read_to_string(p).ok()).map(|t| Memory::parse(&t)).unwrap_or_default();
    let wanted = m.start_with(system_proxy);
    let relay = wanted.and_then(|way| Relay::start(doors.clone(), way, m.port).ok());
    if let Some(r) = &relay {
        r.warm_up();
        m.port = r.port();
    }
    let now_port = relay.as_ref().map_or(0, Relay::port);
    let flags = mark(crate::BROWSER_ARGS);
    let flags_changed = now_port != m.last_port || flags != m.last_flags;
    if flags_changed { wait_for_browser(m.last_pid, Duration::from_secs(8)); }
    m.last_port = now_port;
    m.last_pid = std::process::id();
    m.last_flags = flags;
    save(file.as_ref(), &m);
    let restarted = std::env::var_os(RESTARTED).is_some();
    let state = first_state(m.mode, system_proxy, wanted.is_some(), relay.is_some());
    Access { memory: Mutex::new(m), file, relay, doors, system_proxy, flags_changed, restarted, looking: AtomicBool::new(false), now: Mutex::new((state, true)) }
}

/// A short mark of the windows' flags: another one after an update means that they have changed.
fn mark(flags: &str) -> u32 { flags.bytes().fold(2_166_136_261, |h, b| (h ^ b as u32).wrapping_mul(16_777_619)) }

/// After the windows are made: looks in the background how SoundCloud opens from this network.
pub fn watch<R: Runtime>(app: &AppHandle<R>) {
    let Some(a) = app.try_state::<Access>() else { return };
    if a.report().state != "checking" || a.looking.swap(true, Ordering::SeqCst) { return; }
    let app = app.clone();
    std::thread::spawn(move || {
        let a = app.state::<Access>();
        for turn in 0..TIMES {
            if turn > 0 { std::thread::sleep(AGAIN); }
            if a.memory.lock().map(|m| m.mode == Mode::Off).unwrap_or(true) { break; }
            let notes = Notes::default();
            let found = probe::look(&a.doors, &notes);
            a.remember(|m| m.learn(found));
            let covers = !matches!(found, Found::Closed { covers: false, .. });
            if let (Some(r), Found::Closed { way: Some(w), .. }) = (&a.relay, found) { r.set_way(w); }
            write_log(&log_text(&a, found, &notes));
            if a.memory.lock().map(|m| m.mode == Mode::Off).unwrap_or(true) { break; }
            a.set(&app, state_of(found, a.relay.is_some()), covers);
            if found != Found::Offline { break; }
        }
        a.looking.store(false, Ordering::SeqCst);
    });
}

fn log_text(a: &Access, found: Found, notes: &Notes) -> String {
    let secs = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let way = a.relay.as_ref().map_or("off", |r| r.way().code());
    let mode = a.memory.lock().map(|m| m.mode.code()).unwrap_or("?");
    format!("SoundQuar {} access, {}\r\nmode {mode}, way in use {way}, system proxy {}, restarted {}\r\nresult: {found:?}\r\n{}\r\n",
        env!("CARGO_PKG_VERSION"), crate::playdiag::iso_utc(secs), a.system_proxy, a.restarted, notes.lines().join("\r\n"))
}
/// Only the last look is kept.
fn write_log(text: &str) {
    if let Some(dir) = crate::sitestyle::logs_dir() {
        let _ = std::fs::create_dir_all(&dir);
        let _ = std::fs::write(dir.join("access.txt"), text);
    }
}

#[tauri::command]
pub fn access_status(a: State<'_, Access>) -> Report {
    a.report()
}

/// The choice in Settings: auto, always or off.
#[tauri::command]
pub fn access_mode(app: AppHandle, a: State<'_, Access>, mode: String) -> Result<Report, String> {
    let mode = Mode::from_code(&mode).ok_or("bad_mode")?;
    a.remember(|m| m.mode = mode);
    let state = a.report().state;
    if mode == Mode::Off {
        a.set(&app, "off", true);
    } else if matches!(state, "off" | "proxy") {
        a.set(&app, first_state(mode, a.system_proxy, a.relay.is_some(), a.relay.is_some()), true);
        watch(&app);
    } else {
        a.set(&app, state, a.report().covers);
    }
    Ok(a.report())
}

/// Starts the app anew, with what was found or chosen.
#[tauri::command]
pub async fn access_restart(app: AppHandle) -> Result<(), String> {
    std::env::set_var(RESTARTED, "1");
    if let Some(e) = app.try_state::<crate::engine::NativeEngine>() { crate::engine::stop_all(&e); }
    crate::say_goodbye(&app);
    app.request_restart();
    Ok(())
}

/// Is a proxy set in Windows (an address or a setup script)? The windows would use it by themselves.
#[cfg(windows)]
fn system_proxy() -> bool {
    use windows::core::{w, PCWSTR};
    use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_DWORD, RRF_RT_REG_SZ};
    let key = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings");
    let (mut on, mut size) = (0u32, 4u32);
    let read = unsafe { RegGetValueW(HKEY_CURRENT_USER, key, w!("ProxyEnable"), RRF_RT_REG_DWORD, None, Some(&mut on as *mut u32 as *mut _), Some(&mut size)) };
    let mut len = 0u32;
    let script = |name: PCWSTR, len: &mut u32| unsafe { RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_SZ, None, None, Some(len)) };
    (read.is_ok() && on != 0) || (script(w!("AutoConfigURL"), &mut len).is_ok() && len > 2)
}
#[cfg(not(windows))]
fn system_proxy() -> bool {
    false
}

/// Waits until the browser processes that the last start of the app left behind have closed.
fn wait_for_browser(last_pid: u32, at_most: Duration) {
    let until = Instant::now() + at_most;
    while last_pid != 0 && last_pid != std::process::id() && has_browser(last_pid) && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(100));
    }
}
#[cfg(windows)]
fn has_browser(parent: u32) -> bool {
    use windows::Win32::Foundation::CloseHandle;
    use windows::Win32::System::Diagnostics::ToolHelp::{CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS};
    unsafe {
        let Ok(all) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return false };
        let mut p = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut found = false;
        let mut more = Process32FirstW(all, &mut p).is_ok();
        while more && !found {
            let end = p.szExeFile.iter().position(|c| *c == 0).unwrap_or(p.szExeFile.len());
            found = p.th32ParentProcessID == parent && String::from_utf16_lossy(&p.szExeFile[..end]).eq_ignore_ascii_case("msedgewebview2.exe");
            more = Process32NextW(all, &mut p).is_ok();
        }
        let _ = CloseHandle(all);
        found
    }
}
#[cfg(not(windows))]
fn has_browser(_parent: u32) -> bool {
    false
}

#[cfg(test)]
mod tests {
    use super::*;
    use site_access::Way;
    const HELPED: Found = Found::Closed { way: Some(Way::Both), covers: true };

    #[test]
    fn what_settings_say() {
        assert_eq!(state_of(Found::Open, false), "open");
        assert_eq!(state_of(Found::Open, true), "spare");
        assert_eq!(state_of(HELPED, true), "helped");
        assert_eq!(state_of(HELPED, false), "restart");
        assert_eq!(state_of(Found::Closed { way: None, covers: false }, true), "nothing");
        assert_eq!(state_of(Found::Offline, true), "offline");
    }
    #[test]
    fn where_a_start_begins() {
        assert_eq!(first_state(Mode::Off, false, false, false), "off");
        assert_eq!(first_state(Mode::Auto, true, false, false), "proxy");
        assert_eq!(first_state(Mode::Auto, false, false, false), "checking");
        assert_eq!(first_state(Mode::Always, true, true, true), "checking");
        assert_eq!(first_state(Mode::Auto, false, true, false), "failed", "wanted, but the go-between did not start: no restart in a circle");
    }
    /// The first start after an update with other flags must wait for the browser of the old version, the next one must not.
    #[test]
    fn new_flags_are_noticed_once() {
        let dir = std::env::temp_dir().join(format!("sq-flags-{}", std::process::id()));
        let file = dir.join("access.txt");
        let start = || decide(Arc::new(Doors::real()), Some(file.clone()), false).flags_changed;
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(&file, "mode=auto\nway=\nopened=0\nport=0\nlast_port=0\nlast_pid=4\n").unwrap();        // as 0.15.0 left it
        assert_eq!((start(), start()), (true, false));
        let kept = Memory::parse(&std::fs::read_to_string(&file).unwrap());
        assert_eq!(kept.last_flags, mark(crate::BROWSER_ARGS));
        std::fs::write(&file, Memory { last_flags: mark("--other"), ..kept }.text()).unwrap();
        assert_eq!((start(), start()), (true, false));
        let _ = std::fs::remove_dir_all(&dir);
    }
    #[test]
    fn when_a_restart_is_needed() {
        assert!(pending(Mode::Off, true, "off") && !pending(Mode::Off, false, "off"));
        assert!(pending(Mode::Always, false, "open") && !pending(Mode::Always, true, "helped") && !pending(Mode::Always, false, "failed"));
        assert!(pending(Mode::Auto, false, "restart") && !pending(Mode::Auto, false, "open") && !pending(Mode::Auto, true, "helped"));
    }
    /// The player's own downloads pass through the go-between, and other ports do not. Needs the internet: cargo test -- --ignored
    #[test]
    #[ignore = "needs the internet"]
    fn the_player_downloads_through_the_go_between() {
        use native_engine::{fetch::{Fetcher, HttpFetcher}, retry::RetryPolicy};
        for way in [Way::Both, Way::Late] {
            let r = Relay::start(Arc::new(Doors::real()), way, 0).unwrap();
            let f = HttpFetcher::through(&RetryPolicy::default(), Some(r.port()));
            for i in 0..3 {
                let page = f.get("https://soundcloud.com/").unwrap_or_else(|e| panic!("{way:?} {i}: {e:?}"));
                assert!(page.len() > 50_000 && String::from_utf8_lossy(&page).contains("SoundCloud"));
            }
            assert!(f.get("http://soundcloud.com/").is_err(), "not https");
        }
        // nobody listens there: the player must not go around the go-between in silence
        assert!(HttpFetcher::through(&RetryPolicy::default(), Some(9)).get("https://soundcloud.com/").is_err());
    }

    /// The whole story on the real internet behind the pretend provider of the first report. cargo test -- --ignored
    #[test]
    #[ignore = "needs the internet"]
    fn from_a_closed_network_to_an_open_one() {
        use site_access::world::{real, Reads};
        let dir = std::env::temp_dir().join(format!("sq-access-{}", std::process::id()));
        let file = dir.join("SoundQuar").join("access.txt");
        let closed = || real(Reads::Either, &["soundcloud.com", "i1.sndcdn.com"], |_| false);
        // one start of the app: how it began, what the look found, how long the start itself took
        let go = |doors: Arc<Doors>, proxy: bool| {
            let t = Instant::now();
            let a = decide(doors, Some(file.clone()), proxy);
            let took = t.elapsed();
            let app = tauri::test::mock_app();
            app.manage(a);
            let h = app.handle().clone();
            let first = h.state::<Access>().report();
            watch(&h);
            while h.state::<Access>().looking.load(Ordering::SeqCst) { std::thread::sleep(Duration::from_millis(10)); }
            println!("{first:?}\n  -> {:?}, start took {took:?}", h.state::<Access>().report());
            (first, h.state::<Access>().report(), port(&h), took)
        };
        let kept = || Memory::parse(&std::fs::read_to_string(&file).unwrap());

        let (first, last, port1, took) = go(closed(), false);
        assert_eq!((first.state, first.active, port1), ("checking", false, None), "nothing is started before it is needed");
        assert_eq!((last.state, last.active, last.pending, last.auto), ("restart", false, true, true));
        assert!(took < Duration::from_millis(50), "{took:?}");
        assert_eq!(kept().way, Some(Way::Both));
        let (first, last, port2, _) = go(closed(), false);
        assert_eq!((first.active, last.state, last.covers, last.pending), (true, "helped", true, false));
        assert!(port2.is_some());
        assert_eq!((kept().port, kept().last_port), (port2.unwrap(), port2.unwrap()));
        let (first, last, port3, _) = go(closed(), true);
        assert_eq!((first.state, last.state, port3), ("proxy", "proxy", None), "a system proxy is left alone, and nothing is looked for");
        for i in 0..3 {
            let (_, last, p, _) = go(Arc::new(Doors::real()), false);
            assert_eq!((last.state, p.is_some()), ("spare", true), "open start {i}");
        }
        let (first, last, p, took) = go(Arc::new(Doors::real()), false);
        assert_eq!((first.state, last.state, p), ("checking", "open", None), "the help is dropped after three open starts");
        assert!(took < Duration::from_millis(50), "{took:?}");
        let _ = std::fs::remove_dir_all(&dir);
    }
}

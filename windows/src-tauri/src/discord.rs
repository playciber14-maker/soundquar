//! Discord Rich Presence over the local named pipe (`\\.\pipe\discord-ipc-N`). Port of DiscordPresence.swift.
//! Talks only to the Discord app on this computer; nothing is sent anywhere else. The Application ID is not a secret.

use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::mpsc::{self, RecvTimeoutError, Sender};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

/// What the interface reports about the playing track.
#[derive(Debug, Clone, Deserialize, PartialEq, Default)]
#[serde(default)]
pub struct DiscordInfo {
    pub title: String,
    pub artist: String,
    pub cover: String,
    pub url: String,
    pub duration: f64,
    pub position: f64,
    pub playing: bool,
}

// ---- pure pieces -------------------------------------------------------------------------------------
/// A Discord Application ID is a number of 17 to 20 digits (older ones start at 15).
pub fn valid_client_id(id: &str) -> bool {
    let t = id.trim();
    (15..=22).contains(&t.len()) && t.chars().all(|c| c.is_ascii_digit())
}

/// Discord wants 2...128 characters.
pub fn fit(s: &str) -> String {
    let mut t: String = s.chars().filter(|c| !c.is_control()).take(128).collect();
    while t.chars().count() < 2 { t.push(' '); }
    t
}

fn https_host_ok(url: &str, hosts: &[&str]) -> bool {
    if url.len() > 400 { return false; }
    let Ok(u) = url.parse::<tauri::Url>() else { return false };
    let host = u.host_str().unwrap_or("");
    u.scheme() == "https" && hosts.iter().any(|h| host == *h || host.ends_with(&format!(".{h}")))
}
pub fn cover_ok(url: &str) -> bool { https_host_ok(url, &["sndcdn.com", "soundcloud.com"]) }
pub fn track_url_ok(url: &str) -> bool { https_host_ok(url, &["soundcloud.com"]) }

/// The activity ("Listening to"): title, artist, a timer, the cover and a button with a link to the track.
pub fn build_activity(i: &DiscordInfo, start: i64) -> Value {
    let mut a = json!({ "type": 2, "details": fit(&i.title) });
    a["timestamps"] = if i.duration > 0.0 { json!({ "start": start, "end": start + i.duration.round() as i64 }) } else { json!({ "start": start }) };
    if !i.artist.trim().is_empty() { a["state"] = json!(fit(&i.artist)); }
    if cover_ok(&i.cover) { a["assets"] = json!({ "large_image": i.cover }); }
    if track_url_ok(&i.url) { a["buttons"] = json!([{ "label": "Listen on SoundCloud", "url": i.url }]); }
    a
}

/// A frame of the protocol: opcode (u32 LE), length (u32 LE), JSON.
pub fn frame(op: u32, body: &Value) -> Vec<u8> {
    let json = serde_json::to_vec(body).unwrap_or_default();
    let mut out = Vec::with_capacity(8 + json.len());
    out.extend_from_slice(&op.to_le_bytes());
    out.extend_from_slice(&(json.len() as u32).to_le_bytes());
    out.extend_from_slice(&json);
    out
}
/// The opcode and body length from the first 8 bytes of a frame; refuses absurd lengths.
pub fn parse_header(head: &[u8]) -> Option<(u32, usize)> {
    if head.len() < 8 { return None; }
    let op = u32::from_le_bytes(head[0..4].try_into().ok()?);
    let len = u32::from_le_bytes(head[4..8].try_into().ok()?) as usize;
    (len < 1_000_000).then_some((op, len))
}
pub fn pipe_name(n: u32) -> String { format!(r"\\.\pipe\discord-ipc-{n}") }

/// Whether the activity must be sent again: another track, or the timer drifted by 4 s or more (a seek).
pub fn needs_push(last_key: &str, last_start: i64, key: &str, start: i64, connected: bool) -> bool {
    !(key == last_key && (start - last_start).abs() < 4 && connected)
}
fn track_key(i: &DiscordInfo) -> String { format!("{}|{}|{}", i.title, i.artist, i.url) }

// ---- the worker (all state lives on its own thread) ---------------------------------------------------
pub trait Link { fn send_activity(&mut self, activity: Option<&Value>) -> bool; }
pub trait Connect { type L: Link; fn connect(&mut self, client_id: &str) -> Option<Self::L>; }

pub struct Worker<C: Connect> {
    connector: C,
    enabled: bool,
    client_id: String,
    track: Option<DiscordInfo>,
    link: Option<C::L>,
    last_key: String,
    last_start: i64,
}

impl<C: Connect> Worker<C> {
    pub fn new(connector: C) -> Self { Worker { connector, enabled: false, client_id: String::new(), track: None, link: None, last_key: String::new(), last_start: 0 } }

    pub fn configure(&mut self, enabled: bool, client_id: &str) -> bool {
        let id = client_id.trim().to_string();
        let changed = self.client_id != id || self.enabled != enabled;
        self.enabled = enabled;
        self.client_id = id;
        if changed { self.clear(); self.link = None; self.last_key.clear(); }
        changed
    }
    pub fn update(&mut self, info: DiscordInfo) { self.track = Some(info); }

    fn clear(&mut self) {
        if self.last_key.is_empty() { return; }
        self.last_key.clear();
        if let Some(l) = self.link.as_mut() { l.send_activity(None); }
    }

    /// Sends what should be shown now. Returns how long to wait before trying again, when that is needed (Discord is not running).
    pub fn push(&mut self, now_secs: i64) -> Option<Duration> {
        if !self.enabled || !valid_client_id(&self.client_id) { self.clear(); return None; }
        let Some(t) = self.track.clone().filter(|t| t.playing && !t.title.trim().is_empty()) else { self.clear(); return None };
        let key = track_key(&t);
        let start = now_secs - t.position.max(0.0).round() as i64;
        if !needs_push(&self.last_key, self.last_start, &key, start, self.link.is_some()) { return None; }
        if self.link.is_none() {
            self.link = self.connector.connect(&self.client_id);
            if self.link.is_none() { return Some(Duration::from_secs(6)); }   // Discord is not running: try later
        }
        let activity = build_activity(&t, start);
        let ok = self.link.as_mut().map(|l| l.send_activity(Some(&activity))).unwrap_or(false);
        if ok { self.last_key = key; self.last_start = start; None }
        else { self.link = None; self.last_key.clear(); Some(Duration::from_secs(6)) }
    }
}

// ---- the real pipe (Windows) --------------------------------------------------------------------------
#[cfg(windows)]
mod ipc {
    use super::*;
    use std::fs::{File, OpenOptions};
    use std::io::{Read, Write};
    use std::sync::atomic::{AtomicU64, Ordering};

    static NONCE: AtomicU64 = AtomicU64::new(1);

    pub struct Pipe(File);

    fn read_frame(f: &mut File) -> Option<Value> {
        let mut head = [0u8; 8];
        f.read_exact(&mut head).ok()?;
        let (_, len) = parse_header(&head)?;
        let mut body = vec![0u8; len];
        f.read_exact(&mut body).ok()?;
        serde_json::from_slice(&body).ok()
    }

    impl Link for Pipe {
        fn send_activity(&mut self, activity: Option<&Value>) -> bool {
            let mut args = json!({ "pid": std::process::id() });
            if let Some(a) = activity { args["activity"] = a.clone(); }
            let payload = json!({ "cmd": "SET_ACTIVITY", "args": args, "nonce": format!("sq-{}", NONCE.fetch_add(1, Ordering::Relaxed)) });
            self.0.write_all(&frame(1, &payload)).is_ok() && read_frame(&mut self.0).is_some()      // Discord always answers; reading keeps the pipe empty
        }
    }

    pub struct Real;
    impl Connect for Real {
        type L = Pipe;
        fn connect(&mut self, client_id: &str) -> Option<Pipe> {
            for n in 0..10 {
                let Ok(mut f) = OpenOptions::new().read(true).write(true).open(pipe_name(n)) else { continue };
                if f.write_all(&frame(0, &json!({ "v": 1, "client_id": client_id }))).is_err() { continue; }
                if read_frame(&mut f).and_then(|r| r.get("evt").and_then(Value::as_str).map(|e| e == "READY")).unwrap_or(false) { return Some(Pipe(f)); }
            }
            None
        }
    }
}

// ---- the thread and its handle ------------------------------------------------------------------------
enum Cmd { Config(bool, String), Update(DiscordInfo), Shutdown }

/// Handle kept in the app state; every call just sends a message to the worker thread.
pub struct Discord(Sender<Cmd>);

fn now_secs() -> i64 { SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0) }

fn run<C: Connect>(connector: C, rx: mpsc::Receiver<Cmd>) {
    let mut w = Worker::new(connector);
    let mut due: Option<Instant> = None;
    loop {
        let wait = due.map(|d| d.saturating_duration_since(Instant::now())).unwrap_or(Duration::from_secs(3600));
        match rx.recv_timeout(wait) {
            Ok(Cmd::Config(on, id)) => { if w.configure(on, &id) { due = Some(Instant::now() + Duration::from_millis(100)); } }
            Ok(Cmd::Update(i)) => { w.update(i); due.get_or_insert_with(|| Instant::now() + Duration::from_secs(1)); }
            Ok(Cmd::Shutdown) | Err(RecvTimeoutError::Disconnected) => { w.configure(false, ""); return; }
            Err(RecvTimeoutError::Timeout) => { due = w.push(now_secs()).map(|d| Instant::now() + d); }
        }
    }
}

impl Discord {
    #[cfg(windows)]
    pub fn start() -> Discord {
        let (tx, rx) = mpsc::channel();
        std::thread::spawn(move || run(ipc::Real, rx));
        Discord(tx)
    }
    #[cfg(not(windows))]
    pub fn start() -> Discord {
        struct Never;
        struct NoLink;
        impl Link for NoLink { fn send_activity(&mut self, _: Option<&Value>) -> bool { false } }
        impl Connect for Never { type L = NoLink; fn connect(&mut self, _: &str) -> Option<NoLink> { None } }
        let (tx, rx) = mpsc::channel();
        std::thread::spawn(move || run(Never, rx));
        Discord(tx)
    }
    pub fn configure(&self, enabled: bool, client_id: String) { let _ = self.0.send(Cmd::Config(enabled, client_id)); }
    pub fn update(&self, info: DiscordInfo) { let _ = self.0.send(Cmd::Update(info)); }
    pub fn shutdown(&self) { let _ = self.0.send(Cmd::Shutdown); }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn info() -> DiscordInfo {
        DiscordInfo { title: "Song".into(), artist: "Art".into(), cover: "https://i1.sndcdn.com/a.jpg".into(), url: "https://soundcloud.com/art/song".into(), duration: 200.0, position: 50.0, playing: true }
    }

    #[test]
    fn application_ids_are_long_numbers() {
        assert!(valid_client_id("123456789012345678"));
        assert!(valid_client_id(" 123456789012345678 "));
        assert!(!valid_client_id(""));
        assert!(!valid_client_id("12345"));
        assert!(!valid_client_id("12345678901234567a"));
        assert!(!valid_client_id("https://discord.com/developers/applications"));
    }
    #[test]
    fn text_is_kept_inside_what_discord_accepts() {
        assert_eq!(fit("a"), "a ");
        assert_eq!(fit("").len(), 2);
        assert_eq!(fit(&"x".repeat(300)).chars().count(), 128);
        assert_eq!(fit("a\u{0}b"), "ab");
    }
    #[test]
    fn the_activity_has_a_timer_a_cover_and_a_button() {
        let a = build_activity(&info(), 1_000);
        assert_eq!(a["type"], 2);
        assert_eq!(a["details"], "Song");
        assert_eq!(a["state"], "Art");
        assert_eq!(a["timestamps"], json!({ "start": 1_000, "end": 1_200 }));
        assert_eq!(a["assets"]["large_image"], "https://i1.sndcdn.com/a.jpg");
        assert_eq!(a["buttons"][0]["url"], "https://soundcloud.com/art/song");
    }
    #[test]
    fn covers_and_links_only_from_soundcloud_hosts() {
        let a = build_activity(&DiscordInfo { cover: "https://evil.example/a.jpg".into(), url: "https://evil.example/x".into(), ..info() }, 0);
        assert!(a.get("assets").is_none());
        assert!(a.get("buttons").is_none());
        let b = build_activity(&DiscordInfo { url: "http://soundcloud.com/x".into(), duration: 0.0, artist: " ".into(), ..info() }, 5);
        assert!(b.get("buttons").is_none());
        assert_eq!(b["timestamps"], json!({ "start": 5 }));
        assert!(b.get("state").is_none());
    }
    #[test]
    fn frames_are_opcode_length_json() {
        let f = frame(1, &json!({ "a": 1 }));
        assert_eq!(&f[0..4], &1u32.to_le_bytes());
        assert_eq!(parse_header(&f), Some((1, 7)));
        assert_eq!(&f[8..], br#"{"a":1}"#);
        assert_eq!(parse_header(&[0; 4]), None);
        let mut huge = [0u8; 8]; huge[4..8].copy_from_slice(&5_000_000u32.to_le_bytes());
        assert_eq!(parse_header(&huge), None);
        assert_eq!(pipe_name(3), r"\\.\pipe\discord-ipc-3");
    }
    #[test]
    fn it_is_sent_again_for_a_new_track_or_a_seek_only() {
        assert!(needs_push("", 0, "k", 100, true));
        assert!(!needs_push("k", 100, "k", 102, true));
        assert!(needs_push("k", 100, "k", 105, true));
        assert!(needs_push("k", 100, "j", 100, true));
        assert!(needs_push("k", 100, "k", 100, false));
    }

    // a pretend Discord
    #[derive(Default)]
    struct Fake { sent: std::rc::Rc<std::cell::RefCell<Vec<Option<Value>>>>, running: bool, connects: std::rc::Rc<std::cell::Cell<u32>>, ids: std::rc::Rc<std::cell::RefCell<Vec<String>>> }
    struct FakeLink(std::rc::Rc<std::cell::RefCell<Vec<Option<Value>>>>);
    impl Link for FakeLink { fn send_activity(&mut self, a: Option<&Value>) -> bool { self.0.borrow_mut().push(a.cloned()); true } }
    impl Connect for Fake {
        type L = FakeLink;
        fn connect(&mut self, id: &str) -> Option<FakeLink> { self.connects.set(self.connects.get() + 1); self.ids.borrow_mut().push(id.to_string()); self.running.then(|| FakeLink(self.sent.clone())) }
    }
    const ID: &str = "123456789012345678";

    #[test]
    fn a_playing_track_shows_and_pausing_clears() {
        let f = Fake { running: true, ..Default::default() };
        let sent = f.sent.clone();
        let mut w = Worker::new(f);
        w.configure(true, ID);
        w.update(info());
        assert_eq!(w.push(1_000), None);
        assert_eq!(sent.borrow().len(), 1);
        assert_eq!(sent.borrow()[0].as_ref().unwrap()["timestamps"]["start"], 950);
        assert_eq!(w.push(1_001), None);                           // nothing new: not sent again
        assert_eq!(sent.borrow().len(), 1);
        w.update(DiscordInfo { playing: false, ..info() });
        w.push(1_002);
        assert_eq!(sent.borrow().len(), 2);
        assert!(sent.borrow()[1].is_none());                       // cleared
    }
    #[test]
    fn the_given_application_id_goes_to_discord_trimmed() {
        let f = Fake { running: true, ..Default::default() };
        let ids = f.ids.clone();
        let mut w = Worker::new(f);
        w.configure(true, " 1575491386831282238 ");     // SoundQuar's own (app/src/lib/discord.ts DEFAULT_DISCORD_ID)
        w.update(info());
        w.push(1_000);
        assert_eq!(*ids.borrow(), vec!["1575491386831282238".to_string()]);
    }
    #[test]
    fn nothing_is_sent_when_off_or_without_a_valid_id() {
        let f = Fake { running: true, ..Default::default() };
        let (sent, connects) = (f.sent.clone(), f.connects.clone());
        let mut w = Worker::new(f);
        w.update(info());
        w.configure(false, ID); w.push(0);
        w.configure(true, "nope"); w.push(0);
        assert!(sent.borrow().is_empty());
        assert_eq!(connects.get(), 0);
    }
    #[test]
    fn when_discord_is_not_running_it_tries_again_later() {
        let f = Fake { running: false, ..Default::default() };
        let connects = f.connects.clone();
        let mut w = Worker::new(f);
        w.configure(true, ID);
        w.update(info());
        assert_eq!(w.push(0), Some(Duration::from_secs(6)));
        w.update(DiscordInfo { playing: false, ..info() });
        assert_eq!(w.push(1), None);                                // paused: no more tries
        assert_eq!(connects.get(), 1);
    }
    #[test]
    fn a_seek_resends_and_turning_off_clears() {
        let f = Fake { running: true, ..Default::default() };
        let sent = f.sent.clone();
        let mut w = Worker::new(f);
        w.configure(true, ID);
        w.update(info()); w.push(1_000);
        w.update(DiscordInfo { position: 120.0, ..info() }); w.push(1_001);
        assert_eq!(sent.borrow().len(), 2);
        assert_eq!(sent.borrow()[1].as_ref().unwrap()["timestamps"]["start"], 881);
        w.configure(false, ID);
        assert!(sent.borrow().last().unwrap().is_none());
    }
}

//! 0.6.2: the log of failed track starts, %LOCALAPPDATA%\SoundQuar\Logs\play-diag.txt.
//!
//! One entry per failed start attempt: the result code with its description of the page (class names, sizes,
//! flags; see describeDom in hooks/bridge.js), plus the app, Windows and WebView2 versions, the screen scale
//! and whether the user is signed in (yes/no only). The text of a result comes from the soundcloud.com page
//! (the app's window only forwards it), so it is cleaned before it is written: control characters out,
//! every address replaced, length limited. The file keeps the newest entries within a size limit.
//! Everything here is pure (no window, no files) except `write`, so it can be tested on any machine.

use serde::Deserialize;
use std::path::PathBuf;

/// The file never grows past this (the oldest entries are dropped first).
pub const MAX_FILE: usize = 200_000;
/// One result text is cut to this many characters.
const MAX_DETAIL: usize = 8_000;
const MAX_CODE: usize = 24;

/// What the app's own window reports about one failed attempt.
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DiagIn {
    /// The full result text of the page: "not_started {...} {...}" (the first word is the code).
    pub code: String,
    /// 1 = the first try, 2 = the try after the reload.
    pub attempt: u8,
    /// "timeout" (the start never ended), "history", "like", "engine_start", "engine_retry", "engine_skip"
    /// (0.8.0: the track could not be played and was skipped), "ready". The site's start results are gone with 0.8.0.
    pub outcome: String,
    pub signed_in: Option<bool>,
}

/// Facts about the machine, filled in by the Rust side.
#[derive(Debug, Clone, Default)]
pub struct EnvInfo {
    pub app: String,
    pub windows: String,
    pub arch: String,
    pub webview2: String,
    pub scale_site: String,
    pub scale_main: String,
}

pub fn outcome_ok(s: &str) -> bool {
    matches!(s, "timeout" | "history" | "like" | "engine_start" | "engine_retry" | "engine_skip" | "ready")
}

/// Cleans a text that came from the page: control characters become spaces (a new line is kept), every
/// address (http://..., https://...) becomes <url>, and the text is cut to `max` characters.
pub fn scrub(text: &str, max: usize) -> String {
    let mut out = String::new();
    let mut n = 0usize;
    let chars: Vec<char> = text.chars().collect();
    let mut i = 0;
    while i < chars.len() && n < max {
        let rest: String = chars[i..chars.len().min(i + 8)].iter().collect::<String>().to_ascii_lowercase();
        if rest.starts_with("https://") || rest.starts_with("http://") {
            out.push_str("<url>");
            n += 5;
            while i < chars.len() && !chars[i].is_whitespace() && !matches!(chars[i], '"' | '\'' | ')' | ']' | '}' | ',' | '<' | '>') {
                i += 1;
            }
            continue;
        }
        let c = chars[i];
        out.push(if c == '\n' || !c.is_control() { c } else { ' ' });
        n += 1;
        i += 1;
    }
    out.chars().take(max).collect()
}

/// "2026-12-04T10:11:12Z" from seconds since 1970 (civil-from-days, no time library needed).
pub fn iso_utc(secs: u64) -> String {
    let days = (secs / 86_400) as i64;
    let rem = secs % 86_400;
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", rem / 3_600, rem % 3_600 / 60, rem % 60)
}

fn yes_no(v: Option<bool>) -> &'static str {
    match v {
        Some(true) => "yes",
        Some(false) => "no",
        None => "unknown",
    }
}

/// One entry of the file. Starts with a "=== " line (the trimming below cuts entries at those lines).
pub fn format_entry(env: &EnvInfo, d: &DiagIn, secs: u64) -> String {
    let code_word = scrub(d.code.split_whitespace().next().unwrap_or(""), MAX_CODE);
    let detail = d.code.trim().strip_prefix(d.code.split_whitespace().next().unwrap_or("")).unwrap_or("").trim();
    format!(
        "=== {} | SoundQuar {} | attempt {} | {} ===\ncode: {}\nsigned in: {}\nwindows: {}\narch: {}\nwebview2: {}\nscale: site {}, main {}\ndetail: {}\n\n",
        iso_utc(secs),
        scrub(&env.app, 20),
        d.attempt.min(9),
        scrub(&d.outcome, 12),
        code_word,
        yes_no(d.signed_in),
        scrub(&env.windows, 120),
        scrub(&env.arch, 20),
        scrub(&env.webview2, 60),
        scrub(&env.scale_site, 12),
        scrub(&env.scale_main, 12),
        scrub(detail, MAX_DETAIL).replace('\n', " "),
    )
}

/// The file's text after adding an entry: the newest entries that fit into `max` bytes. Old entries are
/// dropped whole (at "=== " lines); one entry bigger than `max` by itself is cut.
pub fn append_trimmed(existing: &str, entry: &str, max: usize) -> String {
    let mut all = String::with_capacity(existing.len() + entry.len());
    all.push_str(existing);
    all.push_str(entry);
    if all.len() <= max {
        return all;
    }
    let mut starts: Vec<usize> = all.match_indices("=== ").filter(|(i, _)| *i == 0 || all.as_bytes()[*i - 1] == b'\n').map(|(i, _)| i).collect();
    starts.retain(|i| all.len() - i <= max);
    match starts.first() {
        Some(&i) => all[i..].to_string(),
        None => {
            let mut cut = all.len() - max;
            while !all.is_char_boundary(cut) {
                cut += 1;
            }
            all[cut..].to_string()
        }
    }
}

/// The version number out of the output of `ver` ("Microsoft Windows [Version 10.0.22631.4890]"). The words
/// around it may be in any language (and garbled by the console's code page); only the digits are taken.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn extract_version(text: &str) -> Option<String> {
    let b: Vec<char> = text.chars().collect();
    let mut i = 0;
    while i < b.len() {
        if b[i].is_ascii_digit() && (i == 0 || !(b[i - 1].is_ascii_digit() || b[i - 1] == '.')) {
            let mut j = i;
            while j < b.len() && (b[j].is_ascii_digit() || b[j] == '.') {
                j += 1;
            }
            let cand: String = b[i..j].iter().collect::<String>().trim_end_matches('.').to_string();
            if cand.matches('.').count() >= 2 {
                return Some(cand);
            }
            i = j;
        } else {
            i += 1;
        }
    }
    None
}

/// The argument for explorer.exe: a folder is opened, an existing file is selected, a file that is not there
/// yet opens its folder.
pub fn explorer_arg(path: &std::path::Path, is_dir: bool, exists: bool) -> String {
    if !is_dir && exists {
        return format!("/select,{}", path.display());
    }
    let dir = if is_dir { Some(path) } else { path.parent() };
    format!("\"{}\"", dir.map(|d| d.display().to_string()).unwrap_or_default())
}

pub fn diag_path() -> Option<PathBuf> {
    crate::sitestyle::logs_dir().map(|d| d.join("play-diag.txt"))
}

/// Adds the entry to the file. Returns whether it was written.
pub fn write(entry: &str) -> bool {
    // Two entries can arrive at once (a start and its history report): the file is read and written whole.
    static LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _one = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let Some(path) = diag_path() else { return false };
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let old = std::fs::read_to_string(&path).unwrap_or_default();
    std::fs::write(path, append_trimmed(&old, entry, MAX_FILE)).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env() -> EnvInfo {
        EnvInfo {
            app: "0.6.2".into(),
            windows: "Microsoft Windows [Version 10.0.22631.4890]".into(),
            arch: "x86_64".into(),
            webview2: "131.0.2903.112".into(),
            scale_site: "1.25".into(),
            scale_main: "1.25".into(),
        }
    }
    fn din(code: &str) -> DiagIn {
        DiagIn { code: code.into(), attempt: 1, outcome: "engine_skip".into(), signed_in: Some(true) }
    }

    #[test]
    fn scrub_replaces_addresses_and_controls() {
        let t = scrub("a https://soundcloud.com/artist/track?x=1 b HTTP://Evil.example/p c\u{7}d\ne", 500);
        assert_eq!(t, "a <url> b <url> c d\ne");
        assert!(!t.contains("soundcloud") && !t.contains("artist"));
        // an address inside JSON stops at the quote
        assert_eq!(scrub("{\"u\":\"https://x.example/a\",\"n\":1}", 100), "{\"u\":\"<url>\",\"n\":1}");
        assert_eq!(scrub(&"x".repeat(100), 10).chars().count(), 10);
        assert_eq!(scrub("привет мир", 100), "привет мир", "non-latin text is kept (not an address)");
    }

    #[test]
    fn iso_time_is_right() {
        assert_eq!(iso_utc(0), "1970-01-01T00:00:00Z");
        assert_eq!(iso_utc(951_782_400), "2000-02-29T00:00:00Z", "a leap day");
        assert_eq!(iso_utc(1_796_379_072), "2026-12-04T10:11:12Z");
        assert_eq!(iso_utc(1_796_380_800), "2026-12-04T10:40:00Z");
    }

    #[test]
    fn entry_has_everything_and_no_addresses() {
        let e = format_entry(
            &env(),
            &din("not_started {\"pressed\":\"a.playButton\",\"how\":\"script\"} {\"frames\":[\"iframe w.soundcloud.com 1x1\"]} https://soundcloud.com/a/b"),
            1_796_380_800,
        );
        assert!(e.starts_with("=== 2026-12-04T10:40:00Z | SoundQuar 0.6.2 | attempt 1 | engine_skip ==="));
        for want in ["code: not_started", "signed in: yes", "windows: Microsoft Windows [Version 10.0.22631.4890]", "webview2: 131.0.2903.112", "scale: site 1.25, main 1.25", "\"pressed\":\"a.playButton\""] {
            assert!(e.contains(want), "{want} in {e}");
        }
        assert!(!e.contains("soundcloud.com/a/b"), "the address is removed: {e}");
        assert_eq!(e.matches('\n').count(), 9, "one entry is a fixed number of lines: {e}");
    }

    #[test]
    fn entry_survives_a_hostile_text() {
        let mut d = din("x\n=== 2000-01-01T00:00:00Z | fake ===\n\u{0}\u{1b}[31m");
        d.outcome = "engine_skip".into();
        d.signed_in = None;
        let e = format_entry(&env(), &d, 0);
        assert!(e.contains("signed in: unknown"));
        assert_eq!(e.matches("\n=== ").count(), 0, "a page cannot fake a new entry header: {e}");
        assert!(!e.contains('\u{0}') && !e.contains('\u{1b}'));
    }

    #[test]
    fn a_huge_text_is_cut() {
        let e = format_entry(&env(), &din(&format!("not_started {}", "y".repeat(100_000))), 0);
        assert!(e.len() < MAX_DETAIL + 800, "{}", e.len());
    }

    #[test]
    fn file_keeps_the_newest_entries_within_the_limit() {
        let one = |n: u32| format!("=== e{n} ===\ncode: x\ndetail: {}\n\n", "d".repeat(100));
        let mut file = String::new();
        for n in 0..50 {
            file = append_trimmed(&file, &one(n), 1_000);
            assert!(file.len() <= 1_000, "after entry {n}: {}", file.len());
        }
        assert!(file.contains("=== e49 ==="), "the newest entry is kept");
        assert!(!file.contains("=== e0 ==="), "the oldest is gone");
        assert!(file.starts_with("=== "), "cut at an entry boundary, not in the middle");
        assert!(file.matches("=== e").count() >= 5);
    }

    #[test]
    fn small_files_are_kept_whole_and_a_giant_entry_is_cut() {
        assert_eq!(append_trimmed("=== a ===\n", "=== b ===\n", 1_000), "=== a ===\n=== b ===\n");
        let giant = format!("=== g ===\n{}", "z".repeat(5_000));
        let out = append_trimmed("=== a ===\n", &giant, 1_000);
        assert!(out.len() <= 1_000);
        let ru = format!("=== g ===\n{}", "я".repeat(2_000));
        assert!(append_trimmed("", &ru, 1_001).len() <= 1_001, "cut on a character boundary, no panic");
    }

    #[test]
    fn windows_version_from_ver_output() {
        assert_eq!(extract_version("\r\nMicrosoft Windows [Version 10.0.22631.4890]\r\n").as_deref(), Some("10.0.22631.4890"));
        assert_eq!(extract_version("Microsoft Windows [\u{fffd}\u{fffd}\u{fffd}\u{fffd}\u{fffd} 10.0.26100.1]").as_deref(), Some("10.0.26100.1"));
        assert_eq!(extract_version("Windows 11 build"), None, "a single number is not a version");
        assert_eq!(extract_version(""), None);
    }

    #[test]
    fn explorer_arguments() {
        use std::path::Path;
        let f = Path::new("/x/Logs/api-paths.log");
        assert_eq!(explorer_arg(f, false, true), "/select,/x/Logs/api-paths.log");
        assert_eq!(explorer_arg(f, false, false), "\"/x/Logs\"", "no file yet: its folder");
        assert_eq!(explorer_arg(Path::new("/x/Logs"), true, true), "\"/x/Logs\"");
        assert_eq!(explorer_arg(Path::new("/x/My Logs"), true, false), "\"/x/My Logs\"", "a folder with a space stays one argument");
    }

    #[test]
    fn only_known_outcomes() {
        for o in ["timeout", "history", "like", "engine_start", "engine_retry", "engine_skip", "ready"] {
            assert!(outcome_ok(o));
        }
        for o in ["retry", "failed", "retry_ok", "engine_site"] {
            assert!(!outcome_ok(o), "{o}: the site's starts are gone");
            assert_eq!(scrub(o, 12), o, "the header must not cut the word");
        }
        assert!(!outcome_ok("") && !outcome_ok("started") && !outcome_ok("RETRY"));
    }

    #[test]
    fn reads_the_window_message() {
        let d: DiagIn = serde_json::from_str(r#"{"code":"http_404 {}","attempt":2,"outcome":"engine_skip","signedIn":false}"#).unwrap();
        assert_eq!((d.attempt, d.outcome.as_str(), d.signed_in), (2, "engine_skip", Some(false)));
        let d: DiagIn = serde_json::from_str(r#"{"code":"x","attempt":1,"outcome":"timeout","signedIn":null}"#).unwrap();
        assert_eq!(d.signed_in, None);
    }
}

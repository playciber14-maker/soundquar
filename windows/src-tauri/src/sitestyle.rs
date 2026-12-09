//! W6f: the look of soundcloud.com in the site window (stylesheet pushed by the app's own window), the user's own CSS
//! file and the API path log. The site page can reach none of this: only the app's own window has these commands
//! (the one exception is the log line the page posts through `sq_post`, which is checked here before it is written).

use serde_json::Value;
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

pub const MAX_CSS: usize = 200_000;
const MAX_LOG: u64 = 2_000_000;
const STARTER: &str = "/* Your own CSS for SoundCloud. Saved changes apply instantly.\n   The accent colour from Settings is available as var(--cumulus-accent). */\n\n";

#[derive(Default)]
pub struct SiteStyle {
    css: Mutex<(String, String)>,
    api_log: AtomicBool,
    seen: Mutex<HashSet<String>>,
}

impl SiteStyle {
    pub fn set_css(&self, page: String, frames: String) -> Result<(), String> {
        if page.len() > MAX_CSS || frames.len() > MAX_CSS {
            return Err("css_too_big".into());
        }
        *self.css.lock().map_err(|_| "lock")? = (page, frames);
        Ok(())
    }
    /// The script that applies the last stylesheet (None before the app sent one).
    pub fn apply_script(&self) -> Option<String> {
        let g = self.css.lock().ok()?;
        if g.0.is_empty() && g.1.is_empty() {
            return None;
        }
        Some(style_call(&g.0, &g.1))
    }
    pub fn set_api_log(&self, on: bool) {
        self.api_log.store(on, Ordering::SeqCst);
    }
    pub fn api_log_on(&self) -> bool {
        self.api_log.load(Ordering::SeqCst)
    }
    pub fn flag_script(&self) -> String {
        format!("window.__sqDebugApi = {};", self.api_log_on())
    }
    /// Writes one checked line of the API log (each call shape once). Returns whether a line was written.
    pub fn log_api(&self, payload: &Value) -> bool {
        if !self.api_log_on() {
            return false;
        }
        let Some(line) = api_log_line(payload) else { return false };
        if !self.seen.lock().map(|mut s| s.insert(line.clone())).unwrap_or(false) {
            return false;
        }
        append_log(&line)
    }
}

/// JS that hands the two stylesheets to the page hook (strings are escaped by serde_json).
pub fn style_call(page: &str, frames: &str) -> String {
    let p = serde_json::to_string(page).unwrap_or_else(|_| "\"\"".into());
    let f = serde_json::to_string(frames).unwrap_or_else(|_| "\"\"".into());
    format!("window.__sqApplyStyle && window.__sqApplyStyle({p}, {f});")
}

fn name_ok(s: &str, max: usize) -> bool {
    !s.is_empty() && s.len() <= max && s.chars().all(|c| c.is_ascii_alphanumeric() || "_-.[]".contains(c))
}

/// Scrubs a path: only letters, digits and `/ _ - . { } # ( ) , + :`; long numbers become {id}.
fn scrub_path(p: &str) -> Option<String> {
    if p.len() > 200 || !p.starts_with('/') && !p.is_empty() {
        return None;
    }
    let mut out = String::new();
    let b: Vec<char> = p.chars().collect();
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if c.is_ascii_digit() && matches!(out.chars().last(), Some('/') | Some(':')) {
            let mut j = i;
            while j < b.len() && b[j].is_ascii_digit() {
                j += 1;
            }
            if j - i >= 3 {
                out.push_str("{id}");
                i = j;
                continue;
            }
        }
        if !(c.is_ascii_alphanumeric() || "/_-.{}#(),+:".contains(c)) {
            return None;
        }
        out.push(c);
        i += 1;
    }
    Some(out)
}

/// One line of the log from a page message, or None if it does not look right. Only the method, host, path,
/// parameter NAMES, status and key names of the response are kept (never values, headers, cookies or tokens).
pub fn api_log_line(v: &Value) -> Option<String> {
    let method = v.get("method")?.as_str()?;
    if !name_ok(method, 8) {
        return None;
    }
    let host = v.get("host")?.as_str()?;
    if !(host == "soundcloud.com" || host.ends_with(".soundcloud.com")) || host.len() > 60 || !host.chars().all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-') {
        return None;
    }
    let path = scrub_path(v.get("path")?.as_str()?)?;
    let mut params: Vec<String> = v
        .get("params")
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(Value::as_str).filter(|s| name_ok(s, 40)).take(40).map(String::from).collect())
        .unwrap_or_default();
    params.sort();
    let status = v.get("status").and_then(Value::as_u64).filter(|s| *s < 1000).unwrap_or(0);
    let mut line = serde_json::json!({ "method": method, "host": host, "path": path, "params": params, "status": status });
    if let Some(shape) = v.get("shape").and_then(Value::as_str) {
        // the shape must itself be JSON made of key names and type names only
        if shape.len() <= 6000 && shape_ok(&serde_json::from_str::<Value>(shape).ok()?) {
            line["shape"] = Value::String(shape.to_string());
        }
    }
    serde_json::to_string(&line).ok()
}

/// A shape holds only type names ("string", "number", ...), "obj", arrays and objects of those.
fn shape_ok(v: &Value) -> bool {
    match v {
        Value::String(s) => matches!(s.as_str(), "string" | "number" | "boolean" | "undefined" | "object" | "obj" | "bigint"),
        Value::Array(a) => a.iter().all(shape_ok),
        Value::Object(o) => o.iter().all(|(k, v)| k.len() <= 80 && shape_ok(v)),
        _ => false,
    }
}

fn local_dir() -> Option<PathBuf> {
    std::env::var_os("LOCALAPPDATA").map(|b| PathBuf::from(b).join("SoundQuar"))
}
/// %LOCALAPPDATA%\SoundQuar\Logs: the API path log and the play diagnostics (play-diag.txt) live here.
pub fn logs_dir() -> Option<PathBuf> {
    local_dir().map(|d| d.join("Logs"))
}
pub fn log_path() -> Option<PathBuf> {
    logs_dir().map(|d| d.join("api-paths.log"))
}
fn append_log(line: &str) -> bool {
    use std::io::Write;
    let Some(path) = log_path() else { return false };
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    if std::fs::metadata(&path).map(|m| m.len() > MAX_LOG).unwrap_or(false) {
        return false;
    }
    std::fs::OpenOptions::new().create(true).append(true).open(path).and_then(|mut f| writeln!(f, "{line}")).is_ok()
}

pub fn custom_css_path() -> Option<PathBuf> {
    std::env::var_os("APPDATA").map(|b| PathBuf::from(b).join("SoundQuar").join("custom.css"))
}

/// The user's CSS file and when it last changed (milliseconds); the file is created with a short starter comment.
pub fn read_custom_css() -> Result<(String, u64), String> {
    let path = custom_css_path().ok_or("no_appdata")?;
    if !path.exists() {
        if let Some(d) = path.parent() {
            std::fs::create_dir_all(d).map_err(|e| e.to_string())?;
        }
        std::fs::write(&path, STARTER).map_err(|e| e.to_string())?;
    }
    let text = std::fs::read_to_string(&path).map_err(|e| e.to_string())?;
    Ok((text.chars().take(MAX_CSS).collect(), modified_ms(&path)))
}
pub fn write_custom_css(text: &str) -> Result<u64, String> {
    if text.len() > MAX_CSS {
        return Err("css_too_big".into());
    }
    let path = custom_css_path().ok_or("no_appdata")?;
    if let Some(d) = path.parent() {
        std::fs::create_dir_all(d).map_err(|e| e.to_string())?;
    }
    std::fs::write(&path, text).map_err(|e| e.to_string())?;
    Ok(modified_ms(&path))
}
fn modified_ms(p: &std::path::Path) -> u64 {
    std::fs::metadata(p)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn style_call_escapes_css() {
        let js = style_call("a{content:\"x\"}\n</style><script>1</script>", "");
        assert!(js.starts_with("window.__sqApplyStyle && window.__sqApplyStyle(\""));
        assert!(js.contains("\\n") && js.contains("\\\"x\\\""));
        assert!(!js.contains('\n'), "one line of JS");
    }

    #[test]
    fn css_is_size_limited_and_applied() {
        let s = SiteStyle::default();
        assert!(s.apply_script().is_none());
        assert!(s.set_css("a{}".into(), "b{}".into()).is_ok());
        assert!(s.apply_script().unwrap().contains("a{}"));
        assert!(s.set_css("x".repeat(MAX_CSS + 1), String::new()).is_err());
        assert!(s.apply_script().unwrap().contains("a{}"), "a refused stylesheet changes nothing");
    }

    #[test]
    fn log_line_keeps_only_names() {
        let v = json!({ "method": "GET", "host": "api-v2.soundcloud.com", "path": "/users/123456/likes", "status": 200,
                        "params": ["limit", "offset", "limit"], "shape": "{\"collection\":[{\"id\":\"number\",\"title\":\"string\"}]}" });
        let l = api_log_line(&v).unwrap();
        let o: Value = serde_json::from_str(&l).unwrap();
        assert_eq!(o["path"], "/users/{id}/likes");
        assert_eq!(o["params"], json!(["limit", "limit", "offset"]));
        assert_eq!(o["status"], 200);
        assert!(o["shape"].as_str().unwrap().contains("collection"));
    }

    #[test]
    fn log_line_refuses_values_and_foreign_hosts() {
        let base = json!({ "method": "GET", "host": "api-v2.soundcloud.com", "path": "/me", "status": 200, "params": [] });
        assert!(api_log_line(&base).is_some());
        let mut v = base.clone();
        v["host"] = json!("evil.example.com");
        assert!(api_log_line(&v).is_none(), "foreign host");
        v = base.clone();
        v["host"] = json!("api-v2.soundcloud.com.evil.com");
        assert!(api_log_line(&v).is_none(), "look-alike host");
        v = base.clone();
        v["path"] = json!("/search?q=secret value");
        assert!(api_log_line(&v).is_none(), "a query string in the path");
        v = base.clone();
        v["params"] = json!(["limit", "q=secret", "oauth token"]);
        assert_eq!(api_log_line(&v).map(|l| serde_json::from_str::<Value>(&l).unwrap()["params"].clone()), Some(json!(["limit"])), "only parameter NAMES");
        v = base.clone();
        v["shape"] = json!("{\"title\":\"Some real track title\"}");
        assert!(api_log_line(&v).unwrap().find("shape").is_none(), "a shape with real values is dropped");
    }

    #[test]
    fn log_is_off_until_enabled() {
        let s = SiteStyle::default();
        let v = json!({ "method": "GET", "host": "api-v2.soundcloud.com", "path": "/me", "status": 200, "params": [] });
        assert!(!s.log_api(&v));
        assert_eq!(s.flag_script(), "window.__sqDebugApi = false;");
        s.set_api_log(true);
        assert_eq!(s.flag_script(), "window.__sqDebugApi = true;");
    }
}

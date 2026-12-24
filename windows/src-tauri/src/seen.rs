//! Tells the page whether its window can be seen. WebView2 goes on drawing in a window that is minimised or hidden to the
//! tray (nobody tells it), so the page asks nothing and gets a "window-seen" event with true or false (app/src/lib/seen.ts):
//! moving backgrounds and the light table then stop until the window is back. Music is not touched.
use std::sync::atomic::{AtomicBool, Ordering};
use tauri::{AppHandle, Emitter, Manager};

pub const EVENT: &str = "window-seen";

/// What the page was told last.
pub struct Seen(AtomicBool);
impl Default for Seen {
    fn default() -> Self {
        Self(AtomicBool::new(true))
    }
}
impl Seen {
    /// Remembers the new answer; true when it differs from the last one.
    fn change(&self, now: bool) -> bool {
        self.0.swap(now, Ordering::Relaxed) != now
    }
}

/// A window that is minimised gets the size 0 x 0 on Windows, even before it says so itself.
pub fn in_sight(visible: bool, minimized: bool, size: Option<(u32, u32)>) -> bool {
    visible && !minimized && size != Some((0, 0))
}

/// Looks at the app's own window and tells its page when the answer has changed. Called after showing and hiding it and
/// when it changes its size or gets or loses the focus.
pub fn check(app: &AppHandle, size: Option<(u32, u32)>) {
    let (Some(w), Some(st)) = (app.get_webview_window("main"), app.try_state::<Seen>()) else { return };
    let now = in_sight(w.is_visible().unwrap_or(true), w.is_minimized().unwrap_or(false), size);
    if st.change(now) {
        let _ = app.emit_to("main", EVENT, now);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_window_is_in_sight_only_when_shown_and_not_minimized() {
        assert!(in_sight(true, false, None));
        assert!(in_sight(true, false, Some((1200, 800))));
        assert!(!in_sight(false, false, None)); // hidden to the tray
        assert!(!in_sight(true, true, None)); // minimised
        assert!(!in_sight(true, false, Some((0, 0)))); // being minimised
    }

    #[test]
    fn the_page_is_told_only_about_changes() {
        let s = Seen::default();
        assert!(!s.change(true));
        assert!(s.change(false));
        assert!(!s.change(false));
        assert!(s.change(true));
    }
}

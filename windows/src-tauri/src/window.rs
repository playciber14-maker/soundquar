//! Where the main window may sit. The window-state plugin brings back the last size and position;
//! if that place is no longer on any screen (another monitor was unplugged), the window is centered.

/// A rectangle in physical pixels: x, y, width, height.
pub type Rect = (i32, i32, i32, i32);

fn overlap(a: Rect, b: Rect) -> (i32, i32) {
    let w = (a.0 + a.2).min(b.0 + b.2) - a.0.max(b.0);
    let h = (a.1 + a.3).min(b.1 + b.3) - a.1.max(b.1);
    (w.max(0), h.max(0))
}

/// The window can be reached when its title strip (the top 40 px) shows at least 120 px of width on some screen.
pub fn reachable(window: Rect, screens: &[Rect]) -> bool {
    let strip = (window.0, window.1, window.2, 40.min(window.3));
    screens.iter().any(|s| {
        let (w, h) = overlap(strip, *s);
        w >= 120 && h >= 30
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    const SCREEN: Rect = (0, 0, 1920, 1080);

    #[test]
    fn a_window_on_screen_is_reachable() {
        assert!(reachable((100, 100, 1180, 780), &[SCREEN]));
        assert!(reachable((-50, 0, 1180, 780), &[SCREEN]));        // a little over the edge is fine
    }
    #[test]
    fn a_window_left_on_a_removed_monitor_is_not() {
        assert!(!reachable((2000, 100, 1180, 780), &[SCREEN]));    // right of the only screen
        assert!(!reachable((-20000, -20000, 1180, 780), &[SCREEN]));
        assert!(!reachable((100, 1060, 1180, 780), &[SCREEN]));    // title strip below the screen
    }
    #[test]
    fn a_second_screen_counts() {
        let two = [SCREEN, (1920, 0, 1920, 1080)];
        assert!(reachable((2200, 100, 1180, 780), &two));
    }
    #[test]
    fn only_a_sliver_is_not_enough() {
        assert!(!reachable((1900, 100, 1180, 780), &[SCREEN]));    // 20 px visible
        assert!(!reachable((100, 100, 1180, 780), &[]));           // no screens known: do not trust
    }
}

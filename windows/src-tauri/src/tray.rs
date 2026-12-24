//! The tray icon: show the window, play/pause, next, previous, the mini player, quit. The player commands (and the media keys,
//! media.rs) go to the app's own window, which plays everything with its own player (lib/keys.ts). Only five fixed names pass,
//! and they never reach the site page (0.8.0: the site never plays).

use std::sync::atomic::{AtomicBool, Ordering};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager};

/// "Closing the window hides it to the tray" (the app's own window sets it; off until it says so).
#[derive(Default)]
pub struct CloseToTray(pub AtomicBool);

impl CloseToTray {
    pub fn get(&self) -> bool { self.0.load(Ordering::Relaxed) }
    pub fn set(&self, on: bool) { self.0.store(on, Ordering::Relaxed) }
}

/// The player command a menu entry stands for.
pub fn command_for(id: &str) -> Option<&'static str> {
    match id {
        "toggle" => Some("toggle"),
        "next" => Some("next"),
        "previous" => Some("previous"),
        _ => None,
    }
}

/// The event the app's own window gets for a tray entry or a media key (App.tsx, lib/keys.ts).
pub const KEY_EVENT: &str = "player-key";

/// The player commands a tray entry or a media key may send (lib/keys.ts reads the same five).
pub fn is_key(name: &str) -> bool {
    matches!(name, "play" | "pause" | "toggle" | "next" | "previous")
}

/// A tray entry or a media key, to the app's own window only. Without it (it is never closed while the app runs) the key
/// does nothing: the site page is not a player any more.
pub(crate) fn run_command(app: &AppHandle, name: &str) {
    if !is_key(name) || app.get_webview_window("main").is_none() {
        return;
    }
    let _ = app.emit_to("main", KEY_EVENT, name);
}

/// Show the window if it is hidden or minimized, hide it if it is in front.
fn toggle_main(app: &AppHandle) {
    let Some(w) = app.get_webview_window("main") else { return };
    let showing = w.is_visible().unwrap_or(false) && !w.is_minimized().unwrap_or(false);
    if showing {
        let _ = w.hide();
        crate::seen::check(app, None);
    } else {
        crate::show_main(app);
    }
}

pub fn create(app: &AppHandle) -> tauri::Result<()> {
    let show = MenuItem::with_id(app, "show", "Показать SoundQuar", true, None::<&str>)?;
    let toggle = MenuItem::with_id(app, "toggle", "Играть / Пауза", true, None::<&str>)?;
    let next = MenuItem::with_id(app, "next", "Следующий", true, None::<&str>)?;
    let mini = MenuItem::with_id(app, "mini", "Мини-плеер", true, None::<&str>)?;
    let prev = MenuItem::with_id(app, "previous", "Предыдущий", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Выход", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&show, &PredefinedMenuItem::separator(app)?, &toggle, &next, &prev, &PredefinedMenuItem::separator(app)?, &mini, &PredefinedMenuItem::separator(app)?, &quit])?;
    let mut b = TrayIconBuilder::with_id("main")
        .tooltip("SoundQuar")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "show" => crate::show_main(app),
            "quit" => crate::quit(app),
            "mini" => crate::mini::toggle(app),
            id => { if let Some(c) = command_for(id) { run_command(app, c); } }
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = event {
                toggle_main(tray.app_handle());
            }
        });
    // A simpler picture than the app icon: the tray shows it at 16 to 32 px.
    if let Ok(icon) = tauri::image::Image::from_bytes(include_bytes!("../icons/tray.png")) {
        b = b.icon(icon);
    } else if let Some(icon) = app.default_window_icon() {
        b = b.icon(icon.clone());
    }
    b.build(app)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn menu_entries_map_to_player_commands() {
        for id in ["toggle", "next", "previous"] {
            let c = command_for(id).expect(id);
            assert!(is_key(c), "{c}");
        }
        assert_eq!(command_for("show"), None);
        assert_eq!(command_for("quit"), None);
        assert_eq!(command_for("nope"), None);
    }
    #[test]
    fn only_the_five_player_commands_pass() {
        for k in ["play", "pause", "toggle", "next", "previous"] {
            assert!(is_key(k), "{k}");
        }
        for k in ["", "Play", "stop", "playUrl", "seekTo", "toggle\"); alert(1); (\""] {
            assert!(!is_key(k), "{k}");
        }
    }
    #[test]
    fn the_key_event_name_matches_the_interface() {
        assert_eq!(KEY_EVENT, "player-key");
    }
    #[test]
    fn close_to_tray_is_off_until_the_window_says_so() {
        let f = CloseToTray::default();
        assert!(!f.get());
        f.set(true);
        assert!(f.get());
    }
}

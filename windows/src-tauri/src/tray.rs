//! The tray icon: show the window, play/pause, next, previous, quit. The player commands go through the
//! same checked list as the app's own window (rules.rs), so the tray opens no new way into the site.

use crate::rules::build_call;
use serde_json::json;
use std::sync::atomic::{AtomicBool, Ordering};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager};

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

pub(crate) fn run_command(app: &AppHandle, name: &str) {
    let Ok(js) = build_call("command", &json!([name])) else { return };
    if let Some(site) = app.get_webview_window("site") {
        let _ = site.eval(&js);
    }
}

/// Show the window if it is hidden or minimized, hide it if it is in front.
fn toggle_main(app: &AppHandle) {
    let Some(w) = app.get_webview_window("main") else { return };
    let showing = w.is_visible().unwrap_or(false) && !w.is_minimized().unwrap_or(false);
    if showing {
        let _ = w.hide();
    } else {
        crate::show_main(app);
    }
}

pub fn create(app: &AppHandle) -> tauri::Result<()> {
    let show = MenuItem::with_id(app, "show", "Показать SoundQuar", true, None::<&str>)?;
    let toggle = MenuItem::with_id(app, "toggle", "Играть / Пауза", true, None::<&str>)?;
    let next = MenuItem::with_id(app, "next", "Следующий", true, None::<&str>)?;
    let prev = MenuItem::with_id(app, "previous", "Предыдущий", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Выход", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&show, &PredefinedMenuItem::separator(app)?, &toggle, &next, &prev, &PredefinedMenuItem::separator(app)?, &quit])?;
    let mut b = TrayIconBuilder::with_id("main")
        .tooltip("SoundQuar")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "show" => crate::show_main(app),
            "quit" => crate::quit(app),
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
    fn menu_entries_map_to_player_commands_the_checked_list_accepts() {
        for id in ["toggle", "next", "previous"] {
            let c = command_for(id).expect(id);
            assert!(build_call("command", &json!([c])).is_ok(), "{c}");
        }
        assert_eq!(command_for("show"), None);
        assert_eq!(command_for("quit"), None);
        assert_eq!(command_for("nope"), None);
    }
    #[test]
    fn close_to_tray_is_off_until_the_window_says_so() {
        let f = CloseToTray::default();
        assert!(!f.get());
        f.set(true);
        assert!(f.get());
    }
}

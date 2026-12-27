//! The system's notification about a new version (0.16.0), for a window nobody sees (minimised or hidden to the tray). The page
//! asks for it once per version (app/src/lib/update.ts); a click brings the window back and the page shows the card.
//! Windows' own calls are used directly: Tauri's notification plugin cannot tell about a click on a computer.
use tauri::{AppHandle, State};

/// The event the page gets when the notification was clicked.
#[cfg_attr(not(windows), allow(dead_code))]
pub const EVENT: &str = "update-notice";

pub fn text(version: &str) -> (String, &'static str) {
    (format!("SoundQuar {version}"), "Вышла новая версия. Нажми, чтобы посмотреть, что нового, и обновить.")
}

/// The notification as Windows wants it. Only a plain X.Y.Z gets in, so there is nothing to escape.
pub fn xml(version: &str) -> Option<String> {
    let v = semver::Version::parse(version).ok().filter(|v| v.pre.is_empty() && v.build.is_empty())?;
    let (title, body) = text(&v.to_string());
    Some(format!("<toast><visual><binding template=\"ToastGeneric\"><text>{title}</text><text>{body}</text></binding></visual></toast>"))
}

/// The notification that is up: Windows tells about the click only while it is held.
#[derive(Default)]
pub struct Notice(#[cfg(windows)] std::sync::Mutex<Option<windows::UI::Notifications::ToastNotification>>);

/// Shows the notification about `version`; without one takes it away.
#[tauri::command]
pub async fn update_notice(app: AppHandle, notice: State<'_, Notice>, version: Option<String>) -> Result<(), String> {
    let xml = match &version { Some(v) => Some(xml(v).ok_or("bad_args")?), None => None };
    show(&app, &notice, xml)
}

#[cfg(windows)]
fn show(app: &AppHandle, notice: &Notice, xml: Option<String>) -> Result<(), String> {
    use tauri::Emitter;
    use windows::core::{IInspectable, HSTRING};
    use windows::Data::Xml::Dom::XmlDocument;
    use windows::Foundation::TypedEventHandler;
    use windows::UI::Notifications::{ToastNotification, ToastNotificationManager};
    let mut held = notice.0.lock().map_err(|_| "locked")?;
    // the id the installer writes on the shortcut in the Start menu: without it Windows shows nothing
    let notifier = ToastNotificationManager::CreateToastNotifierWithId(&HSTRING::from(app.config().identifier.as_str())).map_err(|e| e.to_string())?;
    if let Some(old) = held.take() { let _ = notifier.Hide(&old); }
    let Some(xml) = xml else { return Ok(()) };
    let make = || -> windows::core::Result<ToastNotification> {
        let doc = XmlDocument::new()?;
        doc.LoadXml(&HSTRING::from(xml.as_str()))?;
        let toast = ToastNotification::CreateToastNotification(&doc)?;
        let app = app.clone();
        toast.Activated(&TypedEventHandler::<ToastNotification, IInspectable>::new(move |_, _| {
            // it comes on a thread of Windows; the window belongs to the main one
            let a = app.clone();
            let _ = app.run_on_main_thread(move || {
                crate::show_main(&a);
                let _ = a.emit_to("main", EVENT, ());
            });
            Ok(())
        }))?;
        notifier.Show(&toast)?;
        Ok(toast)
    };
    *held = Some(make().map_err(|e| e.to_string())?);
    Ok(())
}

#[cfg(not(windows))]
fn show(_app: &AppHandle, _notice: &Notice, _xml: Option<String>) -> Result<(), String> { Ok(()) }

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_plain_version_gets_into_the_notification() {
        let x = xml("0.16.1").unwrap();
        assert!(x.contains("<text>SoundQuar 0.16.1</text>") && x.contains("Вышла новая версия"), "{x}");
        for bad in ["", "0.16", "0.16.0-beta", "1.0.0+x", "<b>1</b>", "1.0.0</text><image src='http://x'/>"] { assert_eq!(xml(bad), None, "{bad}"); }
    }

    #[test]
    fn the_event_name_matches_the_interface() {
        assert!(include_str!("../../app/src/App.tsx").contains(&format!("listenApp('{EVENT}'")));
    }
}

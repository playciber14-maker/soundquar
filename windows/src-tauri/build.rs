fn main() {
    // Every app command gets its own permission ("allow-<name>"), so the capability files can give the
    // soundcloud.com window exactly one of them (sq_post) and the app's own window the rest.
    tauri_build::try_build(tauri_build::Attributes::new().app_manifest(
        tauri_build::AppManifest::new().commands(&["sq_post", "site_call", "site_eval", "site_show", "site_click", "site_navigate", "set_close_to_tray", "media_update", "discord_update", "discord_config", "site_style", "custom_css_read", "custom_css_write", "reveal_file", "api_log_set"]),
    ))
    .expect("tauri build failed");
}

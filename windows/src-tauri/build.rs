fn main() {
    // Every app command gets its own permission ("allow-<name>"), so the capability files can give the
    // soundcloud.com window exactly one of them (sq_post) and the app's own window the rest.
    tauri_build::try_build(tauri_build::Attributes::new().app_manifest(
        tauri_build::AppManifest::new().commands(&["sq_post", "site_call", "site_eval", "site_show", "site_navigate", "set_close_to_tray", "media_update", "discord_update", "discord_config", "site_style", "custom_css_read", "custom_css_write", "reveal_file", "play_diag", "api_log_set", "engine_load", "engine_crossfade", "engine_stay", "engine_play", "engine_pause", "engine_seek", "engine_volume", "engine_equalizer", "engine_stop", "mini_open", "mini_close", "mini_back", "mini_config", "update_check", "update_install", "update_notice", "access_status", "access_mode", "access_restart", "lyrics_ask"]),
    ))
    .expect("tauri build failed");
}

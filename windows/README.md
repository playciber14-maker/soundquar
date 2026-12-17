# SoundQuar для Windows

Клиент SoundCloud для Windows на Tauri 2 + React. С 0.8.0 музыку играет собственный движок приложения (Rust, `native-engine/`). Сайт soundcloud.com живёт в скрытом окне за краем экрана только для входа и данных аккаунта, поверх него нарисован свой интерфейс. Неофициальное приложение, не связано с SoundCloud.

## Сборка установщика на Mac (кросс-сборка)

Нужно: Rust (`~/.cargo/bin`) с целью `x86_64-pc-windows-msvc`, `cargo-xwin`, Homebrew `llvm`, `lld`, `makensis`.
Windows SDK и CRT скачивает cargo-xwin в `~/Library/Caches/cargo-xwin` (лицензию Microsoft нужно принять самому при первой сборке).

```bash
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8   # без этого makensis 3.13 падает с std::bad_alloc
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/llvm/bin:/opt/homebrew/opt/lld/bin:$PATH"
npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc
```

Установщик: `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/`.

## Устройство

- окно `main`: интерфейс (`app/`, React);
- окно `site`: soundcloud.com за краем экрана, внутри `hooks/api-bridge.js` (из Mac-версии) и `hooks/site.js`;
- сайту разрешена только команда `sq_post` (`capabilities/site.json`); приложение может сказать сайту только pause, setVolume, resend, apiGet, apiWrite (`src/rules.rs`);
- звук: свой движок `native-engine/` (HLS fMP4 AAC, два выхода для плавного перехода), команды через `src/engine.rs`.

## W1 (0.1.0): interface shell and player
- `app/`: React + TypeScript + Vite + Tailwind + Motion. `npm --prefix app test` (Vitest), `npm --prefix app run build`.
- Logic without a window: `app/src/lib/player.ts`, `store.ts` (optimistic Play/Pause with rollback, volume, shuffle off by default, start by address). `mock.ts` is a pretend site for browser previews (`?page=settings`, `?paused`, `?liked`).
- `src-tauri/hooks/bridge.js` and `volume-hook.js` are ported from the Mac app (messages go through `sq_post`).
- `src-tauri/src/rules.rs`: the whitelist of commands (`site_call`) and the real-click permission (clicks only just after a command that needs one). `cargo test --lib` in `src-tauri`.
- Build: `npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc` (with `LANG=en_US.UTF-8`, see above).
- The W0 check page is kept: Settings → «Диагностика» (`app/public/diag.html`).

## W2 (0.2.0): Library, History, data layer
- Data goes through the site's own session: `apiGet` (Rust whitelist in `rules.rs`) → `__sqFetch` in `bridge.js` → pieces of 8000 chars → `app/src/lib/api.ts`.
- Models and calculations: `models.ts`, `genres.ts`; loading and the saved copy (IndexedDB): `library.ts`, `data.ts`, `cache.ts`; waveform: `waveform.ts`.
- Pages: `app/src/pages/Library.tsx`, `History.tsx`. Browser previews (`?page=library`, `?page=history`) show invented data only (`lib/preview.ts`).

## W3 (0.3.0): Home and Catalog
- Catalog: `catalog.ts`, `catalog-model.ts` (Discover shelves, genre charts, "from your taste", search). Home: `home.ts` (the personal mix, "Flow", favorites, fresh, deeper). Pages `Catalog.tsx`, `Home.tsx`.

## W4 (0.4.0): playlist page
- `app/src/lib/playlist.ts` (`PlaylistModel`: load, 50 tracks per batch, search, start addresses), page `app/src/pages/Playlist.tsx`; a card opens the page, the play button on a card plays at once. Back returns to the same scroll place (`ui/nav.ts`, `App.tsx`). `PlayerStore.playUrl(url, fallbacks)` tries the next address when the site cannot start the first.
- Preview: `?n=500` opens an invented playlist of 500 tracks.

## W5 (0.5.0): window, tray, media panel, icon, start screen
- Window size and place: `tauri-plugin-window-state` (main window only); one instance: `tauri-plugin-single-instance`; `src/window.rs` centers a window that is out of reach.
- Tray: `src/tray.rs` (menu, close to tray, switch in Settings → «Окно»; `lib/traysetting.ts`).
- System media panel (SMTC): `src/media.rs` (`souvlaki`), `app/src/lib/media.ts`; the panel's buttons use the same checked commands as the tray.
- Icon: `scripts/make-icon.py` (needs Pillow) draws `src-tauri/icons/src.png` and `tray.png`; `npx tauri icon` makes the `.ico`.
- Start screen: in `app/index.html`; window background in `tauri.conf.json`.

## W6 (0.6.0): the Mac look, for Windows
- **Five styles** (Готика by default, Creepy cute, Y2K, Glitchcore, Классика): `app/src/lib/design.ts` (tokens, same values as the Mac `Theme.swift`), `presets.css`, `ui/ornaments.tsx`, `ui/art.tsx`. Effects level «Полные / Спокойные / Выкл.».
- **Live background**: `ui/LiveBackdrop.tsx`, `backdrop.css`, `lib/backdrop.ts` (CSS animations, pulse to the wave, pauses when the window is hidden).
- **Shell like on Mac**: icon rail (72 px), search in the top bar (Ctrl K), floating player bar, History as a timeline, start video (`app/public/splash`), shortcuts (`ui/useShortcuts.ts`), own title bar (`ui/TitleBar.tsx`).
- **Discord status**: `src-tauri/src/discord.rs` (named pipe `\\.\pipe\discord-ipc-N`), card in Settings (one switch). SoundQuar's own Application ID is built in (`app/src/lib/discord.ts`, since 0.8.1); an ID saved by an older version still wins.
- **Site look**: `app/src/themes/*.css` (copied from the Mac app) + `lib/sitestyle.ts`; Rust `src/sitestyle.rs` and `hooks/style.js` apply it to the site window; own CSS in `%APPDATA%\SoundQuar\custom.css`; API path log (off by default) in `%LOCALAPPDATA%\SoundQuar\Logs\api-paths.log`, only paths and parameter names.
- **Differences from Mac**: Windows has no Hoefler Text, Menlo, Andale Mono, so Georgia/Cambria/Consolas are used; `hide-site-player.css` is not used (the site window is off screen); rendering engine is WebView2, so it is the same colours, shapes and layout, not the same pixels.
- Preview in a browser (`app/dist` + `python3 -I -m http.server`): `?page=home|catalog|library|history|settings`, `?n=500`, `?titlebar=1`, `?splash`; the style is chosen in Settings (`localStorage` key `sq.preset`).

## 0.7.3–0.8.0: own player only
- The own engine is the only player (no beta setting). The site never plays: it is paused and silenced if it starts; `site_click` and real clicks are gone.
- Links and playlists open through the API (`app/src/lib/native/open.ts`). Go+ previews play, unplayable tracks are skipped (5 in a row stop), no sound device stops with a message, an expired address is fetched again at the same place (`app/src/lib/native/playback.ts`).
- Smooth transition between tracks (Settings → «Воспроизведение», off by default, 1–12 s): two engines, equal-power fade (`native-engine/src/duo.rs`).
- Sleep timer (`app/src/lib/sleep.ts`), mini player card (Ctrl+Shift+M) and small window (Ctrl+Alt+M, `src-tauri/src/mini.rs`); tray and media keys go to the own player (`app/src/lib/keys.ts`).

## 0.9.0: обновления
- **Кнопка «Доступно обновление X.Y.Z»** в верхней панели (`app/src/ui/UpdatePill.tsx`), блок «Обновления» в Настройках: выключатель «Проверять обновления» (по умолчанию включён, ключ `sq.updateCheck`), «Версия X.Y.Z», «Проверить сейчас». Первая проверка через ~10 с после запуска, дальше раз в 6 часов; ошибки сети при автопроверке не показываются. Ставится только по нажатию; если играет музыка, сначала предупреждение.
- **Как это работает**: `src-tauri/src/updater.rs` на штатном `tauri-plugin-updater`. Читает `latest.json` последнего опубликованного релиза (`https://github.com/playciber14-maker/soundquar/releases/latest/download/latest.json`, адрес и публичный ключ в `tauri.conf.json` → `plugins.updater`). Скачивает установщик, проверяет minisign-подпись встроенным ключом и версию в подписи (`requireSignedVersion`), запускает NSIS в режиме `passive` (маленькое окно с прогрессом, без вопросов и без консоли), приложение закрывается, установщик запускает новую версию. Принимаются только версии X.Y.Z строго новее текущей (без пре-релизов).
- **Интерфейсная часть**: `app/src/lib/update.ts` (расписание, состояния, тексты ошибок, отметка о попытке: если после перезапуска версия не выросла, показывается «Обновление X не установилось»), `app/src/lib/version.ts` (`APP_VERSION`, тест сверяет его с `tauri.conf.json`, `Cargo.toml`, `Cargo.lock`).
- **Выпуск**: `scripts/make-update.sh <версия> <notes.md> <latest.json>` подписывает `SoundQuar_X.Y.Z_x64-setup.exe` ключом `~/.soundquar-signing/windows-updater.key` (вне проекта; не коммитить, не печатать), проверяет подпись так же, как приложение, и дописывает `windows-x86_64` в общий `latest.json` (Mac-часть: `soundcloud-mac/scripts/make-update.sh`). `scripts/update-manifest.py` (тот же файл, что в Mac-проекте) собирает и проверяет манифест. Ничего не публикуется само.
- **Тесты**: `cargo test` (`updater::tests`), `scripts/test-update.sh` (сквозной: временный ключ, локальный сервер, настоящий плагин: верная подпись; подменённый файл, чужой ключ, пустая подпись, подпись другой версии или без версии, обрыв загрузки — отказ; старая, та же, пре-релиз, нет файла для Windows — кнопки нет), `python3 scripts/test_update_manifest.py`, vitest `update.test.ts`, `version.test.ts`.
- Версии до 0.8.1 включительно обновляться сами не умеют: 0.9.0 нужно поставить вручную. Превью кнопки в браузере: `?update`.

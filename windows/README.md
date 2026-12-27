# SoundQuar для Windows

Клиент SoundCloud для Windows на Tauri 2 + React. С 0.8.0 музыку играет собственный движок приложения (Rust, `native-engine/`). Сайт soundcloud.com живёт в скрытом окне за краем экрана только для входа и данных аккаунта, поверх него нарисован свой интерфейс. Неофициальное приложение, не связано с SoundCloud.

## Сборка установщика на Mac (кросс-сборка)

Нужно: Rust (`~/.cargo/bin`) с целью `x86_64-pc-windows-msvc`, `cargo-xwin`, Homebrew `llvm`, `lld`, `makensis`.
Windows SDK и CRT скачивает cargo-xwin в `~/Library/Caches/cargo-xwin` (лицензию Microsoft нужно принять самому при первой сборке).

```bash
./scripts/build-win.sh
```

Скрипт сам ставит язык (без `LANG=en_US.UTF-8` makensis 3.13 падает с std::bad_alloc) и пути, убирает из программы имя пользователя этого компьютера и проверяет, что его там нет.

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
- Build: `./scripts/build-win.sh`, see above.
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
- **Styles** (Готика by default, Creepy cute, Y2K, Glitchcore, Классика; more since 0.10.0 and 0.12.0, see below): `app/src/lib/design.ts` (tokens, same values as the Mac `Theme.swift`), `presets.css`, `ui/ornaments.tsx`, `ui/art.tsx`. Effects level «Полные / Спокойные / Выкл.».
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

## 0.9.1: queue and repeat
- Queue screen (`app/src/ui/QueuePanel.tsx`): what plays next, drag to reorder, remove, "play next" and "to the queue" in the right-click menu of a track. Repeat: off, the whole list, one track.

## 0.10.0: «На рёбрах»
- An X-ray on a light table: bones as pictures (`app/public/ribs`), a spine instead of the waveform, own layout of every page (`app/src/ribs`), a New Year outfit from 1 December to 14 January (Settings → «Новогодний наряд»).

## 0.11.0: access to SoundCloud from networks where it is closed
- `site-access/`: a go-between on 127.0.0.1 (HTTP CONNECT, port 443 only). For SoundCloud's hosts: protected DNS and the first TLS message in pieces; everything else passes as it is. No servers of ours; traffic stays encrypted up to SoundCloud. `cargo test` (a pretend provider with four ways of reading the name), `cargo test -- --ignored --test-threads=2` (the same in front of the real site).
- `src-tauri/src/access.rs`: "auto" starts nothing on an open network. A closed one is noticed in the background, the way that helps goes to `%APPDATA%\SoundQuar\access.txt`, the app restarts once and from then on starts with it; after three starts in an open network it is dropped. The last look: `%LOCALAPPDATA%\SoundQuar\Logs\access.txt`.
- The windows get the go-between as the WebView2 flag `--proxy-server`, so all of them must have it (`browser_args` in `lib.rs`), and a change needs a restart. The main window is therefore made in `setup` (`"create": false` in `tauri.conf.json`).
- The player uses it too (`HttpFetcher::through`). Not covered: the update check, and the cover in Windows' own media panel, which Windows downloads by itself.
- Interface: `app/src/lib/access.ts`; preview `?page=settings&access=helped&mode=auto`.

## 0.11.1: the mini player hung the app
- Since 0.8.0 `mini_open` was a plain command: on Windows it runs inside a WebView2 callback, where making another window waits for ever. The mini player came up empty and pause, close and the next track stopped working. `mini_open`, `mini_close`, `mini_back` are `async` now, the tray and the shortcut go through a thread of their own, and `mini::open` answers with an error on the main thread (`src-tauri/src/mini.rs`; tests check every command).
- A sound device that does not answer within 5 seconds counts as missing instead of holding the app (`native-engine/src/sink.rs`).

## 0.12.0: plain black, white and grey
- Presets `black`, `white`, `gray` (`isPlain` in `app/src/lib/design.ts`): one flat colour for the whole window, greys only, no pattern, glow or moving background; covers keep their colours. They use the shapes of Классика (`shapeOf`), the differences are the `:root[data-plain]` rules at the end of `presets.css`; the site's look is in `app/src/themes/black.css`, `white.css`, `gray.css`.
- Creepy cute: the sleep timer's menu was cut off at the edge of the player bar (the panel itself was clipped). The stepped outline is now drawn by two layers behind the content.

## 0.14.0: own playlists and the change of a track
- Playlists: "Добавить в плейлист" in the right-click menu of a track (`app/src/ui/TrackMenu.tsx`), "+" next to the heart, the card «Новый плейлист» (`app/src/ui/NewPlaylist.tsx`). SoundCloud has no command to add one track, only to save the whole list, so `app/src/lib/playlist-writer.ts` reads the playlist again, appends, saves, reads once more and compares; a list that did not come whole is never saved. The only new writes let through are making a playlist and saving the tracks of one (`src-tauri/src/rules.rs`).
- The next track appears on the screen with its first sound, not when it starts loading (`app/src/lib/native/playback.ts`). While the old one is still heard, pause, seeking and the heart belong to it.
- The change is drawn as a wave from left to right by the clock of the fade: `app/src/lib/flow.ts`, `app/src/ui/flow/` (cover, waveform, title), `app/src/ribs/xray/` for «На рёбрах». Without animations the new track fades in.

## 0.15.0: the big screen of the playing track
- Only in Чёрная, Белая and Серая (`isPlain`): a click on the cover in the player bar, or Ctrl+Shift+N. The cover fills the corner of the window; the sound and the words of the song are one tape that moves up past it, every line at its second. Press a line or a place, drag, or turn the wheel to look ahead; Esc closes. The other six looks are unchanged.
- `app/src/now/`: `layout.ts` (geometry, the clock between two reports of the player, the tape's map, rows, pictures a second), `colour.ts` (the cover's colour made readable), `song.ts` (cover and wave of a track), `tapeview.ts` (one canvas; covers and the progress line are boxes that only move), `screen.ts` (opening, closing, keys, which way a track comes from), `NowView.tsx` (buttons, the question, the queue).
- 60 pictures a second, 30 with «Спокойные», 10 with «Выкл.» or less motion; fewer when the computer cannot keep up (`FramePace`); none while paused, minimised or under the player card. The pages under the open screen are hidden and stand still (`ui/covered.ts`).
- Words: `app/src/lib/lyrics.ts` and `src-tauri/src/lyrics.rs`, from the open base LRCLIB. Title, artist and length of the playing track are sent, and only after «Искать» (`sq.lyrics`, also in Settings → «Воспроизведение»). The rules are checked by one table with the Mac version: `scripts/lyrics-cases.json`.
- Previews: `?now&words=timed|loose|busy|garbage`, `?nowave`, `?long`, `?piece`, `?name=`.

## 0.16.0: the equalizer, a card about a new version, protected tracks
- **Equalizer**: ten sliders from -12 to +12 dB, nine ready presets, up to 20 own ones. The button is next to the volume (it steps out in windows narrower than 940 px), Ctrl+Shift+E works everywhere, also over the big screen; Settings → «Воспроизведение» has it too. Off by default. The sound: `native-engine/src/eq.rs` (ten filters right before the volume; everything plays a little quieter so that raised bands do not crackle); the rules: `app/src/lib/equalizer.ts` (`sq.equalizer`); the panel: `app/src/ui/EqualizerPanel.tsx`, `EqualizerBoard.tsx`. `scripts/eq-cases.json` is one table for the Mac, Rust and TypeScript versions.
- **A new version**: besides the button at the top a card slides out above the player (`app/src/ui/UpdateCard.tsx`). «Позже» keeps it quiet for a day, a newer version does not wait. When the window cannot be seen, Windows shows one notification for each version (`src-tauri/src/notice.rs`: Windows' own calls, because the Tauri plugin cannot tell about a click on a computer). All of it follows «Проверять обновления».
- **Protected tracks**: some tracks SoundCloud hands out only encrypted, the engine cannot play those. SoundCloud's official embedded player (the Widget API) plays them in a frame nobody sees, without the account and without cookies: it gets its key by itself, SoundQuar does not touch the encryption (`app/src/lib/native/widget.ts`). Pause, jump, volume, queue, repeat, the media keys and the sleep timer work as usual; the equalizer and the crossfade do not reach it. If it is refused there too, the track is skipped with a message, and `play-diag.txt` says which protection modules WebView2 has. For the media keys to stay with the app, `HardwareMediaKeyHandling` is off in the browser flags; a change of the flags makes the first start look at the network anew (`last_flags` in `access.txt`).
- Previews: `?eq`, `?eq=trap`, `?update=card`, `?update=long`. They need a built page (`npx vite build`, `npx vite preview`): under `npm run dev` React starts everything twice and the invented player stays silent.

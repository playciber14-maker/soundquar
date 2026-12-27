import type { Transport } from './store';

declare global {
  interface Window { __TAURI_INTERNALS__?: unknown }
}
export const inTauri = () => typeof window !== 'undefined' && !!window.__TAURI_INTERNALS__;

/** The real link: commands go to the Rust side (site_call), the site's messages come back as events. */
export function tauriTransport(): Transport {
  return {
    async call(name, args) {
      const { invoke } = await import('@tauri-apps/api/core');
      await invoke('site_call', { name, args: args ?? null });
    },
    diag(d) {
      void import('@tauri-apps/api/core').then(({ invoke }) => invoke('play_diag', { entry: d })).catch(() => undefined);
    },
    onMessage(cb) {
      let un: (() => void) | undefined, dead = false;
      import('@tauri-apps/api/event').then(({ listen }) =>
        listen('site-message', (e) => cb(e.payload)).then((f) => { if (dead) f(); else un = f; }));
      return () => { dead = true; un?.(); };
    },
  };
}

/** Window-level commands (not the player): show the site window, open an address on the site. */
export async function siteShow(visible: boolean) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('site_show', { visible });
}
export async function siteOpen(path: string) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('site_navigate', { url: 'https://soundcloud.com' + path });
  await invoke('site_show', { visible: true });
}
/** Tells the Rust side whether closing the window hides the app to the tray. */
export async function setCloseToTray(enabled: boolean) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('set_close_to_tray', { enabled });
}
/** Tells the system media panel what is playing (Windows). */
export async function mediaUpdate(info: { title: string; artist: string; cover: string; duration: number; position: number; playing: boolean }) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('media_update', { info });
}
/** Tells the Rust side what is playing, for the Discord status (local Discord app only). */
export async function discordUpdate(info: { title: string; artist: string; cover: string; url: string; duration: number; position: number; playing: boolean }) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('discord_update', { info });
}
/** Turns the Discord status on or off and gives it the Application ID. */
export async function discordConfig(enabled: boolean, clientId: string) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('discord_config', { enabled, clientId });
}

/** Gives the site window its stylesheet (site theme, accent, user CSS). Only the app's own window may. */
export async function siteStyle(page: string, frames: string) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('site_style', { page, frames });
}
/** The user's own CSS file and its change time (ms). Outside the app: nothing. */
export async function customCssRead(): Promise<{ text: string; modified: number } | null> {
  if (!inTauri()) return null;
  const { invoke } = await import('@tauri-apps/api/core');
  const [text, modified] = await invoke<[string, number]>('custom_css_read');
  return { text, modified };
}
export async function customCssWrite(text: string): Promise<number> {
  if (!inTauri()) return 0;
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke<number>('custom_css_write', { text });
}
/** Shows custom.css or the API log in Explorer, or opens the logs folder ("logs"). */
export async function revealFile(which: 'css' | 'log' | 'logs') {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('reveal_file', { which });
}
/** Turns the API path log on or off (paths and parameter names only). */
export async function apiLogSet(enabled: boolean) {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('api_log_set', { enabled });
}

// ---- the mini player's small window (src-tauri/src/mini.rs) ----------------------------------------
/** Opens the small window over other programs (it shows without taking the focus). */
export async function miniOpen() {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('mini_open');
}
/** Closes the small window (from either window). */
export async function miniClose() {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('mini_close');
}
/** From the small window: close it, show the main window and the card in it. */
export async function miniBack() {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('mini_back');
}
/** "Always on top" and the Ctrl+Alt+M shortcut. Answers false when the shortcut is wanted but Windows did not give it (taken). */
export async function miniConfig(onTop: boolean, hotkey: boolean): Promise<boolean> {
  if (!inTauri()) return true;
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke<boolean>('mini_config', { onTop, hotkey });
}
/** Listens to an app event (between our own two windows); returns the stop. */
export function listenApp(event: string, cb: (payload: unknown) => void): () => void {
  if (!inTauri()) return () => undefined;
  let un: (() => void) | undefined, dead = false;
  void import('@tauri-apps/api/event').then(({ listen }) => listen(event, (e) => cb(e.payload)).then((f) => { if (dead) f(); else un = f; }));
  return () => { dead = true; un?.(); };
}
/** Sends an app event to one of our windows ("main" or "mini"). */
export async function emitApp(target: 'main' | 'mini', event: string, payload?: unknown) {
  if (!inTauri()) return;
  const { emitTo } = await import('@tauri-apps/api/event');
  await emitTo(target, event, payload);
}

/** Is there a newer SoundQuar? (updater.rs) Null: no. Rejects with a short error code (lib/update.ts turns it into text). */
export async function updateCheck(): Promise<{ version: string; notes: string } | null> {
  if (!inTauri()) return null;
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke<{ version: string; notes: string } | null>('update_check');
}
/** Downloads the offered update, checks its signature, starts the installer; the app then quits. Rejects with a code. */
/** The ten sliders for the player's sound (engine.rs); null: as it is recorded. */
export async function engineEqualizer(gains: number[] | null): Promise<void> {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('engine_equalizer', { gains });
}
/** The system's notification about a new version (notice.rs); null takes it away. */
export async function updateNotice(version: string | null): Promise<void> {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('update_notice', { version });
}
export async function updateInstall(): Promise<void> {
  if (!inTauri()) throw 'no_update';
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('update_install');
}

/** One question to the open base of song words (src-tauri/src/lyrics.rs). Rejects when it cannot be reached. */
export async function lyricsAsk(path: 'get' | 'search', query: [string, string][]): Promise<{ status: number; body: string; retryAfter: string | null }> {
  if (!inTauri()) throw new Error('no app');
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke('lyrics_ask', { path, query });
}

// ---- access to SoundCloud (src-tauri/src/access.rs, lib/access.ts) ----------------------------------
export async function accessStatus(): Promise<unknown> {
  if (!inTauri()) return null;
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke('access_status');
}
export async function accessMode(mode: string): Promise<unknown> {
  if (!inTauri()) return null;
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke('access_mode', { mode });
}
/** Starts the app anew. */
export async function accessRestart(): Promise<void> {
  if (!inTauri()) return;
  const { invoke } = await import('@tauri-apps/api/core');
  await invoke('access_restart');
}

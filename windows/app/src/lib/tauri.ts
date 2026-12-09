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

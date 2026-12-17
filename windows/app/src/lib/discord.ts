// The Discord status ("Listening to SoundQuar"). It runs under SoundQuar's own Discord application, built in here, so it works
// right after installing; an Application ID saved by an older version (sq.discordId) still wins. An Application ID is not a
// secret. What is playing goes only to the Discord app on this computer (Rust: discord.rs).
import type { ClockState, PlayerStore, PlayerView } from './store';
import type { KeyValue } from './store';

export interface DiscordInfo { title: string; artist: string; cover: string; url: string; duration: number; position: number; playing: boolean }

/** The SoundQuar application on the Discord developer portal. The only place this ID is written. */
export const DEFAULT_DISCORD_ID = '1575491386831282238';

export const isValidClientId = (id: string) => /^\d{15,22}$/.test(id.trim());

/** A valid saved ID (from an older version, no longer editable in the app), else the built-in one. */
export const resolveClientId = (stored: string | null | undefined) => (stored && isValidClientId(stored) ? stored.trim() : DEFAULT_DISCORD_ID);

/** The switch (on unless turned off) and the Application ID to use. */
export function loadDiscord(kv: KeyValue): { enabled: boolean; clientId: string } {
  try { return { enabled: kv.get('sq.discordEnabled') !== '0', clientId: resolveClientId(kv.get('sq.discordId')) }; } catch { return { enabled: true, clientId: DEFAULT_DISCORD_ID }; }
}
/** Saves the switch only: an ID the user saved earlier stays as it is. */
export function saveDiscordEnabled(kv: KeyValue, enabled: boolean) {
  try { kv.set('sq.discordEnabled', enabled ? '1' : '0'); } catch { /* storage may be unavailable */ }
}

export function discordInfoOf(view: PlayerView, clock: ClockState, now: number): DiscordInfo {
  if (!view.hasTrack) return { title: '', artist: '', cover: '', url: '', duration: 0, position: 0, playing: false };
  const t = view.track;
  const moved = clock.playing ? Math.max(0, (now - clock.at) / 1000) : 0;
  const position = Math.min(t.duration > 0 ? t.duration : Infinity, Math.max(0, clock.position + moved));
  return { title: t.title, artist: t.artist, cover: t.artwork, url: t.url, duration: t.duration, position, playing: t.playing };
}

/** Sends what is playing when it changes and every 5 seconds while it plays (so a seek moves the timer); returns the stop function. */
export function syncDiscord(store: PlayerStore, send: (i: DiscordInfo) => void, now: () => number = Date.now, every = 5000): () => void {
  let last = '';
  const push = (force: boolean) => {
    const i = discordInfoOf(store.getView(), store.getClock(), now());
    const k = [i.title, i.artist, i.url, i.playing].join('\u0001');
    if (!force && k === last) return;
    last = k;
    send(i);
  };
  push(true);
  const off = store.subscribeView(() => push(false));
  const timer = setInterval(() => { if (store.getView().track.playing) push(true); }, every);
  return () => { off(); clearInterval(timer); };
}

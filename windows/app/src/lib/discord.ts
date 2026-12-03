// The Discord status ("Listening to"). The person gives the Application ID of a free app made on the Discord developer portal;
// it is not a secret. What is playing goes only to the Discord app on this computer (Rust: discord.rs).
import type { ClockState, PlayerStore, PlayerView } from './store';
import type { KeyValue } from './store';

export interface DiscordInfo { title: string; artist: string; cover: string; url: string; duration: number; position: number; playing: boolean }

export const isValidClientId = (id: string) => /^\d{15,22}$/.test(id.trim());

export function loadDiscord(kv: KeyValue): { enabled: boolean; clientId: string } {
  try { return { enabled: kv.get('sq.discordEnabled') !== '0', clientId: (kv.get('sq.discordId') ?? '').trim() }; } catch { return { enabled: true, clientId: '' }; }
}
export function saveDiscord(kv: KeyValue, enabled: boolean, clientId: string) {
  try { kv.set('sq.discordEnabled', enabled ? '1' : '0'); kv.set('sq.discordId', clientId.trim()); } catch { /* storage may be unavailable */ }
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

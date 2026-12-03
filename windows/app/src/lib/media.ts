// What the system media panel of Windows shows. Sent when the track or the play state changes (not every
// second): Windows counts the time on its own from the position we give it.
import { artworkSized } from './models';
import type { ClockState, PlayerStore, PlayerView } from './store';

export interface MediaInfo { title: string; artist: string; cover: string; duration: number; position: number; playing: boolean }

export function mediaInfoOf(view: PlayerView, clock: ClockState, now: number): MediaInfo {
  if (!view.hasTrack) return { title: '', artist: '', cover: '', duration: 0, position: 0, playing: false };
  const t = view.track;
  const moved = clock.playing ? Math.max(0, (now - clock.at) / 1000) : 0;
  const position = Math.min(t.duration > 0 ? t.duration : Infinity, Math.max(0, clock.position + moved));
  return { title: t.title, artist: t.artist, cover: artworkSized(t.artwork || null, 't500x500') ?? '', duration: t.duration, position, playing: t.playing };
}

/** What makes the panel need an update: another track or play state, not the passing time. */
export const mediaKey = (i: MediaInfo) => [i.title, i.artist, i.cover, Math.round(i.duration), i.playing].join('\u0001');

/** Watches the player and sends changes to `send`; returns the stop function. */
export function syncMedia(store: PlayerStore, send: (i: MediaInfo) => void, now: () => number = Date.now): () => void {
  let last: string | null = null;
  const check = () => {
    const info = mediaInfoOf(store.getView(), store.getClock(), now());
    const k = mediaKey(info);
    if (k === last) return;
    last = k;
    send(info);
  };
  check();
  return store.subscribeView(check);
}

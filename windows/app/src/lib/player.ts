// Pure player logic (no window, no timers): easy to test. The store (store.ts) wires it to the app.

/** What the site's player reports (bridge.js readState). */
export interface SiteState {
  title: string;
  artist: string;
  artwork: string;
  url: string;
  duration: number;
  position: number;
  playing: boolean;
  liked: boolean;
  canLike: boolean;
  shuffle: boolean;
  canShuffle: boolean;
  /** SoundCloud's own player plays it (native/widget.ts): the equalizer cannot touch it. */
  asIs?: boolean;
}

export const EMPTY_STATE: SiteState = {
  title: '', artist: '', artwork: '', url: '', duration: 0, position: 0,
  playing: false, liked: false, canLike: false, shuffle: false, canShuffle: false,
};

/** Seconds the page has to confirm a Play/Pause, and the next/previous track. */
export const OPTIMISTIC = { window: 1.5, skipWindow: 2.5 };

export function isSiteState(x: unknown): x is SiteState {
  if (!x || typeof x !== 'object') return false;
  const o = x as Record<string, unknown>;
  return typeof o.title === 'string' && typeof o.playing === 'boolean' && typeof o.duration === 'number'
    && typeof o.position === 'number' && !('type' in o) && !('playResult' in o);
}

export function hasTrack(s: SiteState): boolean {
  return s.title.length > 0;
}

/** Everything except the position: when only the position changes, pages do not redraw. */
export function sameExceptPosition(a: SiteState, b: SiteState): boolean {
  return a.title === b.title && a.artist === b.artist && a.artwork === b.artwork && a.url === b.url
    && a.duration === b.duration && a.playing === b.playing && a.liked === b.liked && a.canLike === b.canLike
    && a.shuffle === b.shuffle && a.canShuffle === b.canShuffle && !a.asIs === !b.asIs;
}

/** Play/Pause pressed in the app shows at once; the page's reports keep it until they agree or time runs out. */
export interface Expect { playing: boolean | null; until: number }

export function mergePlaying(incoming: boolean, expect: Expect, nowMs: number): { playing: boolean; expect: Expect } {
  if (expect.playing === null) return { playing: incoming, expect };
  if (incoming === expect.playing || nowMs >= expect.until) return { playing: incoming, expect: { playing: null, until: 0 } };
  return { playing: expect.playing, expect };
}

/** The position to show between the site's once-a-second reports. */
export function displayPosition(basePos: number, baseAtMs: number, nowMs: number, playing: boolean, duration: number): number {
  const p = playing ? basePos + Math.max(0, nowMs - baseAtMs) / 1000 : basePos;
  return duration > 0 ? Math.min(duration, Math.max(0, p)) : Math.max(0, p);
}

export function formatTime(sec: number): string {
  const s = Math.max(0, Math.floor(sec || 0));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
  const two = (n: number) => String(n).padStart(2, '0');
  return h > 0 ? `${h}:${two(m)}:${two(r)}` : `${m}:${two(r)}`;
}

// ---- Volume -------------------------------------------------------------------------------

export function clampVolume(v: number): number {
  return Number.isFinite(v) ? Math.min(1, Math.max(0, v)) : 0.5;
}
export const volumePercent = (v: number) => Math.round(clampVolume(v) * 100);
export const volumeFromPercent = (p: number) => clampVolume(p / 100);

// ---- Addresses ----------------------------------------------------------------------------

/** A pasted address → a soundcloud.com https address, or null. "soundcloud.com/a/b" is accepted too. */
export function normalizeInput(text: string): string | null {
  let t = (text || '').trim();
  if (!t || t.length > 600 || /\s/.test(t)) return null;
  if (!/^https?:\/\//i.test(t)) t = 'https://' + t.replace(/^\/+/, '');
  let u: URL;
  try { u = new URL(t); } catch { return null; }
  const host = u.hostname.toLowerCase();
  if (!(host === 'soundcloud.com' || host.endsWith('.soundcloud.com'))) return null;
  if (host === 'on.soundcloud.com' || host === 'm.soundcloud.com' || host === 'www.soundcloud.com') {
    if (host === 'on.soundcloud.com') return null;      // short links need a redirect: not followed here
    u.hostname = 'soundcloud.com';
  }
  if (u.pathname === '/' || u.pathname === '') return null;
  u.protocol = 'https:';
  return u.toString();
}

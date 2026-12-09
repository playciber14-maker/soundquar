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
    && a.shuffle === b.shuffle && a.canShuffle === b.canShuffle;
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

/** Track opened "inside" a playlist: the site then queues the playlist after it (Mac stage 21). */
export function trackInPlaylistUrl(track: string, playlist: string): string {
  try {
    const t = new URL(track), p = new URL(playlist);
    if (!p.pathname.includes('/sets/')) return track;
    const path = p.pathname.replace(/^\/+/, '');
    t.searchParams.delete('in');
    t.searchParams.set('in', path);
    return t.toString().replace(/%2F/gi, '/');
  } catch { return track; }
}

/** The playlist's own page with a row to start from ("#sq-row=/artist/track"). */
export function playlistRowUrl(track: string, playlist: string): string | null {
  try {
    const t = new URL(track), p = new URL(playlist);
    if (!p.pathname.includes('/sets/') || !t.pathname) return null;
    p.search = '';
    p.hash = 'sq-row=' + encodeURIComponent(t.pathname);
    return p.toString();
  } catch { return null; }
}

/** The results after which the site page is reloaded and the start is tried once more (0.6.2). */
export const RETRY_CODES = ['not_started', 'no_button', 'no_navigation'] as const;
export const isRetryable = (code: string) => (RETRY_CODES as readonly string[]).includes(code.split(' ')[0]);
export const isSuccess = (code: string) => ['started', 'already_playing'].includes(code.split(' ')[0]);

/** Shown while the page is reloaded for the second try. */
export const RETRY_NOTICE = 'Сайт не отреагировал. Перезагружаю его страницу и пробую ещё раз…';

/**
 * Whether the user was signed in, from the end of a failure result (" auth={...}" is added by bridge.js: the
 * page's own sign-in data seen as yes/no flags, never the values). null when the result carries nothing.
 */
export function parseSignedIn(code: string): boolean | null {
  const m = /\bauth=(\{[^}]*\})/.exec(code);
  if (!m) return null;
  try {
    const o = JSON.parse(m[1]) as { authHeader?: unknown };
    return typeof o.authHeader === 'boolean' ? o.authHeader : null;
  } catch { return null; }
}

/** The message after the last try failed: what went wrong, and where the details were written. */
export function playFailMessage(code: string, reloaded: boolean): string {
  const base = playResultMessage(code) ?? 'Не удалось запустить трек.';
  if (!isRetryable(code)) return base;
  return `${base}${reloaded ? ' Страница сайта перезагружалась, но это не помогло.' : ''} Подробности записаны в журнал: Настройки → Дополнительно → «Открыть папку журналов».`;
}

/** Short text for the result code of a start request (bridge.js playResult). */
export function playResultMessage(code: string): string | null {
  const c = code.split(' ')[0];
  switch (c) {
    case 'started': case 'already_playing': return null;
    case 'not_started': return 'Нажал Play, но трек не заиграл.';
    case 'no_button': return 'Не нашёл кнопку Play на странице.';
    case 'no_row': return 'Не нашёл трек в списке плейлиста.';
    case 'no_navigation': return 'Сайт не открыл страницу трека.';
    case 'bad_url': case 'host_not_allowed': return 'Этот адрес не подходит.';
    case 'no_confirm': return 'Нажал Play, но трек не заиграл.';
    default: return 'Не удалось запустить трек (' + c + ').';
  }
}

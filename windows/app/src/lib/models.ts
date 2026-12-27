// Data models and calculations for the Library and History pages. Ported from the Mac app (Models.swift,
// LibraryModel.swift). Parsing is deliberately tolerant: a missing or oddly typed field stays empty
// instead of failing. Dates are milliseconds since 1970 (plain numbers, so they can be stored as JSON).

import { rememberMedia } from './native/stream';

type Json = Record<string, unknown>;
const isObj = (x: unknown): x is Json => !!x && typeof x === 'object' && !Array.isArray(x);
const num = (x: unknown): number | undefined => (typeof x === 'number' && Number.isFinite(x) ? x : undefined);
const str = (x: unknown): string | undefined => (typeof x === 'string' ? x : undefined);
const url = (x: unknown): string | null => { const s = str(x); return s && s.length > 0 ? s : null; };

export function parseDate(s: unknown): number | null {
  if (typeof s !== 'string') return null;
  const t = Date.parse(s);
  return Number.isFinite(t) ? t : null;
}

const DAY = 86_400_000;

export interface Track {
  id: number;
  title: string;
  genre: string | null;           // free text typed by the uploader; often empty
  tags: string;
  durationMs: number;
  artworkUrl: string | null;
  permalinkUrl: string | null;
  playbackCount: number;
  artist: string;
  artistAvatarUrl: string | null;
  artistId: number;
  createdAt: number | null;
  displayDate: number | null;     // release date set by the artist (may lie in the future)
  waveformUrl: string | null;
  credit?: string;                // the artist of the release; the page may belong to a label
  fullMs?: number;                // the whole track; `durationMs` is 30 s when only a piece may be played
}
/** Only a piece of it can be played (a Go+ track without the subscription). */
export const isPiece = (t: Track) => t.fullMs !== undefined && t.fullMs - t.durationMs > 2000;

export function parseTrack(j: unknown): Track | null {
  if (!isObj(j)) return null;
  const id = num(j.id);
  if (id === undefined) return null;
  rememberMedia(j);
  const g = str(j.genre)?.trim();
  const user = isObj(j.user) ? j.user : undefined;
  return {
    id,
    title: str(j.title) ?? '',
    genre: g ? g : null,
    tags: str(j.tag_list) ?? '',
    durationMs: num(j.duration) ?? 0,
    artworkUrl: url(j.artwork_url),
    permalinkUrl: url(j.permalink_url),
    playbackCount: num(j.playback_count) ?? 0,
    artist: str(user?.username) ?? '',
    artistAvatarUrl: url(user?.avatar_url),
    artistId: num(user?.id) ?? num(j.user_id) ?? 0,
    createdAt: parseDate(j.created_at),
    displayDate: parseDate(j.display_date),
    waveformUrl: url(j.waveform_url),
    credit: (isObj(j.publisher_metadata) ? str(j.publisher_metadata.artist)?.trim() : '') || undefined,
    fullMs: num(j.full_duration),
  };
}

/** When the track came out: the artist's release date, unless it is missing or still in the future. */
export function releaseDate(t: Track, now: number): number | null {
  if (t.displayDate !== null && t.displayDate <= now + 3_600_000) return t.displayDate;
  return t.createdAt ?? t.displayDate;
}

export interface UserProfile { id: number; username: string; avatarUrl: string | null }

export function parseProfile(j: unknown): UserProfile | null {
  if (!isObj(j)) return null;
  const id = num(j.id);
  if (id === undefined) return null;
  return { id, username: str(j.username) ?? str(j.full_name) ?? '', avatarUrl: url(j.avatar_url) };
}

export interface LikedTrack { track: Track; likedAt: number | null }
export interface HistoryEntry { track: Track; playedAt: number }

/** `/users/{id}/track_likes` items: `{created_at, track}`. */
export function parseLikes(items: unknown[]): LikedTrack[] {
  const out: LikedTrack[] = [];
  for (const it of items) {
    if (!isObj(it)) continue;
    const t = parseTrack(it.track);
    if (t) out.push({ track: t, likedAt: parseDate(it.created_at) });
  }
  return out;
}

/** `/me/play-history/tracks` items: `{played_at (ms), track}`. */
export function parseHistory(items: unknown[]): HistoryEntry[] {
  const out: HistoryEntry[] = [];
  for (const it of items) {
    if (!isObj(it)) continue;
    const t = parseTrack(it.track);
    if (t) out.push({ track: t, playedAt: num(it.played_at) ?? 0 });
  }
  return out;
}

// ---- Pictures --------------------------------------------------------------------------------

/** The same picture whatever size suffix the address carries ("-large.", "-t300x300." ...). */
export function artworkBase(u: string | null): string | null {
  return u ? u.replace(/-(large|t\d+x\d+|crop|original)\./, '-.') : null;
}
/** SoundCloud images end in "-large.jpg" (100 px); other sizes are the same file with another suffix. */
export function artworkSized(u: string | null, size = 't300x300'): string | null {
  if (!u) return null;
  return u.includes('-large.') ? u.replace('-large.', `-${size}.`) : u;
}

// ---- Playlists, albums, artists ------------------------------------------------------------------

/** A playlist or album from /me/library/all (the item wraps it in a "playlist" key). */
export interface PlaylistItem {
  id: number; title: string; trackCount: number; artworkUrl: string | null; permalinkUrl: string | null;
  isAlbum: boolean; isPublic: boolean; ownerId: number; ownerName: string;
}

export function parsePlaylistItem(item: unknown): PlaylistItem | null {
  if (!isObj(item) || !isObj(item.playlist)) return null;
  const p = item.playlist;
  const id = num(p.id);
  if (id === undefined) return null;
  const owner = isObj(p.user) ? p.user : undefined;
  return {
    id, title: str(p.title) ?? '', trackCount: num(p.track_count) ?? 0,
    artworkUrl: url(p.artwork_url), permalinkUrl: url(p.permalink_url),
    isAlbum: typeof p.is_album === 'boolean' ? p.is_album : str(p.set_type) === 'album',
    isPublic: typeof p.public === 'boolean' ? p.public : true,
    ownerId: num(p.user_id) ?? num(owner?.id) ?? 0, ownerName: str(owner?.username) ?? '',
  };
}

/** Library items → playlists without repeats (the site lists some twice). */
export function parseLibraryPlaylists(items: unknown[]): PlaylistItem[] {
  const seen = new Set<number>(), out: PlaylistItem[] = [];
  for (const it of items) {
    const p = parsePlaylistItem(it);
    if (p && !seen.has(p.id)) { seen.add(p.id); out.push(p); }
  }
  return out;
}

/** Albums (yours or liked) go together; other playlists split by who owns them. */
export function shelves(items: PlaylistItem[], meId: number) {
  const s = { own: [] as PlaylistItem[], likedPlaylists: [] as PlaylistItem[], albums: [] as PlaylistItem[] };
  for (const i of items) {
    if (i.isAlbum) s.albums.push(i);
    else if (i.ownerId === meId) s.own.push(i);
    else s.likedPlaylists.push(i);
  }
  return s;
}

export interface Artist { id: number; name: string; avatarUrl: string | null; followers: number; permalinkUrl: string | null }

export function parseArtist(j: unknown): Artist | null {
  if (!isObj(j)) return null;
  const id = num(j.id);
  if (id === undefined) return null;
  return { id, name: str(j.username) ?? '', avatarUrl: url(j.avatar_url), followers: num(j.followers_count) ?? 0, permalinkUrl: url(j.permalink_url) };
}

/** A stand-in cover for a playlist without artwork: the first track with artwork, else the first uploader's avatar. */
export function pickPlaylistCover(tracks: unknown[]): string | null {
  for (const t of tracks) if (isObj(t)) { const u = url(t.artwork_url); if (u) return u; }
  for (const t of tracks) if (isObj(t) && isObj(t.user)) { const u = url(t.user.avatar_url); if (u) return u; }
  return null;
}
/** Ids of non-empty playlists without artwork, each once, at most `cap`. */
export function playlistsNeedingCover(items: PlaylistItem[], cap: number): number[] {
  const seen = new Set<number>(), out: number[] = [];
  for (const p of items) {
    if (p.artworkUrl === null && p.trackCount > 0 && !seen.has(p.id)) { seen.add(p.id); out.push(p.id); if (out.length === cap) break; }
  }
  return out;
}

export interface FavoriteArtist { id: number; name: string; avatarUrl: string | null; plays: number }

/** Most played artists first (ties: name); tracks without an artist id are skipped. */
export function favoriteArtists(tracks: Track[], limit: number): FavoriteArtist[] {
  const by = new Map<number, FavoriteArtist>();
  for (const t of tracks) {
    if (t.artistId === 0) continue;
    const a = by.get(t.artistId);
    if (a) { a.plays++; if (a.avatarUrl === null) a.avatarUrl = t.artistAvatarUrl; }
    else by.set(t.artistId, { id: t.artistId, name: t.artist, avatarUrl: t.artistAvatarUrl, plays: 1 });
  }
  return [...by.values()].sort((a, b) => b.plays - a.plays || a.name.toLowerCase().localeCompare(b.name.toLowerCase())).slice(0, limit);
}

// ---- "Свежее от подписок" -----------------------------------------------------------------------

export const FRESH = { maxArtists: 60, parallel: 4, windowDays: 60, maxTracks: 20 };

/** Artists with unread updates first (the site's order), then the rest of the followings; no repeats. */
export function artistOrder(shortcuts: number[], followings: number[], cap: number): number[] {
  const seen = new Set<number>(), out: number[] = [];
  for (const id of [...shortcuts, ...followings]) {
    if (seen.has(id)) continue;
    seen.add(id); out.push(id);
    if (out.length === cap) break;
  }
  return out;
}

/** Tracks of the last 60 days, newest first, each track once, at most 20. */
export function buildFresh(tracks: Track[], now: number): Track[] {
  const cutoff = now - FRESH.windowDays * DAY;
  const dated: { t: Track; d: number }[] = [];
  for (const t of tracks) {
    const d = releaseDate(t, now);
    if (d !== null && d >= cutoff && t.permalinkUrl !== null) dated.push({ t, d });
  }
  dated.sort((a, b) => b.d - a.d || b.t.id - a.t.id);
  const seen = new Set<number>(), out: Track[] = [];
  for (const { t } of dated) {
    if (seen.has(t.id)) continue;
    seen.add(t.id); out.push(t);
    if (out.length === FRESH.maxTracks) break;
  }
  return out;
}

/** "now", "5h", "3d", "2w", "1mo": the short ages of the reference app. */
export function ageLabel(date: number | null, now: number): string {
  if (date === null) return '';
  const s = Math.max(0, now - date) / 1000;
  const h = Math.floor(s / 3600), d = Math.floor(s / 86_400);
  if (h < 1) return 'now';
  if (d < 1) return `${h}h`;
  if (d < 7) return `${d}d`;
  if (d < 30) return `${Math.floor(d / 7)}w`;
  return `${Math.floor(d / 30)}mo`;
}

// ---- Month in music -----------------------------------------------------------------------------

export interface MonthStats { plays: number; minutes: number; topArtist: string | null; spanDays: number; perDay: number[] }

export function monthStats(history: HistoryEntry[], now: number): MonthStats {
  const st: MonthStats = { plays: 0, minutes: 0, topArtist: null, spanDays: 0, perDay: new Array(30).fill(0) };
  const cutoff = now - 30 * DAY;
  const artists = new Map<string, number>();
  let ms = 0, oldest: number | null = null;
  for (const e of history) {
    if (e.playedAt < cutoff || e.playedAt > now + 3_600_000) continue;
    st.plays++;
    if (oldest === null || e.playedAt < oldest) oldest = e.playedAt;
    ms += e.track.durationMs;
    if (e.track.artist) artists.set(e.track.artist, (artists.get(e.track.artist) ?? 0) + 1);
    const daysAgo = Math.trunc((now - e.playedAt) / DAY);
    st.perDay[29 - Math.min(Math.max(daysAgo, 0), 29)]++;
  }
  if (oldest !== null) st.spanDays = Math.min(30, Math.max(1, Math.ceil((now - oldest) / DAY)));
  st.minutes = Math.round(ms / 60_000);
  const top = [...artists.entries()].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1))[0];
  st.topArtist = top ? top[0] : null;
  return st;
}

// ---- History by day -----------------------------------------------------------------------------

export interface HistoryDay { title: string; entries: HistoryEntry[] }

/** Play history grouped by local day: "Сегодня", "Вчера", then "24 ноября". `timeZone` is for tests. */
export function groupHistoryByDay(entries: HistoryEntry[], now: number, timeZone?: string): HistoryDay[] {
  const fmt = new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' });
  const dayNum = (ms: number) => {
    const p = Object.fromEntries(fmt.formatToParts(new Date(ms)).map((x) => [x.type, x.value]));
    return Date.UTC(Number(p.year), Number(p.month) - 1, Number(p.day)) / DAY;
  };
  const title = new Intl.DateTimeFormat('ru-RU', { timeZone, day: 'numeric', month: 'long' });
  const today = dayNum(now);
  const order: number[] = [], by = new Map<number, HistoryEntry[]>();
  for (const e of [...entries].sort((a, b) => b.playedAt - a.playedAt)) {
    const d = dayNum(e.playedAt);
    if (!by.has(d)) { by.set(d, []); order.push(d); }
    by.get(d)!.push(e);
  }
  return order.map((d) => {
    const ago = today - d;
    return { title: ago === 0 ? 'Сегодня' : ago === 1 ? 'Вчера' : title.format(new Date(d * DAY + 12 * 3_600_000)), entries: by.get(d)! };
  });
}

// ---- Small text helpers -------------------------------------------------------------------------

/** 999 -> "999", 10700 -> "10.7K", 6600000 -> "6.6M" */
export function compact(n: number): string {
  const trim = (s: string) => s.replace(/\.0$/, '');
  if (n >= 1_000_000) return trim((n / 1_000_000).toFixed(1)) + 'M';
  if (n >= 1_000) return trim((n / 1_000).toFixed(1)) + 'K';
  return String(n);
}

/** "Доброй ночи / Доброе утро / Добрый день / Добрый вечер" by the local hour. */
export function greeting(hour: number): string {
  if (hour >= 5 && hour < 12) return 'Доброе утро';
  if (hour >= 12 && hour < 18) return 'Добрый день';
  if (hour >= 18 && hour < 23) return 'Добрый вечер';
  return 'Доброй ночи';
}

/** True when two soundcloud.com addresses are the same page (query and trailing slash do not count). */
export function samePage(a: string | null, b: string | null): boolean {
  if (!a || !b) return false;
  const norm = (u: string) => { try { return decodeURIComponent(new URL(u).pathname).toLowerCase().replace(/\/+$/, ''); } catch { return ''; } };
  const x = norm(a);
  return x !== '' && x === norm(b);
}

/** "14:05" in the local time zone (or `timeZone`, for tests). */
export function clockTime(ms: number, timeZone?: string): string {
  return new Intl.DateTimeFormat('ru-RU', { timeZone, hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(ms));
}

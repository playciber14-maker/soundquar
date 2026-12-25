// The playlist page: one playlist, album, chart or mix with all of its tracks (W4). The site gives the first
// tracks in full and the rest as bare ids; the rest is loaded 50 at a time, in order, as the page scrolls or
// as a search needs them. Mac: PlaylistModel.swift (stage 21).
import { userMessage } from './api';
import type { CatalogPlaylist } from './catalog';
import type { TrackPool } from './catalog-model';
import type { DataApi } from './data';
import { parseTrack, type PlaylistItem, type Track } from './models';

type Json = Record<string, unknown>;
const isObj = (x: unknown): x is Json => !!x && typeof x === 'object' && !Array.isArray(x);
const num = (x: unknown): number | undefined => (typeof x === 'number' && Number.isFinite(x) ? x : undefined);
const str = (x: unknown): string | undefined => (typeof x === 'string' ? x : undefined);
const url = (x: unknown): string | null => { const s = str(x); return s && s.length > 0 ? s : null; };

export const BATCH = 50;
export type PlaylistKind = 'playlist' | 'album' | 'chart' | 'mix';
export const KIND_LABELS: Record<PlaylistKind, string> = { playlist: 'Плейлист', album: 'Альбом', chart: 'Чарт', mix: 'Микс' };

/** What a card knows about a playlist before it is opened. */
export interface PlaylistRef {
  id: string;                 // numeric id, or the urn of a SoundCloud-made playlist
  isSystem: boolean;
  title: string; subtitle: string; artworkUrl: string | null; permalinkUrl: string | null;
  trackCount: number; likes: number; isAlbum: boolean; genre: string | null;
}
export const refFromCatalog = (p: CatalogPlaylist): PlaylistRef => ({
  id: p.id, isSystem: p.isSystem, title: p.title, subtitle: p.subtitle, artworkUrl: p.artworkUrl, permalinkUrl: p.permalinkUrl,
  trackCount: p.trackCount, likes: p.likes, isAlbum: p.isAlbum, genre: p.genre,
});
export const refFromItem = (p: PlaylistItem): PlaylistRef => ({
  id: String(p.id), isSystem: false, title: p.title, subtitle: p.ownerName, artworkUrl: p.artworkUrl, permalinkUrl: p.permalinkUrl,
  trackCount: p.trackCount, likes: 0, isAlbum: p.isAlbum, genre: null,
});

export interface PlaylistInfo {
  ref: PlaylistRef;
  kind: PlaylistKind;
  title: string; owner: string; artworkUrl: string | null; permalinkUrl: string | null;
  likes: number; durationMs: number | null;
  ids: number[];              // every track, in the playlist's order
  full: Track[];              // the tracks the answer already carried in full
}

export function kindOf(ref: PlaylistRef): PlaylistKind {
  if (ref.isSystem) return ref.genre !== null ? 'chart' : 'mix';
  return ref.isAlbum ? 'album' : 'playlist';
}

/** The answer of /playlists/{id} or /system-playlists/{urn}; what it lacks is filled in from the card. */
export function parsePlaylistDetail(j: unknown, ref: PlaylistRef): PlaylistInfo | null {
  if (!isObj(j) || !Array.isArray(j.tracks)) return null;
  const ids: number[] = [], full: Track[] = [];
  for (const raw of j.tracks) {
    const id = isObj(raw) ? num(raw.id) : undefined;
    if (id === undefined) continue;
    ids.push(id);
    if (isObj(raw) && typeof raw.title === 'string') { const t = parseTrack(raw); if (t) full.push(t); }
  }
  const owner = isObj(j.user) ? str(j.user.username) : undefined;
  const isAlbum = typeof j.is_album === 'boolean' ? j.is_album : str(j.set_type) === 'album' || ref.isAlbum;
  return {
    ref: { ...ref, isAlbum },
    kind: kindOf({ ...ref, isAlbum }),
    title: str(j.title) || ref.title,
    owner: owner ?? (ref.subtitle || (ref.isSystem ? str(j.short_description) ?? '' : '')),
    artworkUrl: url(j.calculated_artwork_url) ?? url(j.artwork_url) ?? ref.artworkUrl,
    permalinkUrl: url(j.permalink_url) ?? ref.permalinkUrl,
    likes: num(j.likes_count) ?? ref.likes,
    durationMs: num(j.duration) ?? null,
    ids, full,
  };
}

export interface PlaylistRow { index: number; track: Track }
export interface PlaylistView {
  state: 'idle' | 'loading' | 'ready' | 'failed';
  message: string | null;
  info: PlaylistInfo | null;
  query: string;
  rows: PlaylistRow[];        // loaded tracks (all, or the ones matching the query), in the playlist's order
  total: number;
  remaining: number;          // tracks not loaded yet
  loadingMore: boolean;
  moreError: string | null;
}

const EMPTY: PlaylistView = { state: 'idle', message: null, info: null, query: '', rows: [], total: 0, remaining: 0, loadingMore: false, moreError: null };
const words = (q: string) => q.toLowerCase().split(/\s+/).filter(Boolean);

export class PlaylistModel {
  private view: PlaylistView = EMPTY;
  private subs = new Set<() => void>();
  private token = 0;
  private ids: number[] = [];
  private missing = new Set<number>();
  private cache = new Map<string, PlaylistInfo>();
  private busy: Promise<void> | null = null;

  /** `fake` stands in for the site in browser previews (invented data). */
  constructor(private data: DataApi, private pool: TrackPool, private fake?: (ref: PlaylistRef) => PlaylistInfo & { tracks: Track[] }) {}

  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  private set(patch: Partial<PlaylistView>) { this.view = { ...this.view, ...patch }; this.subs.forEach((f) => f()); }

  private pending(): number[] { return this.ids.filter((id) => !this.missing.has(id) && !this.pool.peek(id)); }
  private rows(query: string): PlaylistRow[] {
    const q = words(query), out: PlaylistRow[] = [];
    this.ids.forEach((id, index) => {
      const track = this.pool.peek(id);
      if (!track) return;
      if (q.length) { const h = `${track.title} ${track.artist}`.toLowerCase(); if (!q.every((w) => h.includes(w))) return; }
      out.push({ index, track });
    });
    return out;
  }
  private refresh(patch: Partial<PlaylistView> = {}) {
    const query = patch.query ?? this.view.query;
    this.set({ rows: this.rows(query), remaining: this.pending().length, total: this.ids.length - this.missing.size, ...patch });
  }

  /** Opens a playlist; one opened earlier in this session shows at once. */
  async open(ref: PlaylistRef): Promise<void> {
    const token = ++this.token;
    this.busy = null;
    this.missing = new Set();
    if (this.fake && !this.cache.has(ref.id)) {
      const { tracks, ...info } = this.fake(ref);
      this.pool.remember(tracks); this.cache.set(ref.id, info);
    }
    const cached = this.cache.get(ref.id);
    if (cached) {
      this.ids = cached.ids; this.pool.remember(cached.full);
      this.view = { ...EMPTY, state: 'ready', info: cached }; this.refresh();
    } else {
      this.ids = [];
      this.set({ ...EMPTY, state: 'loading', info: { ref, kind: kindOf(ref), title: ref.title, owner: ref.subtitle, artworkUrl: ref.artworkUrl, permalinkUrl: ref.permalinkUrl, likes: ref.likes, durationMs: null, ids: [], full: [] } });
      let info: PlaylistInfo | null;
      try { info = parsePlaylistDetail(await this.data.playlist(ref.id, ref.isSystem), ref); }
      catch (e) { if (token === this.token) this.set({ state: 'failed', message: userMessage(e) }); return; }
      if (token !== this.token) return;
      if (!info) { this.set({ state: 'failed', message: 'Не удалось прочитать плейлист.' }); return; }
      this.pool.remember(info.full);
      this.cache.set(ref.id, info);
      this.ids = info.ids;
      this.view = { ...EMPTY, state: 'ready', info }; this.refresh();
    }
    await this.loadMore();
  }

  /** A track was put at the end of playlist `id` in the app: its page follows, open or not. */
  noteAdded(t: Track, id: number) {
    const key = String(id), open = this.view.info?.ref.id === key, old = this.cache.get(key);
    if (old) {
      if (old.ids.includes(t.id)) return;
      const info = { ...old, ids: [...old.ids, t.id], durationMs: old.durationMs === null ? null : old.durationMs + t.durationMs };
      this.cache.set(key, info);
      this.pool.remember([t]);
      if (open && this.view.state === 'ready') { this.ids = info.ids; this.missing.delete(t.id); this.refresh({ info }); }
    } else if (open && this.view.info) void this.open(this.view.info.ref);      // it was being read just now, or could not be read: read it anew
  }

  /** The next batch of tracks that are not loaded yet (a call during a load waits for it). */
  loadMore(): Promise<void> {
    if (this.busy) return this.busy;
    const token = this.token;
    const next = this.pending().slice(0, BATCH);
    if (this.view.state !== 'ready' || next.length === 0) return Promise.resolve();
    this.set({ loadingMore: true, moreError: null });
    const run = (async () => {
      try {
        const got = await this.pool.hydrate(next);
        if (token !== this.token) return;
        const have = new Set(got.map((t) => t.id));
        for (const id of next) if (!have.has(id)) this.missing.add(id);      // deleted or private: skipped for good
        this.refresh({ loadingMore: false });
      } catch (e) {
        if (token === this.token) this.refresh({ loadingMore: false, moreError: userMessage(e) });
      } finally { if (token === this.token) this.busy = null; }
    })();
    this.busy = run;
    return run;
  }

  /** Filters by title and artist. A search needs every track, so the rest is loaded behind it. */
  async setQuery(query: string): Promise<void> {
    this.refresh({ query });
    const token = this.token;
    while (token === this.token && this.view.query === query && words(query).length > 0 && this.view.remaining > 0 && !this.view.moreError) {
      await this.loadMore();
    }
  }
}

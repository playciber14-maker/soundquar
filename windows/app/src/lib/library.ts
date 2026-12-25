// Everything the Library and History pages show, computed from the user's likes, play history, playlists
// and followings (Mac: LibraryModel.swift). One model for both pages: History reads `snapshot.history`.
import { clearCache, loadCache, saveCache, type TextStore } from './cache';
import { DataApi } from './data';
import { userMessage } from './api';
import { fingerprint, type GenreFingerprint } from './genres';
import {
  FRESH, artistOrder, buildFresh, favoriteArtists, monthStats, playlistsNeedingCover, shelves,
  type Artist, type FavoriteArtist, type HistoryEntry, type MonthStats, type PlaylistItem, type Track, type UserProfile,
} from './models';

export interface LibrarySnapshot {
  profile: UserProfile;
  fingerprint: GenreFingerprint | null;
  recent: Track[];
  liked: Track[];
  likedPool: Track[];
  month: MonthStats;
  ownPlaylists: PlaylistItem[];
  likedPlaylists: PlaylistItem[];
  likedAlbums: PlaylistItem[];
  artists: Artist[];
  fresh: Track[];
  likedCount: number;
  historyCount: number;
  topArtists: FavoriteArtist[];
  history: HistoryEntry[];
}

export type LibraryState = { kind: 'idle' } | { kind: 'loading' } | { kind: 'ready' } | { kind: 'failed'; message: string };

export interface LibraryView {
  state: LibraryState;
  snapshot: LibrarySnapshot | null;
  refreshing: boolean;            // a background refresh of data that is already shown
  freshLoading: boolean;
  shownFrom: number | null;       // when the shown data was saved (set while it is a saved copy or a refresh failed)
  refreshError: string | null;    // why the last background refresh failed (the saved data stays on screen)
}

export const LIBRARY_CACHE = 'library';

const isArr = (x: unknown): x is unknown[] => Array.isArray(x);
export function isSnapshot(x: unknown): x is LibrarySnapshot {
  if (!x || typeof x !== 'object') return false;
  const s = x as Record<string, unknown>;
  const p = s.profile as Record<string, unknown> | null;
  return !!p && typeof p.id === 'number' && typeof p.username === 'string' &&
    ['recent', 'liked', 'likedPool', 'ownPlaylists', 'likedPlaylists', 'likedAlbums', 'artists', 'fresh', 'topArtists', 'history'].every((k) => isArr(s[k])) &&
    typeof s.likedCount === 'number' && typeof s.historyCount === 'number' &&
    !!s.month && isArr((s.month as MonthStats).perDay);
}

const emptySnapshot = (me: UserProfile): LibrarySnapshot => ({
  profile: me, fingerprint: null, recent: [], liked: [], likedPool: [], month: monthStats([], 0), ownPlaylists: [], likedPlaylists: [],
  likedAlbums: [], artists: [], fresh: [], likedCount: 0, historyCount: 0, topArtists: [], history: [],
});

/** The loaded shelf with what was changed in the app meanwhile: never fewer tracks than the app has just written, a new one first. */
export function mergeNoted(own: PlaylistItem[], noted: PlaylistItem[]): PlaylistItem[] {
  let out = own;
  for (const p of noted) {
    out = out.some((x) => x.id === p.id)
      ? out.map((x) => (x.id === p.id ? { ...x, trackCount: Math.max(x.trackCount, p.trackCount), artworkUrl: x.artworkUrl ?? p.artworkUrl } : x))
      : [p, ...out];
  }
  return out;
}

export class LibraryModel {
  private view: LibraryView = { state: { kind: 'idle' }, snapshot: null, refreshing: false, freshLoading: false, shownFrom: null, refreshError: null };
  private subs = new Set<() => void>();
  private loading = false;
  private triedDisk = false;
  private cachedUserId: number | null = null;
  /** Playlists made and filled in the app since the last load: the site's list may show them a little later. */
  private noted: { at: number; item: PlaylistItem }[] = [];

  constructor(private data: DataApi, private store: TextStore, private now: () => number = () => Date.now()) {}

  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  private set(patch: Partial<LibraryView>) { this.view = { ...this.view, ...patch }; this.subs.forEach((f) => f()); }

  /** First visit: show the saved copy at once (if any) and refresh in the background.
   *  Later visits: nothing to do. A failed first load is retried on the next visit. */
  async loadIfNeeded(): Promise<void> {
    if (!this.triedDisk) {
      this.triedDisk = true;
      const saved = await loadCache(this.store, LIBRARY_CACHE, isSnapshot);
      if (saved) {
        this.cachedUserId = saved.userId;
        this.set({ snapshot: saved.value, state: { kind: 'ready' }, shownFrom: saved.savedAt });
      }
    }
    const v = this.view;
    if (v.state.kind === 'idle' || v.state.kind === 'failed') return this.refresh();
    if (v.state.kind === 'ready' && v.shownFrom !== null && !v.refreshing && v.refreshError === null) return this.refresh();
  }

  async refresh(): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    this.set({ refreshError: null, ...(this.view.state.kind === 'ready' ? { refreshing: true } : { state: { kind: 'loading' } as LibraryState }) });
    try { await this.load(); } finally { this.loading = false; this.set({ refreshing: false }); }
  }

  /** Forget the saved copy (Settings). What is on screen stays until the next refresh. */
  async forgetSaved(): Promise<void> { await clearCache(this.store); this.cachedUserId = null; }

  /** Preview renders: show made-up data and never touch the network or the saved copy. */
  showPreview(s: LibrarySnapshot) { this.triedDisk = true; this.set({ snapshot: s, state: { kind: 'ready' } }); }

  // ---- playlists changed in the app (0.14.0) ----
  /** A playlist made in the app: first on the shelf at once, with the cover of its first track. */
  noteCreated(p: PlaylistItem, first: Track | null) {
    const item = { ...p, artworkUrl: p.artworkUrl ?? first?.artworkUrl ?? null };
    this.note(item);
    this.setOwn((own) => [item, ...own.filter((x) => x.id !== item.id)]);
  }
  /** A track was put into an own playlist, which has `count` tracks now. */
  noteAdded(t: Track, id: number, count: number) {
    const old = this.view.snapshot?.ownPlaylists.find((p) => p.id === id);
    if (!old) return;
    const item = { ...old, trackCount: count, artworkUrl: old.artworkUrl ?? t.artworkUrl };
    this.note(item);
    this.setOwn((own) => own.map((x) => (x.id === id ? item : x)));
  }
  private note(item: PlaylistItem) { this.noted = [...this.noted.filter((n) => n.item.id !== item.id), { at: this.now(), item }]; }
  private setOwn(change: (own: PlaylistItem[]) => PlaylistItem[]) {
    const s = this.view.snapshot;
    if (s) this.set({ snapshot: { ...s, ownPlaylists: change(s.ownPlaylists) } });
  }

  private async load(): Promise<void> {
    const began = this.now();
    try {
      const me = await this.data.me();
      // Saved data of another account must not stay on screen.
      if (this.cachedUserId !== null && this.cachedUserId !== me.id) {
        this.cachedUserId = null;
        this.noted = [];
        await clearCache(this.store);
        this.set({ snapshot: emptySnapshot(me), shownFrom: null, state: { kind: 'loading' }, refreshing: false });
      }
      const likes = await this.data.likedTracks(500);
      const history = await this.data.playHistory(500);
      const old = this.view.snapshot;

      // Everything is built aside and shown at once, so data already on screen does not flicker.
      const snap = emptySnapshot(me);
      snap.likedCount = likes.length; snap.historyCount = history.length;
      snap.liked = likes.slice(0, 20).map((l) => l.track);
      snap.likedPool = likes.map((l) => l.track);
      // Each play counts, so what you replay weighs more; likes add what you chose to keep. Tracks without a
      // genre stay out of the percentages (the user's decision) but are counted in the caption.
      snap.fingerprint = fingerprint([...likes.map((l) => l.track), ...history.map((h) => h.track)], 5, false);
      const newestFirst = [...history].sort((a, b) => b.playedAt - a.playedAt);
      const seen = new Set<number>();
      snap.recent = newestFirst.map((h) => h.track).filter((t) => (seen.has(t.id) ? false : (seen.add(t.id), true))).slice(0, 14);
      snap.month = monthStats(history, this.now());
      snap.topArtists = favoriteArtists(history.map((h) => h.track), 8);
      snap.history = newestFirst.slice(0, 200);

      // Secondary shelves: if one of them fails the page still shows likes and history (a failed one keeps
      // what is already on screen).
      try {
        const sh = shelves(await this.data.libraryPlaylists(), me.id);
        const covers = await this.missingCovers([...sh.own, ...sh.likedPlaylists, ...sh.albums], old);
        const withCovers = (l: PlaylistItem[]) => l.map((p) => (p.artworkUrl === null && covers.has(p.id) ? { ...p, artworkUrl: covers.get(p.id)! } : p));
        snap.ownPlaylists = withCovers(sh.own); snap.likedPlaylists = withCovers(sh.likedPlaylists); snap.likedAlbums = withCovers(sh.albums);
      } catch {
        if (old) { snap.ownPlaylists = this.view.snapshot?.ownPlaylists ?? old.ownPlaylists; snap.likedPlaylists = old.likedPlaylists; snap.likedAlbums = old.likedAlbums; }
      }
      try { snap.artists = await this.data.followings(); } catch { snap.artists = old?.artists ?? []; }
      snap.fresh = old?.fresh ?? [];                       // replaced below once the new feed is ready
      // a list asked for before a playlist was changed here does not know the change yet
      this.noted = this.noted.filter((n) => n.at >= began);
      snap.ownPlaylists = mergeNoted(snap.ownPlaylists, this.noted.map((n) => n.item));
      this.set({ snapshot: snap, state: { kind: 'ready' }, shownFrom: null });

      this.set({ freshLoading: true });
      try { snap.fresh = await this.loadFresh(snap.artists); } finally { this.set({ freshLoading: false }); }
      snap.ownPlaylists = this.view.snapshot?.ownPlaylists ?? snap.ownPlaylists;       // changed here while the feed was loading
      this.set({ snapshot: { ...snap } });
      this.cachedUserId = me.id;
      await saveCache(this.store, LIBRARY_CACHE, snap, me.id, this.now());
    } catch (e) {
      const message = userMessage(e);
      if (this.view.state.kind === 'ready') this.set({ refreshError: message, shownFrom: this.view.shownFrom ?? this.now() }); // keep the saved data on screen
      else this.set({ state: { kind: 'failed', message } });
    }
  }

  /** Playlists without their own artwork get the cover of their first track that has one.
   *  At most 30 requests, 4 at a time; a failed one just keeps the placeholder. */
  private async missingCovers(items: PlaylistItem[], old: LibrarySnapshot | null): Promise<Map<number, string>> {
    const covers = new Map<number, string>();
    const ids = playlistsNeedingCover(items, 30);
    if (!ids.length) return covers;
    const known = new Map<number, string>();                // covers found earlier are reused, so a refresh does not ask again
    for (const p of [...(old?.ownPlaylists ?? []), ...(old?.likedPlaylists ?? []), ...(old?.likedAlbums ?? [])]) if (p.artworkUrl) known.set(p.id, p.artworkUrl);
    const toAsk: number[] = [];
    for (const id of ids) { const k = known.get(id); if (k) covers.set(id, k); else toAsk.push(id); }
    await Promise.all(toAsk.map(async (id) => { try { const u = await this.data.playlistCover(id); if (u) covers.set(id, u); } catch { /* keep the placeholder */ } }));
    return covers;
  }

  /** "Свежее от подписок": newest own tracks of followed artists (no reposts). Never fails the page. */
  private async loadFresh(artists: Artist[]): Promise<Track[]> {
    if (!artists.length) return [];
    let shortcuts: number[] = [];
    try { shortcuts = await this.data.artistShortcutIds(); } catch { /* the order just loses its hint */ }
    const ids = artistOrder(shortcuts, artists.map((a) => a.id), FRESH.maxArtists);
    const all: Track[] = [];
    await Promise.all(ids.map(async (id) => { try { all.push(...(await this.data.userTracks(id, 5))); } catch { /* one artist must not break the feed */ } }));
    return buildFresh(all, this.now());
  }
}

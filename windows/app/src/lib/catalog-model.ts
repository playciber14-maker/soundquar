// Everything the Catalog page shows. All of it comes from SoundCloud's own Discover data (`/mixed-selections`),
// its genre charts and its search; nothing is made up (Mac: CatalogModel.swift).
import { clearCache, loadCache, saveCache, type TextStore } from './cache';
import { userMessage } from './api';
import {
  parseCatalogPlaylist, parseMixedSelections, pickShowcase, shuffled, tasteMatches,
  type CatalogPlaylist, type CatalogSection, type TasteRow,
} from './catalog';
import type { DataApi } from './data';
import type { GenreFingerprint } from './genres';
import { parseArtist, parseTrack, type Artist, type Track } from './models';

export type SearchFilter = 'tracks' | 'playlists' | 'albums' | 'users';
export type SearchResults =
  | { kind: 'none' } | { kind: 'loading' } | { kind: 'failed'; message: string }
  | { kind: 'tracks'; items: Track[] } | { kind: 'playlists'; items: CatalogPlaylist[] } | { kind: 'users'; items: Artist[] };

export interface CatalogSnapshot {
  sections: CatalogSection[]; charts: CatalogPlaylist[]; showcase: CatalogPlaylist | null; taste: TasteRow[]; skippedGenres: string[];
}
export type CatalogState = { kind: 'idle' } | { kind: 'loading' } | { kind: 'ready' } | { kind: 'failed'; message: string };

export interface CatalogView extends CatalogSnapshot {
  state: CatalogState;
  openChart: CatalogPlaylist | null;
  openChartTracks: Track[];
  openChartLoading: boolean;
  results: SearchResults;
  refreshing: boolean;
  shownFrom: number | null;
  refreshError: string | null;
}

export const CATALOG_CACHE = 'catalog';
export const TASTE_ROW_SIZE = 10;
const isArr = Array.isArray;
export function isCatalogSnapshot(x: unknown): x is CatalogSnapshot {
  if (!x || typeof x !== 'object') return false;
  const s = x as Record<string, unknown>;
  return ['sections', 'charts', 'taste', 'skippedGenres'].every((k) => isArr(s[k]));
}

/** Bare ids → full tracks, remembering what was already loaded (shared by the Catalog and Home). */
export class TrackPool {
  private cache = new Map<number, Track>();
  constructor(private data: DataApi) {}
  remember(tracks: Track[]) { for (const t of tracks) this.cache.set(t.id, t); }
  peek(id: number): Track | undefined { return this.cache.get(id); }
  async hydrate(ids: number[]): Promise<Track[]> {
    const missing = ids.filter((id) => !this.cache.has(id));
    if (missing.length) this.remember(await this.data.tracks(missing));
    return ids.map((id) => this.cache.get(id)).filter((t): t is Track => t !== undefined);
  }
  /** Never throws: a failure gives no tracks. */
  async tracks(ids: number[]): Promise<Track[]> { try { return await this.hydrate(ids); } catch { return []; } }
}

export class CatalogModel {
  private view: CatalogView = {
    state: { kind: 'idle' }, sections: [], charts: [], showcase: null, taste: [], skippedGenres: [],
    openChart: null, openChartTracks: [], openChartLoading: false, results: { kind: 'none' }, refreshing: false, shownFrom: null, refreshError: null,
  };
  private subs = new Set<() => void>();
  private loading = false;
  private triedDisk = false;
  private fingerprint: GenreFingerprint | null = null;
  private userId: number | null = null;
  private savedUserId: number | null = null;
  private searchToken = 0;
  private tasteKey = '';

  constructor(private data: DataApi, private pool: TrackPool, private store: TextStore, private now: () => number = () => Date.now(), private rnd: () => number = Math.random) {}

  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  private set(patch: Partial<CatalogView>) { this.view = { ...this.view, ...patch }; this.subs.forEach((f) => f()); }

  private snapshot(): CatalogSnapshot {
    const v = this.view;
    return { sections: v.sections, charts: v.charts, showcase: v.showcase, taste: v.taste, skippedGenres: v.skippedGenres };
  }
  private async save() {
    const v = this.view;
    if (v.state.kind !== 'ready' || (v.sections.length === 0 && v.charts.length === 0)) return;
    await saveCache(this.store, CATALOG_CACHE, this.snapshot(), this.userId ?? this.savedUserId, this.now());
  }

  /** First visit: show the saved copy at once (if any) and refresh in the background. */
  async loadIfNeeded(): Promise<void> {
    if (!this.triedDisk) {
      this.triedDisk = true;
      const saved = await loadCache(this.store, CATALOG_CACHE, isCatalogSnapshot);
      if (saved) {
        this.savedUserId = saved.userId;
        for (const row of saved.value.taste) this.pool.remember(row.tracks);          // no need to ask again
        this.set({ ...saved.value, showcase: saved.value.showcase ?? null, state: { kind: 'ready' }, shownFrom: saved.savedAt });
      }
    }
    const v = this.view;
    if (v.state.kind === 'idle' || v.state.kind === 'failed') return this.refresh();
    if (v.state.kind === 'ready' && v.shownFrom !== null && !v.refreshing && v.refreshError === null) return this.refresh();
  }

  async refresh(): Promise<void> {
    if (this.loading) return;
    this.loading = true;
    this.set({ refreshError: null, ...(this.view.state.kind === 'ready' ? { refreshing: true } : { state: { kind: 'loading' } as CatalogState }) });
    try {
      const r = parseMixedSelections(await this.data.mixedSelections());
      this.set({ sections: r.sections, charts: r.charts, showcase: pickShowcase(r.sections), state: { kind: 'ready' }, shownFrom: null });
      await this.rebuildTaste(true);
      await this.save();
    } catch (e) {
      const message = userMessage(e);
      if (this.view.state.kind === 'ready') this.set({ refreshError: message, shownFrom: this.view.shownFrom ?? this.now() });
      else this.set({ state: { kind: 'failed', message } });
    } finally {
      this.loading = false;
      this.set({ refreshing: false });
    }
  }

  /** The Library's fingerprint arrives separately (it may still be loading when the Catalog opens).
   *  A saved copy made for another account is dropped (its taste rows are not this user's). */
  async setFingerprint(fp: GenreFingerprint | null, userId: number | null): Promise<void> {
    this.userId = userId;
    if (this.savedUserId !== null && userId !== null && this.savedUserId !== userId) {
      this.savedUserId = null;
      await clearCache(this.store);
      this.set({ taste: [], skippedGenres: [] });
      this.tasteKey = '';
    }
    const key = fp ? JSON.stringify(fp.shares.map((s) => [s.name, s.percent])) : '';
    if (key === this.tasteKey && this.fingerprint) return;
    this.fingerprint = fp;
    await this.rebuildTaste(false);
  }

  private async rebuildTaste(force: boolean) {
    // Without the fingerprint yet (the Library is still loading) keep the saved rows on screen.
    if (this.view.charts.length === 0 || !this.fingerprint) return;
    const key = JSON.stringify(this.fingerprint.shares.map((s) => [s.name, s.percent]));
    if (!force && key === this.tasteKey) return;
    this.tasteKey = key;
    const m = tasteMatches(this.fingerprint, this.view.charts);
    const rows: TasteRow[] = [];
    for (const r of m.rows) {
      rows.push({ ...r, tracks: await this.pool.tracks(r.chart.trackIds.slice(0, TASTE_ROW_SIZE)) });
    }
    this.set({ taste: rows, skippedGenres: m.skipped });
    await this.save();
  }

  /** "Перемешать": other tracks from the same charts. */
  async shuffleTaste(): Promise<void> {
    const rows = [...this.view.taste];
    for (let i = 0; i < rows.length; i++) {
      const t = await this.pool.tracks(shuffled(rows[i].chart.trackIds, this.rnd).slice(0, TASTE_ROW_SIZE));
      if (t.length) rows[i] = { ...rows[i], tracks: t };
    }
    this.set({ taste: rows });
  }

  /** "Удиви меня": a random track from a random genre chart. */
  async surprise(): Promise<Track | null> {
    const pool = this.view.charts.filter((c) => c.trackIds.length > 0);
    for (let n = 0; n < 3; n++) {
      if (!pool.length) return null;
      const chart = pool[Math.floor(this.rnd() * pool.length)];
      const id = chart.trackIds[Math.floor(this.rnd() * chart.trackIds.length)];
      const t = (await this.pool.tracks([id]))[0];
      if (t && t.permalinkUrl) return t;
    }
    return null;
  }

  async openChart(chart: CatalogPlaylist): Promise<void> {
    this.set({ openChart: chart, openChartTracks: [], openChartLoading: true });
    const t = await this.pool.tracks(chart.trackIds);
    if (this.view.openChart?.id !== chart.id) return;
    this.set({ openChartTracks: t, openChartLoading: false });
  }
  closeChart() { this.set({ openChart: null, openChartTracks: [], openChartLoading: false }); }

  async search(query: string, filter: SearchFilter): Promise<void> {
    const q = query.trim();
    const token = ++this.searchToken;
    if (!q) return this.set({ results: { kind: 'none' } });
    this.set({ results: { kind: 'loading' } });
    try {
      const raw = await this.data.search(q, filter);
      if (token !== this.searchToken) return;
      if (filter === 'tracks') this.set({ results: { kind: 'tracks', items: raw.map(parseTrack).filter((t): t is Track => t !== null) } });
      else if (filter === 'users') this.set({ results: { kind: 'users', items: raw.map(parseArtist).filter((a): a is Artist => a !== null) } });
      else this.set({ results: { kind: 'playlists', items: raw.map(parseCatalogPlaylist).filter((p): p is CatalogPlaylist => p !== null) } });
    } catch (e) {
      if (token !== this.searchToken) return;
      this.set({ results: { kind: 'failed', message: userMessage(e) } });
    }
  }
  clearSearch() { this.searchToken++; this.set({ results: { kind: 'none' } }); }

  async forgetSaved(): Promise<void> { await clearCache(this.store); this.savedUserId = null; }
  showPreview(s: CatalogSnapshot) { this.triedDisk = true; this.set({ ...s, state: { kind: 'ready' } }); }
}

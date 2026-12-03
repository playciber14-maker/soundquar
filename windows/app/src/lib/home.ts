// The Home page. It reuses what the Library (profile, fingerprint, favourite artists) and the Catalog
// (personal mixes, genre charts) already loaded, and adds: the "flow" (the user's personal SoundCloud mix),
// one fresh track for each favourite artist, and "deeper" (little-known tracks from the charts of the user's
// genres). Saved to disk like the other pages (Mac: HomeModel.swift).
import { clearCache, loadCache, saveCache, type TextStore } from './cache';
import { deeperPick, parseCatalogPlaylist, personalMixes, shuffled, tasteMatches, type CatalogPlaylist, type CatalogSection } from './catalog';
import { TrackPool } from './catalog-model';
import type { DataApi } from './data';
import type { GenreFingerprint } from './genres';
import type { FavoriteArtist, Track } from './models';

export interface HomeSnapshot {
  mix: CatalogPlaylist | null;
  mixTracks: Track[];
  secondMix: CatalogPlaylist | null;
  secondMixTracks: Track[];
  favoriteFresh: Record<string, Track>;          // artist id -> one newest track
  deeper: Track[];
}
export interface HomeView extends HomeSnapshot { loading: boolean }

export const HOME_CACHE = 'home';
export const DEEPER_MAX_PLAYS = 50_000;
export function isHomeSnapshot(x: unknown): x is HomeSnapshot {
  if (!x || typeof x !== 'object') return false;
  const s = x as Record<string, unknown>;
  return Array.isArray(s.mixTracks) && Array.isArray(s.secondMixTracks) && Array.isArray(s.deeper) && !!s.favoriteFresh && typeof s.favoriteFresh === 'object';
}

export class HomeModel {
  private view: HomeView = { mix: null, mixTracks: [], secondMix: null, secondMixTracks: [], favoriteFresh: {}, deeper: [], loading: false };
  private subs = new Set<() => void>();
  private triedDisk = false;
  private lastKey = '';
  private savedUserId: number | null = null;

  constructor(private data: DataApi, private pool: TrackPool, private store: TextStore, private rnd: () => number = Math.random, private now: () => number = () => Date.now()) {}

  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  private set(patch: Partial<HomeView>) { this.view = { ...this.view, ...patch }; this.subs.forEach((f) => f()); }

  showPreview(s: HomeSnapshot) { this.triedDisk = true; this.set({ ...s }); }

  async showSaved(): Promise<void> {
    if (this.triedDisk) return;
    this.triedDisk = true;
    const saved = await loadCache(this.store, HOME_CACHE, isHomeSnapshot);
    if (!saved) return;
    this.savedUserId = saved.userId;
    this.set({ ...saved.value });
  }

  /** Rebuild from what the Library and Catalog have now. Runs again only when those inputs change. */
  async update(i: { sections: CatalogSection[]; charts: CatalogPlaylist[]; fingerprint: GenreFingerprint | null; topArtists: FavoriteArtist[]; userId: number | null; force?: boolean }): Promise<void> {
    if (this.savedUserId !== null && i.userId !== null && this.savedUserId !== i.userId) {      // a copy of another account
      this.savedUserId = null;
      await clearCache(this.store);
      this.set({ mix: null, mixTracks: [], secondMix: null, secondMixTracks: [], favoriteFresh: {}, deeper: [] });
    }
    const key = [i.sections.map((s) => s.id).join(','), i.charts.length, i.fingerprint?.shares.map((s) => s.name).join('') ?? '', i.topArtists.map((a) => a.id).join(',')].join('|');
    if (!i.force && key === this.lastKey) return;
    if (this.view.loading) return;
    this.lastKey = key;
    this.set({ loading: true });
    try { await this.build(i); } finally { this.set({ loading: false }); }
  }

  private async fullMix(p: CatalogPlaylist): Promise<CatalogPlaylist> {
    if (p.trackIds.length > 0) return p;
    try { return parseCatalogPlaylist(await this.data.systemPlaylist(p.id)) ?? p; } catch { return p; }
  }

  private async build(i: { sections: CatalogSection[]; charts: CatalogPlaylist[]; fingerprint: GenreFingerprint | null; topArtists: FavoriteArtist[]; userId: number | null }) {
    const snap: HomeSnapshot = {
      mix: this.view.mix, mixTracks: this.view.mixTracks, secondMix: this.view.secondMix, secondMixTracks: this.view.secondMixTracks,
      favoriteFresh: this.view.favoriteFresh, deeper: this.view.deeper,
    };
    // 1. Personal mixes (their track lists come as ids; ask the mix itself when they are missing).
    const mixes = personalMixes(i.sections);
    if (mixes[0]) {
      const full = await this.fullMix(mixes[0]);
      const tracks = await this.pool.tracks(full.trackIds.slice(0, 40));
      snap.mix = full; snap.mixTracks = tracks;
    }
    if (mixes[1]) {
      const full = await this.fullMix(mixes[1]);
      snap.secondMix = full; snap.secondMixTracks = await this.pool.tracks(full.trackIds.slice(0, 20));
    } else { snap.secondMix = null; snap.secondMixTracks = []; }

    // 2. One newest track for each favourite artist (the client runs at most 4 requests at a time).
    const fresh: Record<string, Track> = {};
    await Promise.all(i.topArtists.map(async (a) => {
      try { const t = (await this.data.userTracks(a.id, 1))[0]; if (t) fresh[String(a.id)] = t; } catch { /* this artist is skipped */ }
    }));
    if (Object.keys(fresh).length > 0 || i.topArtists.length === 0) snap.favoriteFresh = fresh;

    // 3. Deeper: little-known tracks from the charts of the user's genres.
    const matched = tasteMatches(i.fingerprint, i.charts).rows.map((r) => r.chart);
    let pool: Track[] = [];
    for (const chart of matched.slice(0, 4)) pool = pool.concat(await this.pool.tracks(chart.trackIds.slice(0, 50)));
    const pick = deeperPick(shuffled(pool, this.rnd), DEEPER_MAX_PLAYS, 10);
    if (pick.length > 0 || matched.length === 0) snap.deeper = pick;

    this.set({ ...snap });
    await saveCache(this.store, HOME_CACHE, snap, i.userId ?? this.savedUserId, this.now());
  }

  async forgetSaved(): Promise<void> { await clearCache(this.store); this.savedUserId = null; }
}

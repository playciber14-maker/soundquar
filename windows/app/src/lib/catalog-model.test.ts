import { afterEach, beforeEach, describe, expect, test } from 'vitest';
import { ApiClient } from './api';
import { MemoryStore, loadCache } from './cache';
import { CATALOG_CACHE, CatalogModel, TrackPool, isCatalogSnapshot } from './catalog-model';
import { DataApi } from './data';
import { FakeSite } from './fakesite';
import type { GenreFingerprint } from './genres';
import { OTHER_NAME } from './genres';

const NOW = Date.parse('2026-11-26T15:00:00Z');
const chart = (genre: string, ids: number[]) => ({
  kind: 'system-playlist', urn: `soundcloud:system-playlists:trending-by-genre:${genre.toLowerCase().replace(/\W/g, '')}`, title: genre, short_title: genre,
  tracks: ids.map((id) => ({ id })),
});
const range = (a: number, n: number) => Array.from({ length: n }, (_, i) => a + i);

function buildSite(): FakeSite {
  const s = new FakeSite();
  s.list('/mixed-selections', [
    { title: 'Editors Picks', urn: 'e', items: { collection: [{ kind: 'playlist', id: 12, title: 'Pick', track_count: 20, likes_count: 67, user: { username: 'SoundCloud' } }] } },
    { title: 'Curated', urn: 'c', items: { collection: [{ kind: 'playlist', id: 11, title: 'Late night' }] } },
    { title: 'Trending by genre', urn: 't', items: { collection: [chart('Hip Hop', range(100, 60)), chart('Dubstep', range(200, 5)), chart('All Genres', range(300, 3))] } },
  ]);
  s.routes.set('/tracks', (_p, q) => (q.get('ids') ?? '').split(',').filter(Boolean).map((id) => ({
    id: Number(id), title: `t${id}`, genre: 'Pop', playback_count: Number(id) * 10, permalink_url: `https://soundcloud.com/a/t${id}`, user: { id: 5, username: 'a' } })));
  s.list('/search/tracks', [{ id: 1, title: 'Found' }]);
  s.list('/search/playlists', [{ kind: 'playlist', id: 2, title: 'PL' }]);
  s.list('/search/users', [{ id: 3, username: 'U' }]);
  return s;
}
const fp: GenreFingerprint = { shares: [
  { name: 'Hip-Hop & Rap', count: 6, percent: 60, isOther: false }, { name: 'Drum & Bass', count: 3, percent: 30, isOther: false },
  { name: 'Speech', count: 1, percent: 10, isOther: false }], totalTracks: 10, unspecified: 0 };

let site: FakeSite, store: MemoryStore, api: ApiClient, pool: TrackPool, model: CatalogModel, t = NOW;
const make = () => {
  api = new ApiClient(site, { sleep: () => Promise.resolve(), timeoutMs: 500 });
  const data = new DataApi(api);
  pool = new TrackPool(data);
  let s = 3; const rnd = () => (s = (s * 16807) % 2147483647) / 2147483647;
  return new CatalogModel(data, pool, store, () => t, rnd);
};
beforeEach(() => { site = buildSite(); store = new MemoryStore(); t = NOW; model = make(); });
afterEach(() => api.dispose());

describe('loading', () => {
  test('shelves, charts and showcase come from /mixed-selections', async () => {
    await model.loadIfNeeded();
    const v = model.getView();
    expect(v.state).toEqual({ kind: 'ready' });
    expect(v.sections.map((s) => s.title)).toEqual(['Editors Picks', 'Curated']);
    expect(v.charts.map((c) => c.genre)).toEqual(['Hip Hop', 'Dubstep', 'All Genres']);
    expect(v.showcase?.title).toBe('Pick');
    expect(v.taste).toEqual([]);                                     // no fingerprint yet
  });
  test('taste rows appear when the fingerprint arrives, with tracks from the charts', async () => {
    await model.loadIfNeeded();
    await model.setFingerprint(fp, 42);
    const v = model.getView();
    expect(v.taste.map((r) => [r.genre.name, r.chart.genre, r.related])).toEqual([['Hip-Hop & Rap', 'Hip Hop', false], ['Drum & Bass', 'Dubstep', true]]);
    expect(v.taste[0].tracks.map((x) => x.id)).toEqual(range(100, 10));
    expect(v.skippedGenres).toEqual(['Speech']);
  });
  test('the fingerprint may come first', async () => {
    await model.setFingerprint(fp, 42);
    expect(model.getView().taste).toEqual([]);
    await model.loadIfNeeded();
    expect(model.getView().taste.length).toBe(2);
  });
  test('the same fingerprint does not load again', async () => {
    await model.loadIfNeeded();
    await model.setFingerprint(fp, 42);
    const n = site.count('/tracks');
    await model.setFingerprint({ ...fp }, 42);
    expect(site.count('/tracks')).toBe(n);
  });
  test('"Перемешать" takes other tracks of the same charts; already loaded ones are not asked for again', async () => {
    await model.loadIfNeeded();
    await model.setFingerprint(fp, 42);
    const before = model.getView().taste[0].tracks.map((x) => x.id);
    await model.shuffleTaste();
    const after = model.getView().taste[0].tracks.map((x) => x.id);
    expect(after.length).toBe(10);
    expect(after).not.toEqual(before);
    expect(after.every((id) => id >= 100 && id < 160)).toBe(true);
  });
  test('ids are asked for in batches of 50 and remembered', async () => {
    const tracks = await pool.tracks(range(1, 120));
    expect(tracks.length).toBe(120);
    expect(site.count('/tracks')).toBe(3);
    await pool.tracks(range(1, 120));
    expect(site.count('/tracks')).toBe(3);
    expect(tracks.map((x) => x.id)).toEqual(range(1, 120));          // in the order asked
  });
  test('the copy is saved and shown at once next time', async () => {
    await model.loadIfNeeded();
    await model.setFingerprint(fp, 42);
    expect((await loadCache(store, CATALOG_CACHE, isCatalogSnapshot))?.userId).toBe(42);
    const m2 = make();
    const seen: string[] = [];
    m2.subscribe(() => { const v = m2.getView(); seen.push(`${v.state.kind}:${v.shownFrom !== null ? 'saved' : 'live'}`); });
    await m2.loadIfNeeded();
    expect(seen[0]).toBe('ready:saved');
    expect(m2.getView().shownFrom).toBe(null);
    expect(m2.getView().taste.length).toBe(2);
  });
  test('a failed refresh keeps the saved page', async () => {
    await model.loadIfNeeded();
    const m2 = make();
    site.failing.add('/mixed-selections');
    await m2.loadIfNeeded();
    expect(m2.getView().state).toEqual({ kind: 'ready' });
    expect(m2.getView().sections.length).toBe(2);
    expect(m2.getView().refreshError).toContain('500');
  });
  test('a first load that fails says why and retries next time', async () => {
    site.failing.add('/mixed-selections');
    await model.loadIfNeeded();
    expect(model.getView().state.kind).toBe('failed');
    site.failing.clear();
    await model.loadIfNeeded();
    expect(model.getView().state).toEqual({ kind: 'ready' });
  });
  test('a saved copy of another account loses its taste rows', async () => {
    await model.loadIfNeeded();
    await model.setFingerprint(fp, 42);
    const m2 = make();
    await m2.loadIfNeeded();
    await m2.setFingerprint({ shares: [{ name: 'Pop', count: 1, percent: 100, isOther: false }, { name: OTHER_NAME, count: 0, percent: 0, isOther: true }], totalTracks: 1, unspecified: 0 }, 77);
    expect(m2.getView().taste.some((r) => r.genre.name === 'Hip-Hop & Rap')).toBe(false);
    expect(m2.getView().sections.length).toBe(2);                     // the shared Discover shelves stay
  });
  test('garbage in the store is ignored', async () => {
    store.data.set(CATALOG_CACHE, JSON.stringify({ version: 1, savedAt: 1, userId: null, value: { sections: 'no' } }));
    await model.loadIfNeeded();
    expect(model.getView().state).toEqual({ kind: 'ready' });
  });
});

describe('surprise and charts', () => {
  test('"Удиви меня" gives a playable track from a chart', async () => {
    await model.loadIfNeeded();
    const t1 = await model.surprise();
    expect(t1?.permalinkUrl).toContain('soundcloud.com');
    expect([...range(100, 60), ...range(200, 5), ...range(300, 3)]).toContain(t1!.id);
  });
  test('nothing to surprise with before the catalog loads', async () => {
    expect(await model.surprise()).toBe(null);
  });
  test('an open chart loads its tracks; a late answer of an earlier chart is ignored', async () => {
    await model.loadIfNeeded();
    const [a, b] = model.getView().charts;
    const p1 = model.openChart(a);
    const p2 = model.openChart(b);
    await Promise.all([p1, p2]);
    const v = model.getView();
    expect(v.openChart?.id).toBe(b.id);
    expect(v.openChartTracks.map((x) => x.id)).toEqual(range(200, 5));
    expect(v.openChartLoading).toBe(false);
    model.closeChart();
    expect(model.getView().openChart).toBe(null);
  });
});

describe('search', () => {
  test('each filter reads its own kind', async () => {
    await model.search('  abc ', 'tracks');
    expect(model.getView().results).toMatchObject({ kind: 'tracks', items: [{ id: 1, title: 'Found' }] });
    await model.search('abc', 'playlists');
    expect(model.getView().results).toMatchObject({ kind: 'playlists', items: [{ id: '2' }] });
    await model.search('abc', 'users');
    expect(model.getView().results).toMatchObject({ kind: 'users', items: [{ id: 3, name: 'U' }] });
    expect(site.requests.some((r) => r.startsWith('/search/tracks?q=abc&'))).toBe(true);       // trimmed and encoded
  });
  test('special characters stay data', async () => {
    await model.search('a&b=c d#e', 'tracks');
    expect(site.requests.at(-1)).toContain('q=a%26b%3Dc%20d%23e');
  });
  test('an empty query clears; a later answer of an older search is ignored', async () => {
    const p1 = model.search('one', 'tracks');
    const p2 = model.search('two', 'users');
    await Promise.all([p1, p2]);
    expect(model.getView().results.kind).toBe('users');
    await model.search('   ', 'tracks');
    expect(model.getView().results).toEqual({ kind: 'none' });
    model.clearSearch();
  });
  test('an older search that answers last does not overwrite the newer one', async () => {
    site.held.add('/search/tracks');
    const old = model.search('one', 'tracks');                      // its answer is held back
    await model.search('two', 'users');
    expect(model.getView().results.kind).toBe('users');
    site.release();
    await old;
    expect(model.getView().results.kind).toBe('users');
  });
  test('a failed search says why', async () => {
    site.failing.add('/search/tracks');
    await model.search('x', 'tracks');
    expect(model.getView().results).toMatchObject({ kind: 'failed' });
  });
});

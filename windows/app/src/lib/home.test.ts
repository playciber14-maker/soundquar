import { afterEach, beforeEach, describe, expect, test } from 'vitest';
import { ApiClient } from './api';
import { MemoryStore, loadCache } from './cache';
import { parseMixedSelections } from './catalog';
import { TrackPool } from './catalog-model';
import { DataApi } from './data';
import { FakeSite } from './fakesite';
import { HOME_CACHE, HomeModel, isHomeSnapshot } from './home';
import type { GenreFingerprint } from './genres';

const range = (a: number, n: number) => Array.from({ length: n }, (_, i) => a + i);
const sp = (urn: string, title: string, ids?: number[]) => ({ kind: 'system-playlist', urn, title, short_title: title, ...(ids ? { tracks: ids.map((id) => ({ id })) } : {}) });
const chart = (genre: string, ids: number[]) => sp(`soundcloud:system-playlists:trending-by-genre:${genre.toLowerCase().replace(/\W/g, '')}`, genre, ids);

const sections = () => parseMixedSelections([
  { title: 'Made for you', urn: 'm', items: { collection: [sp('soundcloud:system-playlists:personalized-tracks:1', 'Your Mix 1', range(1000, 60)), sp('soundcloud:system-playlists:personalized-tracks:2', 'Your Mix 2')] } },
  { title: 'Trending by genre', urn: 't', items: { collection: [chart('Hip Hop', range(2000, 30))] } },
]);
const fp: GenreFingerprint = { shares: [{ name: 'Hip-Hop & Rap', count: 5, percent: 100, isOther: false }], totalTracks: 5, unspecified: 0 };
const artists = [{ id: 71, name: 'A', avatarUrl: null, plays: 5 }, { id: 72, name: 'B', avatarUrl: null, plays: 3 }];

function buildSite(): FakeSite {
  const s = new FakeSite();
  s.routes.set('/tracks', (_p, q) => (q.get('ids') ?? '').split(',').filter(Boolean).map((id) => ({
    id: Number(id), title: `t${id}`, playback_count: Number(id) >= 2000 && Number(id) % 2 === 0 ? 500 : 900_000,   // some little-known
    permalink_url: `https://soundcloud.com/a/t${id}`, user: { id: 5, username: 'a' } })));
  s.routes.set('/system-playlists/soundcloud%3Asystem-playlists%3Apersonalized-tracks%3A2', () => sp('soundcloud:system-playlists:personalized-tracks:2', 'Your Mix 2', range(3000, 30)));
  for (const a of [71, 72]) s.routes.set(`/users/${a}/tracks`, () => ({ collection: [{ id: a * 10, title: `new${a}`, permalink_url: `https://soundcloud.com/x/new${a}`, user: { id: a, username: 'x' } }] }));
  return s;
}

let site: FakeSite, store: MemoryStore, api: ApiClient, pool: TrackPool, home: HomeModel;
const make = () => {
  api = new ApiClient(site, { sleep: () => Promise.resolve(), timeoutMs: 500 });
  const data = new DataApi(api); pool = new TrackPool(data);
  let s = 5; const rnd = () => (s = (s * 16807) % 2147483647) / 2147483647;
  return new HomeModel(data, pool, store, rnd, () => 1234);
};
const input = (o: Partial<Parameters<HomeModel['update']>[0]> = {}) => ({ ...sections(), fingerprint: fp, topArtists: artists, userId: 42, ...o });
beforeEach(() => { site = buildSite(); store = new MemoryStore(); home = make(); });
afterEach(() => api.dispose());

describe('building the page', () => {
  test('the flow: the first personal mix with its first 40 tracks; the second mix asked for by itself', async () => {
    await home.update(input());
    const v = home.getView();
    expect(v.mix?.title).toBe('Your Mix 1');
    expect(v.mixTracks.map((t) => t.id)).toEqual(range(1000, 40));
    expect(v.secondMix?.title).toBe('Your Mix 2');
    expect(v.secondMixTracks.map((t) => t.id)).toEqual(range(3000, 20));         // the shelf listed no tracks: asked the mix
    expect(site.count('/system-playlists')).toBe(1);
    expect(v.loading).toBe(false);
  });
  test('one fresh track per favourite artist', async () => {
    await home.update(input());
    expect(Object.keys(home.getView().favoriteFresh).sort()).toEqual(['71', '72']);
    expect(home.getView().favoriteFresh['71'].title).toBe('new71');
    expect(site.requests.some((r) => r.startsWith('/users/71/tracks?limit=1&'))).toBe(true);
  });
  test('"deeper": little-known tracks from the charts of your genres, at most 10', async () => {
    await home.update(input());
    const d = home.getView().deeper;
    expect(d.length).toBe(10);
    expect(d.every((t) => t.playbackCount < 50_000 && t.id >= 2000 && t.id % 2 === 0)).toBe(true);
    expect(new Set(d.map((t) => t.id)).size).toBe(10);
  });
  test('without a second mix there is no second shelf', async () => {
    const s = parseMixedSelections([{ title: 'Made for you', urn: 'm', items: { collection: [sp('soundcloud:system-playlists:personalized-tracks:1', 'Your Mix 1', range(1, 5))] } }]);
    await home.update(input({ ...s }));
    expect(home.getView().secondMix).toBe(null);
    expect(home.getView().deeper).toEqual([]);
  });
  test('the same inputs do not rebuild; "force" does', async () => {
    await home.update(input());
    const n = site.requests.length;
    await home.update(input());
    expect(site.requests.length).toBe(n);
    await home.update(input({ force: true }));
    expect(site.requests.length).toBeGreaterThan(n);
  });
});

describe('failures', () => {
  test('one artist failing leaves the others', async () => {
    site.failing.add('/users/72/tracks');
    await home.update(input());
    expect(Object.keys(home.getView().favoriteFresh)).toEqual(['71']);
  });
  test('all artists failing keeps what was shown before', async () => {
    await home.update(input());
    site.failing.add('/users/71/tracks'); site.failing.add('/users/72/tracks');
    await home.update(input({ force: true }));
    expect(Object.keys(home.getView().favoriteFresh).sort()).toEqual(['71', '72']);
  });
  test('a mix that cannot be loaded keeps the page alive', async () => {
    site.failing.add('/system-playlists');
    await home.update(input());
    expect(home.getView().mix?.title).toBe('Your Mix 1');
    expect(home.getView().secondMixTracks).toEqual([]);
  });
  test('no personal mix at all gives an empty flow, not an error', async () => {
    await home.update(input({ sections: [], charts: [], fingerprint: null, topArtists: [] }));
    expect(home.getView().mix).toBe(null);
    expect(home.getView().loading).toBe(false);
  });
});

describe('the saved copy', () => {
  test('is saved with the account id and shown next time', async () => {
    await home.update(input());
    const saved = await loadCache(store, HOME_CACHE, isHomeSnapshot);
    expect(saved?.userId).toBe(42);
    const h2 = make();
    await h2.showSaved();
    expect(h2.getView().mix?.title).toBe('Your Mix 1');
    expect(h2.getView().mixTracks.length).toBe(40);
    expect(Object.keys(h2.getView().favoriteFresh).length).toBe(2);
  });
  test('another account: the old page is dropped', async () => {
    await home.update(input());
    const h2 = make();
    await h2.showSaved();
    await h2.update(input({ userId: 77, sections: [], charts: [], fingerprint: null, topArtists: [] }));
    expect(h2.getView().mix).toBe(null);
    expect(h2.getView().favoriteFresh).toEqual({});
    const saved = await loadCache(store, HOME_CACHE, isHomeSnapshot);       // what is saved now belongs to the new account
    expect(saved?.userId).toBe(77);
    expect(saved?.value.mix).toBe(null);
  });
  test('garbage in the store is ignored; clearing works', async () => {
    store.data.set(HOME_CACHE, 'oops');
    const h = make();
    await h.showSaved();
    expect(h.getView().mix).toBe(null);
    await home.update(input());
    await home.forgetSaved();
    expect(store.data.size).toBe(0);
  });
});

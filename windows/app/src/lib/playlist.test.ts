import { beforeEach, describe, expect, test } from 'vitest';
import { ApiClient } from './api';
import { TrackPool } from './catalog-model';
import { DataApi } from './data';
import { FakeSite } from './fakesite';
import { PlaylistModel, kindOf, parsePlaylistDetail, refFromCatalog, type PlaylistRef } from './playlist';

const ref = (over: Partial<PlaylistRef> = {}): PlaylistRef => ({
  id: '77', isSystem: false, title: 'Card title', subtitle: 'Card owner', artworkUrl: null, permalinkUrl: null, trackCount: 3, likes: 5, isAlbum: false, genre: null, ...over,
});
const TOTAL = 130;
const trackJson = (id: number) => ({ id, title: `Song ${id}`, genre: 'Pop', duration: 1000 * id, permalink_url: `https://soundcloud.com/art${id % 3}/song-${id}`, user: { id: 5, username: id % 2 ? 'Odd Artist' : 'Even Artist' } });
const listJson = (n: number, fullFirst: number) => ({
  id: 77, title: 'Night drive', duration: 123456, likes_count: 9, permalink_url: 'https://soundcloud.com/dj/sets/night-drive', user: { username: 'DJ' },
  tracks: Array.from({ length: n }, (_, i) => (i < fullFirst ? trackJson(i + 1) : { id: i + 1 })),
});

let site: FakeSite, model: PlaylistModel;
beforeEach(() => {
  site = new FakeSite();
  site.routes.set('/playlists/77', () => listJson(TOTAL, 5));
  site.routes.set('/tracks', (_p, q) => (q.get('ids') ?? '').split(',').filter(Boolean).map(Number).filter((id) => id !== 9999 && id !== 40).map(trackJson));
  const api = new ApiClient(site, { sleep: () => Promise.resolve(), timeoutMs: 500 });
  model = new PlaylistModel(new DataApi(api), new TrackPool(new DataApi(api)));
});
const tracksCalls = () => site.count('/tracks');

describe('parsePlaylistDetail', () => {
  test('keeps the order of ids, and only objects with a title count as full tracks', () => {
    const d = parsePlaylistDetail(listJson(8, 3), ref())!;
    expect(d.ids).toEqual([1, 2, 3, 4, 5, 6, 7, 8]);
    expect(d.full.map((t) => t.id)).toEqual([1, 2, 3]);
    expect(d.title).toBe('Night drive');
    expect(d.owner).toBe('DJ');
    expect(d.likes).toBe(9);
    expect(d.durationMs).toBe(123456);
  });
  test('fills what the answer lacks from the card', () => {
    const d = parsePlaylistDetail({ tracks: [{ id: 1 }] }, ref({ title: 'T', subtitle: 'S', likes: 4, permalinkUrl: 'https://soundcloud.com/a/sets/b' }))!;
    expect([d.title, d.owner, d.likes, d.permalinkUrl, d.durationMs]).toEqual(['T', 'S', 4, 'https://soundcloud.com/a/sets/b', null]);
  });
  test('garbage gives null; entries without an id are skipped', () => {
    expect(parsePlaylistDetail(null, ref())).toBeNull();
    expect(parsePlaylistDetail({ title: 'x' }, ref())).toBeNull();
    expect(parsePlaylistDetail({ tracks: [{ id: 1 }, 'x', {}, { id: 2 }] }, ref())!.ids).toEqual([1, 2]);
  });
  test('kinds: playlist, album, chart, mix', () => {
    expect(kindOf(ref())).toBe('playlist');
    expect(kindOf(ref({ isAlbum: true }))).toBe('album');
    expect(kindOf(ref({ isSystem: true, genre: 'Hip Hop' }))).toBe('chart');
    expect(kindOf(ref({ isSystem: true }))).toBe('mix');
    expect(parsePlaylistDetail({ tracks: [], set_type: 'album' }, ref())!.kind).toBe('album');
  });
  test('a catalog playlist becomes a ref', () => {
    const r = refFromCatalog({ id: 'u', title: 't', subtitle: 's', artworkUrl: null, permalinkUrl: null, trackCount: 1, likes: 2, isAlbum: false, isSystem: true, genre: 'Pop', trackIds: [] });
    expect([r.id, r.isSystem, r.genre]).toEqual(['u', true, 'Pop']);
  });
});

describe('PlaylistModel', () => {
  test('opening loads the first 50 tracks in order, the rest wait', async () => {
    await model.open(ref());
    const v = model.getView();
    expect(v.state).toBe('ready');
    expect(v.total).toBe(TOTAL - 1);                    // id 40 is gone for good
    expect(v.rows.map((r) => r.index)).toEqual([...v.rows.map((r) => r.index)].sort((a, b) => a - b));
    expect(v.rows[0].track.title).toBe('Song 1');
    expect(v.rows.length).toBe(54);                     // 5 full + 50 asked for, minus id 40 the site does not return
    expect(v.remaining).toBe(TOTAL - 54 - 1);
    expect(tracksCalls()).toBe(1);
  });
  test('loadMore goes on in order until nothing is left, and a missing track is skipped for good', async () => {
    await model.open(ref());
    await model.loadMore();
    await model.loadMore();
    await model.loadMore();
    const v = model.getView();
    expect(v.remaining).toBe(0);
    expect(v.rows.length).toBe(TOTAL - 1);
    expect(v.total).toBe(TOTAL - 1);
    expect(v.rows.some((r) => r.track.id === 40)).toBe(false);
    const ids = v.rows.map((r) => r.track.id);
    expect(ids).toEqual([...ids].sort((a, b) => a - b));
    const calls = tracksCalls();
    await model.loadMore();
    expect(tracksCalls()).toBe(calls);
  });
  test('two loadMore calls at once make one request', async () => {
    await model.open(ref());
    const before = tracksCalls();
    await Promise.all([model.loadMore(), model.loadMore()]);
    expect(tracksCalls() - before).toBe(1);
  });
  test('a search loads everything and filters by title and artist words', async () => {
    await model.open(ref());
    await model.setQuery('song 12');
    let v = model.getView();
    expect(v.remaining).toBe(0);
    expect(v.rows.map((r) => r.track.title)).toEqual(['Song 12', 'Song 112', 'Song 120', 'Song 121', 'Song 122', 'Song 123', 'Song 124', 'Song 125', 'Song 126', 'Song 127', 'Song 128', 'Song 129']);
    await model.setQuery('even artist 12');
    v = model.getView();
    expect(v.rows.every((r) => r.track.artist === 'Even Artist')).toBe(true);
    expect(v.rows.map((r) => r.track.id)).toEqual([12, 112, 120, 122, 124, 126, 128]);
    await model.setQuery('');
    expect(model.getView().rows.length).toBe(TOTAL - 1);
  });
  test('an answer for a playlist that was closed meanwhile is ignored', async () => {
    site.routes.set('/playlists/88', () => ({ ...listJson(3, 3), id: 88, title: 'Second' }));
    site.held.add('/playlists/77');
    const first = model.open(ref());
    await Promise.resolve();
    const second = model.open(ref({ id: '88', title: 'Second' }));
    await second;
    site.release();
    await first;
    expect(model.getView().info!.title).toBe('Second');
    expect(model.getView().rows.length).toBe(3);
  });
  test('opening the same playlist again shows it at once, without asking the site', async () => {
    await model.open(ref());
    const calls = site.count('/playlists');
    await model.open(ref());
    expect(site.count('/playlists')).toBe(calls);
    expect(model.getView().state).toBe('ready');
    expect(model.getView().rows.length).toBeGreaterThan(50);
  });
  test('a failed opening says so', async () => {
    site.failing.add('/playlists');
    await model.open(ref());
    expect(model.getView().state).toBe('failed');
    expect(model.getView().message).toBeTruthy();
  });
  test('a failed batch leaves what was loaded and can be retried', async () => {
    site.failing.add('/tracks');
    await model.open(ref());
    let v = model.getView();
    expect(v.state).toBe('ready');
    expect(v.moreError).toBeTruthy();
    expect(v.rows.length).toBe(5);
    site.failing.clear();
    await model.loadMore();
    v = model.getView();
    expect(v.moreError).toBeNull();
    expect(v.rows.length).toBeGreaterThan(50);
  });
  test('a search does not loop on a failing site', async () => {
    site.failing.add('/tracks');
    await model.open(ref());
    await model.setQuery('song');
    expect(model.getView().moreError).toBeTruthy();
  });
});


describe('a track added in the app', () => {
  const song = (id: number) => parsePlaylistDetail({ tracks: [trackJson(id)] }, ref())!.full[0];
  test('is at the end of the open page, once; the length follows', async () => {
    site.routes.set('/playlists/77', () => listJson(3, 3));
    await model.open(ref());
    model.noteAdded(song(200), 77); model.noteAdded(song(200), 77); model.noteAdded(song(201), 44);
    const v = model.getView();
    expect(v.rows.map((r) => r.track.id)).toEqual([1, 2, 3, 200]);
    expect([v.total, v.remaining, v.info!.durationMs]).toEqual([4, 0, 123456 + 200_000]);
  });
  test('is there when a page opened earlier is opened again', async () => {
    site.routes.set('/playlists/77', () => listJson(3, 3));
    site.routes.set('/playlists/78', () => listJson(2, 2));
    await model.open(ref()); await model.open(ref({ id: '78' }));
    model.noteAdded(song(200), 77);
    expect(model.getView().rows.map((r) => r.track.id)).toEqual([1, 2]);
    await model.open(ref());
    expect(model.getView().rows.map((r) => r.track.id)).toEqual([1, 2, 3, 200]);
  });
  test('a page that was being read just now is read anew', async () => {
    site.routes.set('/playlists/77', () => listJson(3, 3));
    site.held.add('/playlists/77');
    const first = model.open(ref());
    await new Promise((r) => setTimeout(r, 0));
    model.noteAdded(song(4), 77);
    site.routes.set('/playlists/77', () => listJson(4, 4));
    site.release();
    await first; await new Promise((r) => setTimeout(r, 5));
    expect(model.getView().rows.map((r) => r.track.id)).toEqual([1, 2, 3, 4]);
    expect(site.count('/playlists/77')).toBe(2);
  });
});

import { afterEach, beforeEach, describe, expect, test } from 'vitest';
import { ApiClient } from './api';
import { CACHE_VERSION, MemoryStore, loadCache, saveCache, type TextStore } from './cache';
import { DataApi } from './data';
import { LIBRARY_CACHE, LibraryModel, isSnapshot, mergeNoted, type LibrarySnapshot } from './library';
import type { Transport } from './store';

const NOW = Date.parse('2026-11-26T15:00:00Z');
const DAY = 86_400_000;
const iso = (daysAgo: number) => new Date(NOW - daysAgo * DAY).toISOString();

type Handler = (path: string, query: URLSearchParams) => unknown;
/** A pretend site: answers api paths with invented data, in the same pieces as the real page. */
class FakeSite implements Transport {
  requests: string[] = [];
  routes = new Map<string, Handler>();
  failing = new Set<string>();                 // path prefixes that answer with an error
  private cbs = new Set<(m: unknown) => void>();
  call(_name: string, args?: unknown[]) {
    const [id, target] = args as [string, string];
    this.requests.push(target);
    queueMicrotask(() => {
      const u = new URL(target, 'https://api-v2.soundcloud.com');
      for (const f of this.failing) if (u.pathname.startsWith(f)) return this.emit({ apiResult: id, error: f === '/me' ? 'no_auth' : 'http_500' });
      const h = this.routes.get(u.pathname);
      if (!h) return this.emit({ apiResult: id, error: 'http_404' });
      const text = JSON.stringify(h(u.pathname, u.searchParams));
      for (let i = 0, n = Math.ceil(text.length / 500) || 1; i < n; i++) this.emit({ apiResult: id, i, n, data: text.slice(i * 500, (i + 1) * 500) });
    });
    return Promise.resolve();
  }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  /** A paged list: `limit`/`offset` are honoured and next_href is absolute, like the real API. */
  list(path: string, items: unknown[]) {
    this.routes.set(path, (p, q) => {
      const limit = Number(q.get('limit') ?? 50), offset = Number(q.get('offset') ?? 0);
      const next = offset + limit < items.length ? `https://api-v2.soundcloud.com${p}?limit=${limit}&offset=${offset + limit}&linked_partitioning=1` : null;
      return { collection: items.slice(offset, offset + limit), next_href: next };
    });
  }
  count(prefix: string) { return this.requests.filter((r) => new URL(r, 'https://api-v2.soundcloud.com').pathname.startsWith(prefix)).length; }
}

const track = (id: number, genre: string | null, extra: Record<string, unknown> = {}) =>
  ({ id, title: `t${id}`, genre: genre ?? '', permalink_url: `https://soundcloud.com/a${id}/t${id}`, duration: 180000, user: { id: id * 10, username: `artist${id}` }, ...extra });

function buildSite(meId = 42): FakeSite {
  const s = new FakeSite();
  s.routes.set('/me', () => ({ id: meId, username: 'Me', avatar_url: 'https://i1.sndcdn.com/me.jpg' }));
  s.list(`/users/${meId}/track_likes`, Array.from({ length: 120 }, (_, i) => ({ created_at: iso(i), track: track(1000 + i, i % 2 ? 'Hip Hop' : i % 5 === 0 ? null : 'Drum & Bass') })));
  s.list('/me/play-history/tracks', Array.from({ length: 30 }, (_, i) => ({ played_at: NOW - i * 3_600_000, track: track(i % 10, 'Rap') })));   // 10 distinct tracks, repeated
  s.list('/me/library/all', [
    { playlist: { id: 1, title: 'Mine', track_count: 5, user_id: meId, user: { id: meId, username: 'Me' }, public: true } },
    { playlist: { id: 2, title: 'Liked', track_count: 3, artwork_url: 'https://i1.sndcdn.com/l-large.jpg', user_id: 7, user: { id: 7, username: 'Other' } } },
    { playlist: { id: 3, title: 'Alb', track_count: 9, is_album: true, user_id: 7, user: { id: 7, username: 'Other' } } },
  ]);
  s.list(`/users/${meId}/followings`, [{ id: 501, username: 'F1' }, { id: 502, username: 'F2' }, { id: 503, username: 'F3' }]);
  s.list('/me/artist-shortcuts', [{ user: { id: 503 } }]);
  for (const a of [501, 502, 503]) s.routes.set(`/users/${a}/tracks`, () => ({ collection: [track(a * 10, 'Pop', { created_at: iso(a - 500) }), track(a * 10 + 1, 'Pop', { created_at: iso(90) })] }));
  s.routes.set('/playlists/1', () => ({ tracks: [{ id: 1 }, { id: 2, artwork_url: 'https://i1.sndcdn.com/c1-large.jpg' }] }));
  s.routes.set('/playlists/3', () => ({ tracks: [{ id: 1, user: { avatar_url: 'https://i1.sndcdn.com/av3-large.jpg' } }] }));
  return s;
}

let site: FakeSite, store: MemoryStore, model: LibraryModel, api: ApiClient, t = NOW;
const make = (st: TextStore = store) => { api = new ApiClient(site, { sleep: () => Promise.resolve(), timeoutMs: 500 }); return new LibraryModel(new DataApi(api), st, () => t); };
beforeEach(() => { site = buildSite(); store = new MemoryStore(); t = NOW; model = make(); });
afterEach(() => api.dispose());

describe('a first load', () => {
  test('builds the page from likes, history, shelves, followings and the fresh feed', async () => {
    await model.loadIfNeeded();
    const v = model.getView();
    expect(v.state).toEqual({ kind: 'ready' });
    const s = v.snapshot!;
    expect(s.profile).toMatchObject({ id: 42, username: 'Me' });
    expect([s.likedCount, s.historyCount]).toEqual([120, 30]);
    expect(s.liked.length).toBe(20);
    expect(s.likedPool.length).toBe(120);
    expect(s.recent.length).toBe(10);                                              // distinct tracks only
    expect(s.recent[0].id).toBe(0);                                                // newest play first
    expect(s.history.length).toBe(30);
    expect(s.ownPlaylists.map((p) => p.id)).toEqual([1]);
    expect(s.likedPlaylists.map((p) => p.id)).toEqual([2]);
    expect(s.likedAlbums.map((p) => p.id)).toEqual([3]);
    expect(s.artists.map((a) => a.id)).toEqual([501, 502, 503]);
    expect(s.topArtists.length).toBeGreaterThan(0);
    expect(v.shownFrom).toBe(null);
    expect(v.refreshing).toBe(false);
  });
  test('genres in percent: tracks without a genre are left out of the shares but counted', async () => {
    await model.loadIfNeeded();
    const fp = model.getView().snapshot!.fingerprint!;
    expect(fp.shares.reduce((a, x) => a + x.percent, 0)).toBe(100);
    expect(fp.shares.some((x) => x.isOther)).toBe(false);
    expect(fp.unspecified).toBeGreaterThan(0);
    expect(fp.totalTracks).toBe(150);
    expect(fp.shares.map((x) => x.name).sort()).toEqual(['Drum & Bass', 'Hip-Hop & Rap']);
  });
  test('pages of 50 are followed (120 likes = 3 requests)', async () => {
    await model.loadIfNeeded();
    expect(site.count('/users/42/track_likes')).toBe(3);
  });
  test('the fresh feed: window of 60 days, newest first, unread artist asked about', async () => {
    await model.loadIfNeeded();
    const f = model.getView().snapshot!.fresh;
    expect(f.map((x) => x.id)).toEqual([5010, 5020, 5030]);                        // 90-day-old tracks are out
    expect(site.count('/me/artist-shortcuts')).toBe(1);
    expect(model.getView().freshLoading).toBe(false);
  });
  test('missing covers come from the first track; a known cover is not asked for', async () => {
    await model.loadIfNeeded();
    const s = model.getView().snapshot!;
    expect(s.ownPlaylists[0].artworkUrl).toBe('https://i1.sndcdn.com/c1-large.jpg');
    expect(s.likedAlbums[0].artworkUrl).toBe('https://i1.sndcdn.com/av3-large.jpg');
    expect(s.likedPlaylists[0].artworkUrl).toBe('https://i1.sndcdn.com/l-large.jpg');
    expect(site.count('/playlists/2')).toBe(0);
  });
  test('the copy is saved with the account id and carries no tokens', async () => {
    await model.loadIfNeeded();
    const saved = await loadCache(store, LIBRARY_CACHE, isSnapshot);
    expect(saved?.userId).toBe(42);
    expect(saved?.savedAt).toBe(NOW);
    const text = store.data.get(LIBRARY_CACHE)!;
    expect(text).not.toMatch(/Authorization|client_id|oauth|Bearer/i);
  });
});

describe('the saved copy', () => {
  test('opens at once and is replaced by a refresh', async () => {
    await model.loadIfNeeded();
    const first = model.getView().snapshot!;
    site.routes.set('/me/play-history/tracks', () => ({ collection: [] }));
    const m2 = make();
    const seen: string[] = [];
    m2.subscribe(() => { const v = m2.getView(); seen.push(`${v.state.kind}:${v.shownFrom !== null ? 'saved' : 'live'}:${v.refreshing ? 'refreshing' : '-'}`); });
    t = NOW + 5000;
    await m2.loadIfNeeded();
    expect(seen[0]).toBe('ready:saved:-');                                         // the saved copy is shown first
    expect(m2.getView().snapshot!.historyCount).toBe(0);                           // then the fresh data
    expect(m2.getView().shownFrom).toBe(null);
    expect(first.historyCount).toBe(30);
    expect((await loadCache(store, LIBRARY_CACHE, isSnapshot))?.savedAt).toBe(NOW + 5000);
  });
  test('a failed refresh keeps the saved data and says why', async () => {
    await model.loadIfNeeded();
    const m2 = make();
    site.failing.add('/users/42/track_likes');
    await m2.loadIfNeeded();
    const v = m2.getView();
    expect(v.state).toEqual({ kind: 'ready' });
    expect(v.snapshot!.likedCount).toBe(120);
    expect(v.refreshError).toContain('500');
    expect(v.shownFrom).toBe(NOW);
    expect(v.refreshing).toBe(false);
  });
  test('another account: the old data is not kept', async () => {
    await model.loadIfNeeded();                                                    // saved for user 42
    site = buildSite(77);
    site.list('/users/77/track_likes', [{ created_at: iso(1), track: track(9001, 'Pop') }]);
    const m2 = make();
    await m2.loadIfNeeded();
    const s = m2.getView().snapshot!;
    expect(s.profile.id).toBe(77);
    expect(s.likedCount).toBe(1);
    expect(s.likedPool.map((x) => x.id)).toEqual([9001]);
    expect((await loadCache(store, LIBRARY_CACHE, isSnapshot))?.userId).toBe(77);
  });
  test('another account that fails to load shows nothing of the old one', async () => {
    await model.loadIfNeeded();
    site = buildSite(77);
    site.failing.add('/users/77/track_likes');
    const m2 = make();
    await m2.loadIfNeeded();
    expect(m2.getView().snapshot!.likedCount).toBe(0);
    expect(m2.getView().snapshot!.likedPool).toEqual([]);
    expect(await loadCache(store, LIBRARY_CACHE, isSnapshot)).toBe(null);
  });
  test('garbage, an old version and the wrong shape are ignored', async () => {
    const ok = JSON.stringify({ version: CACHE_VERSION, savedAt: 1, userId: 42, value: { nope: true } });
    for (const bad of ['not json', '{"version":1}', JSON.stringify({ version: CACHE_VERSION + 1, savedAt: 1, userId: 1, value: {} }), ok, 'null', '[]', '']) {
      store.data.set(LIBRARY_CACHE, bad);
      expect(await loadCache(store, LIBRARY_CACHE, isSnapshot), bad.slice(0, 30)).toBe(null);
      const m = make();
      await m.loadIfNeeded();
      expect(m.getView().state, bad.slice(0, 30)).toEqual({ kind: 'ready' });      // loaded from the site instead
      expect(m.getView().snapshot!.likedCount).toBe(120);
    }
  });
  test('a store that throws does not break the page', async () => {
    const broken: TextStore = { get: () => Promise.reject(new Error('x')), set: () => Promise.reject(new Error('x')), clear: () => Promise.reject(new Error('x')) };
    const m = make(broken);
    await m.loadIfNeeded();
    expect(m.getView().state).toEqual({ kind: 'ready' });
    await m.forgetSaved();
  });
  test('"clear saved data" removes the copy', async () => {
    await model.loadIfNeeded();
    expect(store.data.size).toBe(1);
    await model.forgetSaved();
    expect(store.data.size).toBe(0);
  });
  test('a later visit does not load again', async () => {
    await model.loadIfNeeded();
    const n = site.requests.length;
    await model.loadIfNeeded();
    expect(site.requests.length).toBe(n);
  });
});

describe('failures', () => {
  test('a first load that fails says why, and the next visit tries again', async () => {
    site.failing.add('/users/42/track_likes');
    await model.loadIfNeeded();
    const st = model.getView().state;
    expect(st.kind).toBe('failed');
    expect(st.kind === 'failed' && st.message).toContain('500');
    site.failing.clear();
    await model.loadIfNeeded();
    expect(model.getView().state).toEqual({ kind: 'ready' });
  });
  test('not signed in: waits, then says to sign in', async () => {
    site.failing.add('/me');
    await model.loadIfNeeded();
    const st = model.getView().state;
    expect(st.kind === 'failed' && st.message).toContain('Войди');
    expect(site.count('/me')).toBe(61);
  });
  test('a failed shelf does not fail the page', async () => {
    site.failing.add('/me/library/all');
    await model.loadIfNeeded();
    const s = model.getView().snapshot!;
    expect(model.getView().state).toEqual({ kind: 'ready' });
    expect(s.likedCount).toBe(120);
    expect(s.ownPlaylists).toEqual([]);
    expect(s.artists.length).toBe(3);
  });
  test('a failed shelf keeps what the earlier load showed', async () => {
    await model.loadIfNeeded();
    const m2 = make();
    site.failing.add('/me/library/all');
    await m2.loadIfNeeded();
    expect(m2.getView().snapshot!.ownPlaylists.map((p) => p.id)).toEqual([1]);
  });
  test('one artist that fails does not break the fresh feed', async () => {
    site.failing.add('/users/502/tracks');
    await model.loadIfNeeded();
    expect(model.getView().snapshot!.fresh.map((x) => x.id)).toEqual([5010, 5030]);
  });
  test('followings that fail leave the feed empty, not the page', async () => {
    site.failing.add('/users/42/followings');
    await model.loadIfNeeded();
    expect(model.getView().snapshot!.artists).toEqual([]);
    expect(model.getView().snapshot!.fresh).toEqual([]);
    expect(model.getView().state).toEqual({ kind: 'ready' });
  });
  test('two refreshes at once load only once', async () => {
    await Promise.all([model.refresh(), model.refresh()]);
    expect(site.count('/me/play-history/tracks')).toBe(1);
  });
});

describe('saving helpers', () => {
  test('save and load round trip', async () => {
    const snap = { x: 1 };
    expect(await saveCache(store, 'a', snap, 5, 10)).toBe(true);
    expect(await loadCache(store, 'a', (v): v is { x: number } => typeof (v as { x?: unknown })?.x === 'number')).toEqual({ savedAt: 10, userId: 5, value: snap });
  });
  test('isSnapshot wants every list', () => {
    const snap = (model.getView().snapshot as LibrarySnapshot | null);
    expect(snap).toBe(null);
    expect(isSnapshot(null)).toBe(false);
    expect(isSnapshot({ profile: { id: 1, username: 'a' } })).toBe(false);
  });
});

describe('playlists changed in the app', () => {
  const item = (id: number, n: number, art: string | null = null) => ({ id, title: `p${id}`, trackCount: n, artworkUrl: art, permalinkUrl: null, isAlbum: false, isPublic: false, ownerId: 42, ownerName: 'Me' });
  const song = (id: number) => ({ id, title: `t${id}`, genre: null, tags: '', durationMs: 60_000, artworkUrl: `https://x/${id}.jpg`, permalinkUrl: null, playbackCount: 0, artist: 'a', artistAvatarUrl: null, artistId: 1, createdAt: null, displayDate: null, waveformUrl: null });
  const shelf = (m = model) => m.getView().snapshot!.ownPlaylists.map((p) => [p.id, p.trackCount, p.artworkUrl?.split('/').at(-1) ?? null]);
  test('a new one is first with the cover of its track, a filled one shows its new number', async () => {
    await model.loadIfNeeded();
    model.noteCreated(item(20, 1), song(5));
    model.noteAdded(song(6), 1, 6);
    model.noteAdded(song(6), 99, 6);
    expect(shelf()).toEqual([[20, 1, '5.jpg'], [1, 6, expect.anything()]]);
  });
  test('a load that began before keeps the change, the next one believes the site', async () => {
    await model.loadIfNeeded();
    const again = model.refresh();
    model.noteCreated(item(20, 1), null);
    model.noteAdded(song(6), 1, 6);
    await again;
    expect(shelf().map((x) => x.slice(0, 2))).toEqual([[20, 1], [1, 6]]);
    t += 1000;
    await model.refresh();
    expect(shelf().map((x) => x.slice(0, 2))).toEqual([[1, 5]]);
  });
  test('merge: never fewer tracks than were just written, a missing one is put first', () => {
    expect(mergeNoted([item(1, 2)], [item(1, 3), item(2, 1)]).map((p) => [p.id, p.trackCount])).toEqual([[2, 1], [1, 3]]);
    expect(mergeNoted([item(1, 9, 'a')], [item(1, 3, 'b')])).toEqual([item(1, 9, 'a')]);
  });
});

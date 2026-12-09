import { describe, expect, test } from 'vitest';
import { LikeStore } from './likes';
import { makeBackends } from './backends';
import { FakeApi, httpError, track } from './testkit';

describe('LikeStore', () => {
  test('reads the ids once, again when old, and keeps the old list when a re-read fails', async () => {
    let now = 0, calls = 0, fail = false;
    const s = new LikeStore(async () => { calls++; if (fail) throw new Error('x'); return new Set([1, 2]); }, () => now, 1000);
    expect(await s.isLiked(1)).toBe(true);
    expect(await s.isLiked(3)).toBe(false);
    expect(calls).toBe(1);
    now = 2000; fail = true;
    expect(await s.isLiked(2)).toBe(true);
    expect(calls).toBe(2);
  });
  test('null when nothing could be read; one read at a time; set() updates at once', async () => {
    let calls = 0;
    const bad = new LikeStore(async () => { throw new Error('x'); });
    expect(await bad.isLiked(1)).toBeNull();
    const s = new LikeStore(async () => { calls++; return new Set<number>(); });
    const [a, b] = await Promise.all([s.isLiked(1), s.isLiked(2)]);
    expect([a, b, calls]).toEqual([false, false, 1]);
    s.set(1, true);
    expect(await s.isLiked(1)).toBe(true);
    s.set(1, false);
    expect(await s.isLiked(1)).toBe(false);
  });
});

describe('makeBackends', () => {
  test('a like uses my id (asked once) and then the like list knows it', async () => {
    const api = new FakeApi();
    const b = makeBackends(api);
    expect(await b.likes.isLiked(4)).toBe(false);
    await b.likes.set(track(4), true);
    await b.likes.set(track(5), true);
    expect(api.writes).toEqual([{ kind: 'like', userId: 777, trackId: 4, on: true }, { kind: 'like', userId: 777, trackId: 5, on: true }]);
    expect(api.requests.filter((r) => r === '/me')).toHaveLength(1);
    expect(await b.likes.isLiked(4)).toBe(true);
  });
  test('a refused like leaves the list alone', async () => {
    const api = new FakeApi();
    api.writeFailure = httpError(403);
    const b = makeBackends(api);
    await expect(b.likes.set(track(4), true)).rejects.toBeTruthy();
    expect(await b.likes.isLiked(4)).toBe(false);
  });
  test('the id list follows the pages', async () => {
    const pages: Record<string, unknown> = {
      '/me/track_likes/ids?limit=5000&linked_partitioning=1': { collection: [1, 2], next_href: 'https://api-v2.soundcloud.com/me/track_likes/ids?offset=2' },
      'https://api-v2.soundcloud.com/me/track_likes/ids?offset=2': { collection: [3], next_href: 'https://api-v2.soundcloud.com/me/track_likes/ids?offset=3' },
      'https://api-v2.soundcloud.com/me/track_likes/ids?offset=3': { collection: [], next_href: 'https://api-v2.soundcloud.com/me/track_likes/ids?offset=4' },
    };
    const b = makeBackends({ json: (async (p: string) => pages[p]) as never, write: async () => undefined });
    expect([await b.likes.isLiked(3), await b.likes.isLiked(9)]).toEqual([true, false]);
  });
  test('report writes a play; a failure is silent', async () => {
    const api = new FakeApi();
    makeBackends(api).report(track(8));
    await Promise.resolve();
    expect(api.writes).toEqual([{ kind: 'play', trackId: 8 }]);
    api.writeFailure = httpError(500);
    expect(() => makeBackends(api).report(track(9))).not.toThrow();
  });
  test('more: related tracks; errors and junk give nothing', async () => {
    const api = new FakeApi();
    api.related = [10, 11];
    const b = makeBackends(api);
    expect((await b.more(track(1))).map((t) => t.id)).toEqual([10, 11]);
    expect(api.requests.at(-1)).toBe('/tracks/1/related?limit=20&linked_partitioning=1');
    expect(await makeBackends({ json: (async () => { throw httpError(500); }) as never, write: async () => undefined }).more(track(1))).toEqual([]);
    expect(await makeBackends({ json: (async () => ({ collection: 5 })) as never, write: async () => undefined }).more(track(1))).toEqual([]);
  });
});

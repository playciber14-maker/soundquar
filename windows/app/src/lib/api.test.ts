import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { ApiClient, ApiError, LIST_TIMEOUT_MS } from './api';
import type { Transport } from './store';

/** Plays the part of the site's page: answers apiGet in pieces, like bridge.js __sqFetch. */
class FakePage implements Transport {
  calls: { name: string; args?: unknown[] }[] = [];
  private cbs = new Set<(m: unknown) => void>();
  chunk = 10;
  answer: (target: string) => string | { error: string } | null = () => '{}';   // null = no answer at all
  failCall = false;
  call(name: string, args?: unknown[]) {
    this.calls.push({ name, args });
    if (this.failCall) return Promise.reject(new Error('x'));
    const [id, target] = args as [string, string];
    queueMicrotask(() => {
      const a = this.answer(target);
      if (a === null) return;
      if (typeof a !== 'string') return this.emit({ apiResult: id, error: a.error });
      const n = Math.max(1, Math.ceil(a.length / this.chunk));
      const order = [...Array(n).keys()].reverse();                           // pieces may arrive in any order
      for (const i of order) this.emit({ apiResult: id, i, n, data: a.slice(i * this.chunk, (i + 1) * this.chunk) });
    });
    return Promise.resolve();
  }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
}

let page: FakePage, api: ApiClient;
const sleep = () => Promise.resolve();
beforeEach(() => { page = new FakePage(); api = new ApiClient(page, { sleep, timeoutMs: 1000 }); });
afterEach(() => { api.dispose(); vi.useRealTimers(); });

describe('answers in pieces', () => {
  test('are put back together, whatever the order', async () => {
    const text = JSON.stringify({ title: 'Привет, мир! "кавычки" \\ \n', list: Array.from({ length: 50 }, (_, i) => i) });
    page.answer = () => text;
    expect(await api.get('/me')).toBe(text);
    expect(await api.json('/me')).toEqual(JSON.parse(text));
    expect(page.calls[0].name).toBe('apiGet');
    expect(page.calls[0].args?.[1]).toBe('/me');
  });
  test('an empty answer is one empty piece', async () => {
    page.answer = () => '';
    expect(await api.get('/me')).toBe('');
  });
  test('a repeated piece is ignored', async () => {
    page.answer = () => 'abcdefghijklmnopqrstuvwxyz';
    const orig = page.emit.bind(page);
    page.emit = (m) => { orig(m); orig(m); };
    expect(await api.get('/me')).toBe('abcdefghijklmnopqrstuvwxyz');
  });
  test('messages for other requests or of other shapes are ignored', async () => {
    page.answer = () => 'hello';
    const p = api.get('/me');
    page.emit({ apiResult: 'other', i: 0, n: 1, data: 'EVIL' });
    page.emit({ apiResult: 5 }); page.emit(null); page.emit('x'); page.emit({ title: 'x', playing: true });
    expect(await p).toBe('hello');
  });
  test('broken pieces are dropped', async () => {
    page.answer = () => null;
    const p = api.get('/me');
    await Promise.resolve(); await Promise.resolve();
    const id = page.calls[0].args![0] as string;
    page.emit({ apiResult: id, i: 7, n: 2, data: 'x' });          // index outside
    page.emit({ apiResult: id, i: 0, n: 0, data: 'x' });
    page.emit({ apiResult: id, i: -1, n: 2, data: 'x' });
    page.emit({ apiResult: id, i: 0, n: 2, data: 5 });
    page.emit({ apiResult: id, i: 0, n: 2, data: 'ab' });
    page.emit({ apiResult: id, i: 1, n: 2, data: 'cd' });
    expect(await p).toBe('abcd');
  });
  test('pieces that disagree about their count fail the call', async () => {
    page.answer = () => null;
    const p = api.get('/me');
    await Promise.resolve(); await Promise.resolve();
    const id = page.calls[0].args![0] as string;
    page.emit({ apiResult: id, i: 0, n: 2, data: 'ab' });
    page.emit({ apiResult: id, i: 1, n: 3, data: 'cd' });
    await expect(p).rejects.toMatchObject({ code: 'bad_parts' });
  });
  test('an answer over the limit is refused', async () => {
    const small = new ApiClient(page, { sleep, maxText: 20 });
    page.answer = () => 'x'.repeat(100);
    await expect(small.get('/me')).rejects.toMatchObject({ code: 'too_big' });
    small.dispose();
  });
});

describe('errors and retries', () => {
  test('an error from the page comes as ApiError', async () => {
    page.answer = () => ({ error: 'http_500' });
    await expect(api.get('/me')).rejects.toMatchObject({ code: 'http_500' });
    expect(page.calls.length).toBe(1);                                         // no retry
  });
  test('waits for the sign-in: retries "no_auth" and then succeeds', async () => {
    let n = 0;
    page.answer = () => (++n < 4 ? { error: 'no_auth' } : '{"id":1}');
    expect(await api.json('/me')).toEqual({ id: 1 });
    expect(page.calls.length).toBe(4);
  });
  test('gives up after 61 tries of "no_auth" (half a minute)', async () => {
    page.answer = () => ({ error: 'no_auth' });
    await expect(api.get('/me')).rejects.toMatchObject({ code: 'no_auth' });
    expect(page.calls.length).toBe(61);
  });
  test('a call that never answers times out (3 tries)', async () => {
    vi.useFakeTimers();
    page.answer = () => null;
    const p = api.get('/me').catch((e) => e);
    await vi.advanceTimersByTimeAsync(3500);
    expect(await p).toMatchObject({ code: 'timeout' });
    expect(page.calls.length).toBe(3);
  });
  test('a failed call to the app is an error', async () => {
    page.failCall = true;
    await expect(api.get('/me')).rejects.toMatchObject({ code: 'call_failed' });
  });
  test('not JSON', async () => {
    page.answer = () => 'not json';
    await expect(api.json('/me')).rejects.toBeInstanceOf(ApiError);
  });
});

describe('concurrency', () => {
  test('at most 4 calls at once', async () => {
    page.answer = () => null;                                                  // nothing answers yet
    const ps = Array.from({ length: 10 }, (_, i) => api.get('/users/' + i));
    await Promise.resolve(); await Promise.resolve();
    expect(page.calls.length).toBe(4);
    for (const c of [...page.calls]) page.emit({ apiResult: c.args![0], i: 0, n: 1, data: '1' });
    await Promise.resolve(); await Promise.resolve(); await Promise.resolve();
    expect(page.calls.length).toBe(8);
    page.answer = () => '2';
    for (const c of page.calls.slice(4)) page.emit({ apiResult: c.args![0], i: 0, n: 1, data: '1' });
    await Promise.all(ps);
    expect(page.calls.length).toBe(10);
  });
});

describe('collect', () => {
  test('follows next_href and stops at maxItems', async () => {
    const pages: Record<string, unknown> = {
      '/me/library/all?limit=2&linked_partitioning=1': { collection: [1, 2], next_href: 'https://api-v2.soundcloud.com/me/library/all?limit=2&offset=2' },
      'https://api-v2.soundcloud.com/me/library/all?limit=2&offset=2': { collection: [3, 4], next_href: 'https://api-v2.soundcloud.com/me/library/all?limit=2&offset=4' },
      'https://api-v2.soundcloud.com/me/library/all?limit=2&offset=4': { collection: [5], next_href: null },
    };
    page.answer = (t) => JSON.stringify(pages[t]);
    expect(await api.collect('/me/library/all', { pageSize: 2, maxItems: 100 })).toEqual([1, 2, 3, 4, 5]);
    page.calls.length = 0;
    expect(await api.collect('/me/library/all', { pageSize: 2, maxItems: 3 })).toEqual([1, 2, 3]);
    expect(page.calls.length).toBe(2);
  });
  test('keeps an existing query and never loops forever', async () => {
    page.answer = () => JSON.stringify({ collection: [1], next_href: 'https://api-v2.soundcloud.com/x?a=1' });
    const r = await api.collect('/tracks?ids=1', { pageSize: 5, maxItems: 1000, maxPages: 4 });
    expect(r.length).toBe(4);
    expect(page.calls[0].args?.[1]).toBe('/tracks?ids=1&limit=5&linked_partitioning=1');
  });
});


describe('writes (the own player)', () => {
  beforeEach(() => { page = new FakePage(); api = new ApiClient(page, { timeoutMs: 1000, sleep: async () => undefined }); });
  afterEach(() => { api.dispose(); });
  test('a play report and a like are sent as numbers only', async () => {
    page.answer = () => 'ok';
    await api.write({ kind: 'play', trackId: 12 });
    await api.write({ kind: 'like', userId: 5, trackId: 12, on: true });
    expect(page.calls.map((c) => [c.name, ...(c.args as unknown[]).slice(1)])).toEqual([['apiWrite', 'play', 12], ['apiWrite', 'like', 5, 12, true]]);
  });
  test('a refusal is an error and is not tried again', async () => {
    page.answer = () => ({ error: 'http_403' });
    await expect(api.write({ kind: 'play', trackId: 1 })).rejects.toMatchObject({ code: 'http_403' });
    expect(page.calls).toHaveLength(1);
  });
  test('only the wait for the page to be ready is repeated', async () => {
    let n = 0;
    page.answer = () => (++n < 3 ? { error: 'no_auth' } : 'ok');
    await api.write({ kind: 'like', userId: 5, trackId: 1, on: false });
    expect(page.calls).toHaveLength(3);
  });
});

describe('writes', () => {
  test('the shapes the Rust side lets through, and the answer', async () => {
    page.answer = () => '{"id":5}';
    expect(await api.write({ kind: 'newPlaylist', title: 'Ночь', isPrivate: true, tracks: [3, 1] })).toBe('{"id":5}');
    await api.write({ kind: 'setTracks', playlistId: 44, tracks: [1, 2] });
    await api.write({ kind: 'like', userId: 7, trackId: 9, on: false });
    await api.write({ kind: 'play', trackId: 9 });
    expect(page.calls.map((c) => [c.name, ...(c.args ?? []).slice(1)])).toEqual([
      ['apiWrite', 'newPlaylist', 'Ночь', true, [3, 1]], ['apiWrite', 'setTracks', 44, [1, 2]], ['apiWrite', 'like', 7, 9, false], ['apiWrite', 'play', 9],
    ]);
  });
  test('a playlist is waited for longer, and never written again by itself', async () => {
    vi.useFakeTimers();
    page.answer = () => null;
    let code = '';
    void api.write({ kind: 'setTracks', playlistId: 44, tracks: [1] }).catch((e: ApiError) => { code = e.code; });
    await vi.advanceTimersByTimeAsync(LIST_TIMEOUT_MS - 100);
    expect(code).toBe('');
    await vi.advanceTimersByTimeAsync(200);
    expect(code).toBe('timeout');
    expect(page.calls.length).toBe(1);
  });
});

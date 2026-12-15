import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ApiClient, ApiError, READY_TRIES } from '../api';
import { parseTrack } from '../models';
import type { PlayDiag, Transport } from '../store';
import { AHEAD_TTL_MS, NativePlayback, START_TIMEOUT_MS } from './playback';
import { forgetMedia, rememberMedia, resolveStream } from './stream';
import { FakeApi, FakeEngine, httpError, track } from './testkit';

const flush = async () => { for (let i = 0; i < 40; i++) await Promise.resolve(); };

/** A site window: `reply` decides what happens to a command; `answer` sends the page's result back. */
function site(reply: (n: number) => 'ok' | 'hold' | string) {
  let cb: (m: unknown) => void = () => undefined, n = 0;
  const sent: string[] = [], diags: PlayDiag[] = [];
  const answer = (id: string) => cb({ apiResult: id, i: 0, n: 1, data: '{}' });
  const t: Transport = {
    onMessage: (f) => { cb = f; return () => undefined; },
    diag: (d) => diags.push(d),
    async call(_name, args) {
      const id = String(args?.[0]), what = reply(++n);
      sent.push(String(args?.[1]));
      if (what === 'ok') queueMicrotask(() => answer(id));
      else if (what !== 'hold') throw what;
    },
  };
  return { t, sent, diags, answer };
}

describe('the start of the app', () => {
  it('a command refused because the site window is not there yet is sent again, and the log tells how long it took', async () => {
    const s = site((n) => (n < 30 ? 'no_site' : 'ok'));
    const api = new ApiClient(s.t, { sleep: async () => undefined });
    await expect(api.get('/me')).resolves.toBe('{}');
    expect(s.sent).toHaveLength(30);
    await api.get('/me');
    expect(s.diags).toHaveLength(1);
    expect(s.diags[0].outcome).toBe('ready');
    expect(s.diags[0].code).toMatch(/^ok after=\d+ms misses=29 last=no_site$/);
  });

  it('stops after the limit, and does not repeat a command the rules refused', async () => {
    const dead = site(() => 'no_site');
    await expect(new ApiClient(dead.t, { sleep: async () => undefined }).get('/me')).rejects.toThrow('call_failed');
    expect(dead.sent).toHaveLength(READY_TRIES + 1);
    const refused = site(() => 'path_not_allowed');
    await expect(new ApiClient(refused.t, { sleep: async () => undefined }).get('/me')).rejects.toThrow('call_failed');
    expect(refused.sent).toHaveLength(1);
  });

  it('a request of the player does not stand behind the pages that load', async () => {
    const s = site(() => 'hold');
    const api = new ApiClient(s.t, { concurrency: 2, timeoutMs: 60_000 });
    for (const p of ['/a', '/b', '/c']) void api.get(p).catch(() => undefined);
    void api.get('/play', true).catch(() => undefined);
    await flush();
    expect(s.sent).toEqual(['/a', '/b', '/play']);
    api.dispose();
  });

  it('an urgent request does not raise the limit for the others', async () => {
    const ids: string[] = [];
    let cb: (m: unknown) => void = () => undefined;
    const api = new ApiClient({ onMessage: (f) => { cb = f; return () => undefined; }, call: async (_n, a) => { ids.push(String(a?.[0])); } }, { concurrency: 1, timeoutMs: 60_000 });
    void api.get('/a').catch(() => undefined);
    void api.get('/b').catch(() => undefined);
    void api.get('/play', true).catch(() => undefined);
    await flush();
    cb({ apiResult: ids[1], i: 0, n: 1, data: '{}' });          // the urgent one ends
    await flush();
    expect(ids).toHaveLength(2);                                 // /b still waits for /a
    cb({ apiResult: ids[0], i: 0, n: 1, data: '{}' });
    await flush();
    expect(ids).toHaveLength(3);
    api.dispose();
  });
});

const media = (id: number) => ({
  id, track_authorization: 'known.token',
  media: { transcodings: [{ url: `https://api-v2.soundcloud.com/media/soundcloud:tracks:${id}/k/stream/hls`, preset: 'aac_160k', format: { protocol: 'hls', mime_type: 'audio/mp4' } }] },
});

describe('what a list already told', () => {
  afterEach(() => forgetMedia());

  it('saves the request for the track, once', async () => {
    const api = new FakeApi();
    parseTrack(media(1));
    await resolveStream(api, 1);
    expect(api.requests).toHaveLength(1);
    expect(api.requests[0]).toContain('known.token');
    await resolveStream(api, 1);
    expect(api.requests[1]).toBe('/tracks/1');
  });

  it('old data is not used, and refused data falls back to the full way', async () => {
    const api = new FakeApi();
    rememberMedia(media(1), 0);
    await resolveStream(api, 1, true, 700_000);
    expect(api.requests[0]).toBe('/tracks/1');
    rememberMedia(media(2));
    api.failures['https://api-v2.soundcloud.com/media/soundcloud:tracks:2/k/stream/hls'] = [httpError(401)];
    await expect(resolveStream(api, 2)).resolves.toContain('/2/playlist.m3u8');
    expect(api.requests).toContain('/tracks/2');
  });

  it('asks as the player (urgent)', async () => {
    const seen: unknown[] = [];
    const api = new FakeApi(), real = api.json.bind(api);
    await resolveStream({ json: (<T,>(p: string, u?: boolean) => { seen.push(u); return real<T>(p); }) }, 3);
    expect(seen).toEqual([true, true]);
  });
});

describe('the next track, ready in advance', () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  function rig() {
    const api = new FakeApi(), engine = new FakeEngine(), logs: string[] = [];
    let t = 0;
    const pb = new NativePlayback({ api, engine, emit: () => undefined, now: () => t, sleep: async () => undefined, log: (o, c) => logs.push(`${o} ${c}`) });
    const start = async () => { pb.playTracks([track(1), track(2), track(3)], 1); await flush(); engine.emit('loading'); engine.emit('playing', 0); await flush(); };
    const skips = () => logs.filter((l) => l.startsWith('engine_skip')).length;
    return { api, engine, pb, logs, skips, start, wait: (ms: number) => { t += ms; } };
  }

  it('is asked for once while a track plays, and used without asking again', async () => {
    const r = rig();
    await r.start();
    r.engine.emit('playing', 1); r.engine.emit('playing', 2);
    await flush();
    expect(r.api.requests.filter((p) => p === '/tracks/2')).toHaveLength(1);
    const before = r.api.requests.length;
    r.pb.command('next');
    await flush();
    expect(r.api.requests.length).toBe(before);
    expect(r.engine.loads.at(-1)!.url).toContain('/2/playlist.m3u8');
    r.engine.emit('loading'); r.engine.emit('playing', 0);
    expect(r.logs.at(-1)).toMatch(/^engine_start ok .* ahead$/);
  });

  it('an old one is asked for again', async () => {
    const r = rig();
    await r.start();
    r.wait(AHEAD_TTL_MS + 1);
    r.pb.command('next');
    await flush();
    expect(r.api.requests.filter((p) => p === '/tracks/2')).toHaveLength(2);
  });

  it('a dead one is replaced, even when the engine calls the failure permanent', async () => {
    const r = rig();
    await r.start();
    r.pb.command('next');
    await flush();
    r.engine.emit('loading'); r.engine.emit('failed', 0, 200, { message: 'http 403', permanent: true });
    await flush();
    expect(r.skips()).toBe(0);
    expect(r.api.requests.filter((p) => p === '/tracks/2')).toHaveLength(2);
    r.engine.emit('loading'); r.engine.emit('failed', 0, 200, { message: 'http 403', permanent: true });
    await flush();
    expect(r.skips()).toBe(1);                                   // the fresh address failed too: now it is the track
  });

  it('the mark of a prepared address does not stick to the next track', async () => {
    const r = rig();
    await r.start();
    r.pb.command('next');                                        // track 2, prepared
    await flush();
    r.api.json = () => new Promise<never>(() => undefined);      // track 3 never answers
    r.pb.command('next');
    await vi.advanceTimersByTimeAsync(START_TIMEOUT_MS);
    expect(r.logs.filter((l) => l.startsWith('engine_retry'))).toEqual(['engine_retry start_timeout position=0s']);
  });

  it('a failed preparation is silent', async () => {
    const r = rig();
    r.api.failures['/tracks/2'] = [new ApiError('http_500')];
    await r.start();
    r.pb.command('next');
    await flush();
    expect(r.engine.loads.at(-1)!.url).toContain('/2/playlist.m3u8');
    expect(r.skips()).toBe(0);
  });
});

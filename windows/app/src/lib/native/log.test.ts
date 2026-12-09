import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ApiError } from '../api';
import { makeBackends, errorCode, type NativeLog } from './backends';
import { NativePlayback, START_TIMEOUT_MS, STALL_TIMEOUT_MS } from './playback';
import { FakeApi, FakeEngine, httpError, track } from './testkit';

const flush = async () => { for (let i = 0; i < 30; i++) await Promise.resolve(); };

function rig() {
  const api = new FakeApi(), engine = new FakeEngine(), lines: [string, string, number][] = [], fallbacks: string[] = [];
  const log: NativeLog = (o, c, a) => lines.push([o, c, a]);
  let t = 1000;
  const pb = new NativePlayback({
    api, engine, emit: () => undefined, fallback: (u) => fallbacks.push(u), now: () => t, sleep: async () => undefined,
    account: makeBackends(api, log), log,
  });
  const of = (kind: string) => lines.filter((l) => l[0] === kind);
  return { api, engine, pb, lines, of, fallbacks, wait: (ms: number) => { t += ms; } };
}

describe('the log of the own player', () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it('writes how long a start took, once, and that the history was accepted', async () => {
    const r = rig();
    r.pb.playTracks([track(1)], 1);
    r.wait(400);
    await flush();
    r.wait(600);
    r.engine.emit('loading'); r.engine.emit('playing', 0); r.engine.emit('playing', 1);
    await flush();
    expect(r.of('engine_start')).toEqual([['engine_start', 'ok address=400ms total=1000ms', 1]]);
    expect(r.of('history')).toEqual([['history', 'ok', 1]]);
  });

  it('writes why the history was refused', async () => {
    const r = rig();
    r.api.writeFailure = httpError(401);
    r.pb.playTracks([track(1)], 1);
    await flush();
    r.engine.emit('loading'); r.engine.emit('playing', 0);
    await flush();
    expect(r.of('history')).toEqual([['history', 'http_401', 1]]);
  });

  it('does not count a pause as loading time', async () => {
    const r = rig();
    r.pb.playTracks([track(1)], 1);
    await flush();
    r.pb.command('pause'); r.wait(60_000); r.pb.command('play');
    r.engine.emit('loading'); r.engine.emit('playing', 0);
    expect(r.of('engine_start')).toEqual([]);
  });

  it('writes every retry and the hand-over to the site with its reason', async () => {
    const r = rig();
    r.api.failures['/tracks/1'] = [httpError(500), httpError(502), httpError(503), httpError(504)];
    r.pb.playTracks([track(1)], 1);
    await flush();
    expect(r.of('engine_retry')).toEqual([['engine_retry', 'http_500', 1], ['engine_retry', 'http_502', 2], ['engine_retry', 'http_503', 3]]);
    expect(r.of('engine_site')).toEqual([['engine_site', 'http_504', 4]]);
    expect(r.fallbacks).toHaveLength(1);
  });

  it('writes a start timeout, a stall and an engine failure', async () => {
    const r = rig();
    r.pb.playTracks([track(1)], 1);
    await flush();
    await vi.advanceTimersByTimeAsync(START_TIMEOUT_MS);
    await flush();
    r.engine.emit('loading'); r.engine.emit('playing', 5); r.engine.emit('buffering', 7);
    await vi.advanceTimersByTimeAsync(STALL_TIMEOUT_MS);
    await flush();
    r.engine.emit('loading'); r.engine.emit('failed', 7, 200, { message: 'no sound device', permanent: true });
    expect(r.of('engine_retry').map((l) => l[1])).toEqual(['start_timeout position=0s', 'stall position=7s']);
    expect(r.of('engine_site').map((l) => l[1])).toEqual(['engine_failed no sound device position=7s']);
  });

  it('writes the answer to a like', async () => {
    const api = new FakeApi(), lines: string[] = [];
    const b = makeBackends(api, (o, c) => lines.push(`${o} ${c}`));
    await b.likes.set(track(1), true);
    api.writeFailure = new ApiError('http_403');
    await expect(b.likes.set(track(1), false)).rejects.toThrow();
    expect(lines).toEqual(['like ok', 'like http_403']);
  });

  it('names an unknown error without a code', () => {
    expect(errorCode('bad_url')).toBe('engine bad_url');
    expect(errorCode(new Error('x'.repeat(500))).length).toBe(200);
  });

  it('a log that throws does not stop the music', async () => {
    const api = new FakeApi(), engine = new FakeEngine();
    const pb = new NativePlayback({ api, engine, emit: () => undefined, fallback: () => undefined, sleep: async () => undefined, log: () => { throw new Error('disk'); } });
    pb.playTracks([track(1)], 1);
    await flush();
    expect(() => { engine.emit('loading'); engine.emit('playing', 0); }).not.toThrow();
    expect(engine.loads).toHaveLength(1);
  });
});

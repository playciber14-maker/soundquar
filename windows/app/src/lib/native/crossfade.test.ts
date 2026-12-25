import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import type { SiteState } from '../player';
import { AHEAD_TTL_MS, CROSSFADE_LEAD_S, NativePlayback } from './playback';
import { CROSSFADE_DEFAULT, CROSSFADE_MAX, loadCrossfade, saveCrossfade } from './setting';
import { FakeApi, FakeEngine, track } from './testkit';

const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };
const list = [track(1), track(2), track(3)];                    // 200 s each

function rig(seconds: () => number) {
  const eng = new FakeEngine(), api = new FakeApi(), msgs: unknown[] = [], clock = { t: 1_000_000 }, logs: string[] = [];
  const pb = new NativePlayback({
    api, engine: eng, emit: (m) => msgs.push(m), now: () => clock.t, sleep: async () => undefined, random: () => 0.5,
    crossfade: seconds, log: (o, c) => logs.push(`${o} ${c}`),
  });
  const last = () => msgs.filter((m): m is SiteState => typeof (m as SiteState).title === 'string').at(-1)!;
  return { pb, eng, api, msgs, clock, logs, last };
}
type Rig = ReturnType<typeof rig>;

/** Track 1 plays; its position is `at` seconds. */
async function playing(r: Rig, at = 10) {
  r.pb.playTracks(list, 1);
  await flush();
  r.eng.emit('loading');
  r.eng.emit('playing', at, 200);
  await flush();                                                  // the address of track 2 arrives
}

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

describe('crossfade: when it starts', () => {
  test('near the end, with the next address ready: the next track is started under this one, the old sound is not stopped', async () => {
    const r = rig(() => 5);
    await playing(r);
    const stops = r.eng.count('stop');
    r.eng.emit('playing', 200 - (5 + CROSSFADE_LEAD_S), 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(1);
    expect(r.eng.crossfades[0].seconds).toBe(5);
    expect(r.eng.crossfades[0].url).toContain('/2/playlist.m3u8');
    expect(r.eng.loads).toHaveLength(1);                          // only the first track was loaded plainly
    expect(r.eng.count('stop')).toBe(stops);                      // the engine fades the old sound itself
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 191, playing: true });      // it is still the one that is heard
    r.eng.emit('loading', 0, 0);
    expect(r.last().title).toBe('Track 1');
    r.eng.emit('playing', 0, 190);
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 0, playing: true });
  });

  test('earlier than that nothing happens, and the first tick after the start is enough to prepare the address', async () => {
    const r = rig(() => 5);
    await playing(r);
    r.eng.emit('playing', 200 - (5 + CROSSFADE_LEAD_S) - 1, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
    expect(r.api.count('/tracks/2')).toBeGreaterThan(0);
  });

  test('off (0 seconds): the track just ends and the next one is loaded the old way', async () => {
    const r = rig(() => 0);
    await playing(r);
    r.eng.emit('playing', 194, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1].url).toContain('/2/playlist.m3u8');
  });

  test('the setting is read while playing: switched on in the middle of a track, it works for that track', async () => {
    let s = 0;
    const r = rig(() => s);
    await playing(r);
    s = 6;
    r.eng.emit('playing', 200 - 6 - CROSSFADE_LEAD_S, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(1);
  });

  test('the address of the next track is not ready: no crossfade, the track ends normally', async () => {
    const r = rig(() => 5);
    r.api.failures['/tracks/2'] = [new Error('x')];                // the advance request fails; the plain start later asks again
    await playing(r);
    r.eng.emit('playing', 200 - 9, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.loads.at(-1)?.url).toContain('/2/playlist.m3u8');
  });

  test('an address that is too old is not used', async () => {
    const r = rig(() => 5);
    await playing(r);
    r.clock.t += AHEAD_TTL_MS + 1;
    r.eng.emit('playing', 200 - 9, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
  });

  test('the last track of the queue, a paused player and a short track do not crossfade', async () => {
    const a = rig(() => 5);
    a.pb.playTracks([track(1)], 1);
    await flush();
    a.eng.emit('loading');
    a.eng.emit('playing', 190, 200);
    await flush();
    expect(a.eng.crossfades).toHaveLength(0);

    const b = rig(() => 5);
    await playing(b);
    b.pb.command('pause');
    b.eng.emit('paused', 200 - 9, 200);
    await flush();
    expect(b.eng.crossfades).toHaveLength(0);
    b.eng.emit('playing', 200 - 8, 200);                          // an event of the engine that was already on its way when "pause" was pressed
    await flush();
    expect(b.eng.crossfades).toHaveLength(0);

    const c = rig(() => 5);
    c.pb.playTracks([track(1, { durationMs: 12_000 }), track(2)], 1);
    await flush();
    c.eng.emit('loading');
    c.eng.emit('playing', 3, 12);
    await flush();
    c.eng.emit('playing', 4, 12);
    await flush();
    expect(c.eng.crossfades).toHaveLength(0);
  });

  test('the very end (less than a second left): the track just ends', async () => {
    const r = rig(() => 5);
    await playing(r);
    r.eng.emit('playing', 199.5, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
  });
});

describe('crossfade: after it started', () => {
  async function faded(r: Rig) {
    await playing(r);
    r.eng.emit('playing', 200 - 9, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(1);
  }

  test('late events of the old track are still about the old one, until the engine reports the new one', async () => {
    const r = rig(() => 5);
    await faded(r);
    r.eng.emit('playing', 195, 200);                              // the old track, still in flight
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 195 });
    r.eng.emit('loading', 0, 190);
    r.eng.emit('playing', 1, 190);
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 1, duration: 190 });
  });

  test('it asks for one crossfade only, and the next track after it is prepared', async () => {
    const r = rig(() => 5);
    await faded(r);
    r.eng.emit('loading', 0, 200);
    r.eng.emit('playing', 1, 200);
    await flush();
    r.eng.emit('playing', 2, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(1);
    expect(r.api.count('/tracks/3')).toBeGreaterThan(0);
  });

  test('the log says it was a crossfade start', async () => {
    const r = rig(() => 5);
    await faded(r);
    r.eng.emit('loading', 0, 200);
    r.eng.emit('playing', 1, 200);
    expect(r.logs.some((l) => /^engine_start ok .* ahead fade$/.test(l))).toBe(true);
  });

  test('the engine cannot do it (no second sound output): the current track plays to its end, the next one is then loaded the plain way', async () => {
    const r = rig(() => 5);
    r.eng.failCrossfade = new Error('no_sound_device');
    await playing(r);
    r.eng.emit('playing', 200 - 9, 200);
    await flush();
    expect(r.eng.loads).toHaveLength(1);
    expect(r.last().title).toBe('Track 1');
    r.eng.emit('playing', 200 - 8, 200);
    await flush();
    expect(r.eng.count('crossfade')).toBe(1);                      // not tried again and again
    const asked = r.api.requests.length;
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1].url).toContain('/2/playlist.m3u8');
    expect(r.api.requests.length).toBe(asked);                     // with the address that was ready
    expect(r.last().title).toBe('Track 2');
  });

  test('"next" pressed during the fade loads the track after it the plain way (the engine stops the old sound)', async () => {
    const r = rig(() => 5);
    await faded(r);
    r.eng.emit('loading', 0, 200);
    r.eng.emit('playing', 0.5, 200);
    r.pb.command('next');
    await flush();
    expect(r.eng.loads.at(-1)?.url).toContain('/3/playlist.m3u8');
    expect(r.eng.crossfades).toHaveLength(1);
  });

  test('a next track that breaks before its first sound: the current one plays to its end, then the next is started anew', async () => {
    const r = rig(() => 5);
    await faded(r);
    r.eng.emit('loading', 0, 200);
    r.eng.emit('failed', 0, 200, { message: 'http 403', permanent: false });
    await flush();
    expect(r.eng.count('stay')).toBe(1);
    expect(r.eng.loads).toHaveLength(1);
    r.eng.emit('playing', 193, 200);
    await flush();
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 193 });
    expect(r.eng.crossfades).toHaveLength(1);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.loads.at(-1)?.url).toContain('/2/playlist.m3u8');
    expect(r.last().title).toBe('Track 2');
  });
});

describe('the setting', () => {
  const kv = () => { const m = new Map<string, string>(); return { get: (k: string) => m.get(k) ?? null, set: (k: string, v: string) => { m.set(k, v); } }; };
  test('off by default; saves seconds; keeps them in range', () => {
    const s = kv();
    expect(loadCrossfade(s)).toBe(0);
    saveCrossfade(s, 7);
    expect(loadCrossfade(s)).toBe(7);
    saveCrossfade(s, 99);
    expect(loadCrossfade(s)).toBe(CROSSFADE_MAX);
    saveCrossfade(s, 0);
    expect(loadCrossfade(s)).toBe(0);
    saveCrossfade(s, Number.NaN);
    expect(loadCrossfade(s)).toBe(0);
    s.set('sq.crossfade', 'garbage');
    expect(loadCrossfade(s)).toBe(0);
    s.set('sq.crossfade', '99');
    expect(loadCrossfade(s)).toBe(CROSSFADE_MAX);
    s.set('sq.crossfade', '0.4');
    expect(loadCrossfade(s)).toBe(0);
    expect(CROSSFADE_DEFAULT).toBeGreaterThanOrEqual(1);
    expect(CROSSFADE_DEFAULT).toBeLessThanOrEqual(CROSSFADE_MAX);
  });
  test('a broken storage does not throw', () => {
    const bad = { get: () => { throw new Error('x'); }, set: () => { throw new Error('x'); } };
    expect(loadCrossfade(bad)).toBe(0);
    expect(() => saveCrossfade(bad, 5)).not.toThrow();
  });
});

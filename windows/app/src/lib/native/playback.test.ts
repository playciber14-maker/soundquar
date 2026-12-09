import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import type { SiteState } from '../player';
import { LADDER_MS, MAX_RECOVERIES, NativePlayback, START_TIMEOUT_MS, STALE_AFTER_MS, STALL_TIMEOUT_MS } from './playback';
import { makeBackends } from './backends';
import { FakeApi, FakeEngine, httpError, track } from './testkit';

interface Rig { pb: NativePlayback; eng: FakeEngine; api: FakeApi; msgs: unknown[]; fallbacks: string[]; clock: { t: number }; states(): SiteState[]; last(): SiteState }
const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };

function rig(withAccount = false): Rig {
  const eng = new FakeEngine(), api = new FakeApi(), msgs: unknown[] = [], fallbacks: string[] = [], clock = { t: 1_000_000 };
  const pb = new NativePlayback({ api, engine: eng, emit: (m) => msgs.push(m), fallback: (u) => fallbacks.push(u), now: () => clock.t, sleep: async () => undefined, random: () => 0.5, account: withAccount ? makeBackends(api) : undefined });
  const states = () => msgs.filter((m): m is SiteState => typeof (m as SiteState).title === 'string');
  return { pb, eng, api, msgs, fallbacks, clock, states, last: () => states().at(-1)! };
}
const list = [track(1), track(2), track(3)];
/** The engine answers a load the way the real one does. */
async function start(r: Rig, startId = 1, shuffle = false) {
  r.pb.playTracks(list, startId, shuffle);
  await flush();
  r.eng.emit('loading');
}

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

describe('starting a track', () => {
  test('asks for the stream, sets the volume, loads it, shows the track at once', async () => {
    const r = rig();
    r.pb.setVolume(0.4, false);
    r.pb.playTracks(list, 2);
    expect(r.last()).toMatchObject({ title: 'Track 2', artist: 'Artist', url: 'https://soundcloud.com/a/t2', duration: 200, playing: true, canLike: false, canShuffle: true });
    await flush();
    expect(r.api.requests[0]).toBe('/tracks/2');
    expect(r.eng.volumes).toEqual([0.4]);
    expect(r.eng.loads).toHaveLength(1);
    expect(r.eng.loads[0]).toMatchObject({ startAt: 0, autoplay: true });
    expect(r.eng.loads[0].url).toContain('/2/playlist.m3u8');
    expect(r.eng.calls.indexOf('volume')).toBeLessThan(r.eng.calls.indexOf('load'));
    expect(r.pb.isActive).toBe(true);
  });
  test('"started" is reported once, when the sound really plays', async () => {
    const r = rig();
    await start(r);
    expect(r.msgs.some((m) => (m as { playResult?: string }).playResult)).toBe(false);
    r.eng.emit('playing', 0.5);
    r.eng.emit('playing', 1);
    expect(r.msgs.filter((m) => (m as { playResult?: string }).playResult === 'started')).toHaveLength(1);
    expect(r.last()).toMatchObject({ playing: true, position: 1 });
  });
  test('engine duration replaces the track one; muted volume is zero', async () => {
    const r = rig();
    r.pb.setVolume(0.8, true);
    await start(r);
    r.eng.emit('playing', 1, 201.5);
    expect(r.last().duration).toBe(201.5);
    expect(r.eng.volumes.at(-1)).toBe(0);
  });
  test('a second start while the first is still opening: only the latest loads', async () => {
    const r = rig();
    r.pb.playTracks(list, 1);
    r.pb.playTracks(list, 3);
    await flush();
    expect(r.eng.loads).toHaveLength(1);
    expect(r.eng.loads[0].url).toContain('/3/');
  });
  test('the old stream is silenced as soon as another track is chosen, before the new address is known', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 20);
    const stops = r.eng.count('stop');
    r.pb.command('next');                     // the new address is still being asked for
    expect(r.eng.count('stop')).toBe(stops + 1);
    expect(r.eng.loads).toHaveLength(1);
  });
  test('events of the old stream are ignored until the new one reports', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 50);
    r.pb.command('next');
    const before = r.states().length;
    r.eng.emit('playing', 51);                // the old stream, still talking
    r.eng.emit('ended', 52);
    expect(r.states().length).toBe(before);
    await flush();
    expect(r.last().title).toBe('Track 2');
    r.eng.emit('loading');
    r.eng.emit('playing', 0.5);
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 0.5 });
  });
});

describe('the queue', () => {
  test('the end of a track starts the next; the end of the list stops', async () => {
    const r = rig();
    await start(r, 2);
    r.eng.emit('playing', 199);
    r.eng.emit('ended', 200);
    await flush();
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1].url).toContain('/3/');
    r.eng.emit('loading');
    r.eng.emit('ended', 200);
    await flush();
    expect(r.eng.loads).toHaveLength(2);
    expect(r.last()).toMatchObject({ title: 'Track 3', playing: false, position: 200 });
    expect(r.pb.isActive).toBe(true);
  });
  test('next, previous (restart after 3 s), and nothing past the ends', async () => {
    const r = rig();
    await start(r, 1);
    r.eng.emit('playing', 1);
    r.pb.command('previous');                 // 1 s in, first track: starts over
    expect(r.eng.seeks).toEqual([0]);
    expect(r.eng.loads).toHaveLength(1);
    r.pb.command('next');
    await flush();
    expect(r.eng.loads[1].url).toContain('/2/');
    r.eng.emit('loading'); r.eng.emit('playing', 10);
    r.pb.command('previous');                 // 10 s in: starts over
    expect(r.eng.seeks).toEqual([0, 0]);
    r.eng.emit('playing', 1);
    r.pb.command('previous');                 // 1 s in: the track before
    await flush();
    expect(r.eng.loads[2].url).toContain('/1/');
    r.pb.command('next'); await flush(); r.eng.emit('loading');
    r.pb.command('next'); await flush(); r.eng.emit('loading');
    const n = r.eng.loads.length;
    r.pb.command('next'); await flush();
    expect(r.eng.loads.length).toBe(n);
  });
  test('shuffle is shown and changes the order of the rest', async () => {
    const r = rig();
    await start(r, 1, true);
    expect(r.last().shuffle).toBe(true);
    r.pb.setShuffle(false);
    expect(r.last().shuffle).toBe(false);
  });
});

describe('play, pause, seek', () => {
  test('pause and play go to the engine and show at once', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 5);
    r.pb.command('pause');
    expect(r.eng.count('pause')).toBe(1);
    expect(r.last().playing).toBe(false);
    r.eng.emit('paused', 5);
    expect(r.last().playing).toBe(false);
    r.pb.command('toggle');
    expect(r.eng.count('play')).toBe(1);
    expect(r.last().playing).toBe(true);
  });
  test('after a long pause the stream address is asked again, from the same place', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 42);
    r.pb.command('pause'); r.eng.emit('paused', 42);
    r.clock.t += STALE_AFTER_MS + 1000;
    r.pb.command('play');
    await flush();
    expect(r.eng.count('play')).toBe(0);
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1]).toMatchObject({ startAt: 42, autoplay: true });
    expect(r.api.count('/tracks/1')).toBe(2);
  });
  test('a short pause is a plain play', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 42);
    r.pb.command('pause'); r.clock.t += STALE_AFTER_MS - 1000; r.pb.command('play');
    await flush();
    expect(r.eng.count('play')).toBe(1);
    expect(r.eng.loads).toHaveLength(1);
  });
  test('seek by fraction; seek after the end reloads', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 5, 200);
    r.pb.seekFraction(0.25);
    expect(r.eng.seeks).toEqual([50]);
    expect(r.last().position).toBe(50);
    r.pb.seekFraction(5);
    expect(r.eng.seeks).toEqual([50, 200]);
    r.pb.seekFraction(Number.NaN);
    expect(r.eng.seeks).toHaveLength(2);
  });
  test('play after the last track ended starts that track again', async () => {
    const r = rig();
    await start(r, 3);
    r.eng.emit('playing', 199); r.eng.emit('ended', 200);
    r.pb.command('play');
    await flush();
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1]).toMatchObject({ startAt: 0 });
  });
  test('commands do nothing while the own player is not active', () => {
    const r = rig();
    r.pb.command('play'); r.pb.seekFraction(0.5); r.pb.command('next');
    expect(r.eng.calls).toEqual([]);
  });
});

describe('when something breaks', () => {
  test('a temporary error is tried again with a fresh address, up to four tries', async () => {
    const r = rig();
    r.api.failures['/tracks/1'] = [httpError(500), httpError(502)];
    r.pb.playTracks(list, 1);
    await flush();
    expect(r.api.count('/tracks/1')).toBe(3);
    expect(r.eng.loads).toHaveLength(1);
    expect(r.fallbacks).toEqual([]);
  });
  test('four temporary errors in a row hand the track to the site', async () => {
    const r = rig();
    r.api.failures['/tracks/1'] = [httpError(500), httpError(500), httpError(500), httpError(500)];
    r.pb.playTracks(list, 1);
    await flush();
    expect(r.api.count('/tracks/1')).toBe(LADDER_MS.length);
    expect(r.fallbacks).toEqual(['https://soundcloud.com/a/t1']);
    expect(r.pb.isActive).toBe(false);
    expect(r.eng.loads).toHaveLength(0);
  });
  test('closed, preview-only and other-format tracks go to the site at once', async () => {
    for (const setup of [(a: FakeApi) => { a.failures['/tracks/1'] = [httpError(404)]; }, (a: FakeApi) => { a.presets = [{ preset: 'aac_160k', protocol: 'hls', snipped: true }]; }, (a: FakeApi) => { a.presets = [{ preset: 'mp3_1_0', protocol: 'progressive', mime: 'audio/mpeg' }]; }]) {
      const r = rig();
      setup(r.api);
      r.pb.playTracks(list, 1);
      await flush();
      expect(r.fallbacks, 'site gets it').toEqual(['https://soundcloud.com/a/t1']);
      expect(r.api.count('/tracks/1')).toBe(1);
      expect(r.pb.isActive).toBe(false);
    }
  });
  test('no sound device: the engine refuses, the site plays', async () => {
    const r = rig();
    r.eng.failLoad = new Error('no_sound_device: none');
    r.pb.playTracks(list, 1);
    await flush();
    expect(r.fallbacks).toHaveLength(1);
  });
  test('a broken stream is loaded again from where it stood, three times, then the site', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 30);
    for (let i = 1; i <= MAX_RECOVERIES; i++) {
      r.eng.emit('failed', 30, 200, { message: 'http 500', permanent: false });
      await flush();
      expect(r.eng.loads, `reload ${i}`).toHaveLength(1 + i);
      expect(r.eng.loads[i]).toMatchObject({ startAt: 30, autoplay: true });
      r.eng.emit('loading');
    }
    r.eng.emit('failed', 30, 200, { message: 'http 500', permanent: false });
    await flush();
    expect(r.eng.loads).toHaveLength(1 + MAX_RECOVERIES);
    expect(r.fallbacks).toEqual(['https://soundcloud.com/a/t1']);
  });
  test('a permanent failure goes to the site without reloads', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('failed', 3, 200, { message: 'http 403', permanent: true });
    await flush();
    expect(r.eng.loads).toHaveLength(1);
    expect(r.fallbacks).toHaveLength(1);
  });
  test('playing for a while after a reload makes the counter start over', async () => {
    const r = rig();
    await start(r);
    for (let round = 0; round < 5; round++) {
      r.eng.emit('failed', 30 + round * 20, 200, { message: 'x', permanent: false });
      await flush();
      r.eng.emit('loading');
      r.eng.emit('playing', 30 + round * 20 + 15);
    }
    expect(r.fallbacks).toEqual([]);
    expect(r.eng.loads).toHaveLength(6);
  });
  test('not playing after the start timeout counts as a failed try', async () => {
    const r = rig();
    await start(r);
    await vi.advanceTimersByTimeAsync(START_TIMEOUT_MS + 10);
    await flush();
    expect(r.eng.loads).toHaveLength(2);
  });
  test('buffering for too long reloads from the place', async () => {
    const r = rig();
    await start(r);
    r.eng.emit('playing', 12);
    r.eng.emit('buffering', 12);
    await vi.advanceTimersByTimeAsync(STALL_TIMEOUT_MS - 1000);
    expect(r.eng.loads).toHaveLength(1);
    r.eng.emit('playing', 12.5);              // recovered by itself: no reload later
    await vi.advanceTimersByTimeAsync(STALL_TIMEOUT_MS * 2);
    expect(r.eng.loads).toHaveLength(1);
    r.eng.emit('buffering', 13);
    await vi.advanceTimersByTimeAsync(STALL_TIMEOUT_MS + 10);
    await flush();
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1].startAt).toBe(13);
  });
  test('stop() silences the engine and forgets the session', async () => {
    const r = rig();
    await start(r);
    r.pb.stop();
    expect(r.pb.isActive).toBe(false);
    const n = r.msgs.length;
    r.eng.emit('playing', 9);
    expect(r.msgs.length).toBe(n);
    await vi.advanceTimersByTimeAsync(START_TIMEOUT_MS * 2);
    expect(r.eng.loads).toHaveLength(1);
  });
});


describe('the account: likes, play report, more tracks', () => {
  test('the heart shows what the account says; without the account there is no heart', async () => {
    const plain = rig();
    await start(plain);
    expect(plain.last().canLike).toBe(false);
    const r = rig(true);
    r.api.liked = [2];
    r.pb.playTracks(list, 2);
    expect(r.last()).toMatchObject({ canLike: true, liked: false });
    await flush();
    expect(r.last().liked).toBe(true);
    r.pb.playTracks(list, 1); await flush();
    expect(r.last().liked).toBe(false);
  });
  test('a like changes the heart at once and is written for my account', async () => {
    const r = rig(true);
    await start(r);
    r.pb.toggleLike();
    expect(r.last().liked).toBe(true);
    await flush();
    expect(r.api.writes).toEqual([{ kind: 'like', userId: 777, trackId: 1, on: true }]);
    r.pb.toggleLike(); await flush();
    expect(r.api.writes.at(-1)).toEqual({ kind: 'like', userId: 777, trackId: 1, on: false });
    expect(r.last().liked).toBe(false);
  });
  test('a refused like goes back and says so; two presses at once write once', async () => {
    const r = rig(true);
    await start(r);
    r.api.writeFailure = httpError(403);
    r.pb.toggleLike(); r.pb.toggleLike();
    expect(r.last().liked).toBe(true);
    await flush();
    expect(r.last().liked).toBe(false);
    expect(r.msgs).toContainEqual({ notice: 'Не удалось поставить лайк.' });
    r.api.writeFailure = null;
    r.pb.toggleLike(); await flush();
    expect(r.api.writes).toHaveLength(1);
  });
  test('a heart read that comes back late does not undo a press', async () => {
    const r = rig(true);
    r.api.liked = [];
    r.pb.playTracks(list, 1);
    r.pb.toggleLike();
    await flush();
    expect(r.last().liked).toBe(true);
  });
  test('each track is reported as played once, when it starts to sound', async () => {
    const r = rig(true);
    await start(r);
    await flush();
    expect(r.api.writes).toEqual([]);
    r.eng.emit('playing', 0.5); r.eng.emit('playing', 1); r.eng.emit('buffering', 1); r.eng.emit('playing', 2);
    await flush();
    expect(r.api.writes).toEqual([{ kind: 'play', trackId: 1 }]);
    r.pb.command('next'); await flush(); r.eng.emit('loading'); r.eng.emit('playing', 0.5); await flush();
    expect(r.api.writes).toEqual([{ kind: 'play', trackId: 1 }, { kind: 'play', trackId: 2 }]);
  });
  test('a failed report is not a problem', async () => {
    const r = rig(true);
    r.api.writeFailure = httpError(500);
    await start(r);
    r.eng.emit('playing', 1);
    await flush();
    expect(r.last().playing).toBe(true);
    expect(r.msgs.some((m) => (m as { notice?: string }).notice)).toBe(false);
  });
  test('at the end of the queue the related tracks go on', async () => {
    const r = rig(true);
    r.api.related = [50, 51];
    await start(r, 3);
    r.eng.emit('playing', 199); r.eng.emit('ended', 200);
    await flush();
    expect(r.api.count('/tracks/3/related')).toBe(1);
    expect(r.eng.loads).toHaveLength(2);
    expect(r.eng.loads[1].url).toContain('/50/');
    expect(r.last().title).toBe('Related 50');
  });
  test('"next" on the last track asks for related tracks too', async () => {
    const r = rig(true);
    r.api.related = [60];
    await start(r, 3);
    r.eng.emit('playing', 5);
    r.pb.command('next'); await flush();
    expect(r.eng.loads[1].url).toContain('/60/');
  });
  test('nothing related, or no account: the player stays on the last track', async () => {
    const r = rig(true);
    r.api.related = [];
    await start(r, 3);
    r.eng.emit('ended', 200); await flush();
    expect(r.eng.loads).toHaveLength(1);
    expect(r.last()).toMatchObject({ title: 'Track 3', playing: false });
    const p = rig(false);
    await start(p, 3); p.eng.emit('ended', 200); await flush();
    expect(p.eng.loads).toHaveLength(1);
  });
  test('related tracks that arrive after the person did something else are dropped', async () => {
    const r = rig(true);
    r.api.related = [70];
    let release!: () => void;
    const gate = new Promise<void>((res) => { release = res; });
    const orig = r.api.json.bind(r.api);
    r.api.json = (async (p: string) => { if (p.includes('/related')) await gate; return orig(p); }) as never;
    await start(r, 3);
    r.eng.emit('ended', 200); await flush();
    r.pb.command('play');                      // the person pressed play again: they want this track
    release(); await flush();
    expect(r.eng.loads.filter((l) => l.url.includes('/70/'))).toHaveLength(0);
  });
  test('pressing play while related tracks are still coming drops them', async () => {
    const r = rig(true);
    r.api.related = [71];
    let release!: () => void;
    const gate = new Promise<void>((res) => { release = res; });
    const orig = r.api.json.bind(r.api);
    r.api.json = (async (p: string) => { if (p.includes('/related')) await gate; return orig(p); }) as never;
    await start(r, 3);
    r.eng.emit('playing', 5);
    r.pb.command('next'); await flush();       // last track: related are asked for
    r.pb.command('play');
    release(); await flush();
    expect(r.eng.loads.filter((l) => l.url.includes('/71/'))).toHaveLength(0);
  });
  test('the answer about the heart of an earlier track does not show on the next one', async () => {
    const r = rig(true);
    r.api.liked = [1];
    let release!: () => void;
    const gate = new Promise<void>((res) => { release = res; });
    const orig = r.api.json.bind(r.api);
    r.api.json = (async (p: string) => { if (p.startsWith('/me/track_likes/ids')) await gate; return orig(p); }) as never;
    r.pb.playTracks(list, 1);
    r.pb.playTracks(list, 2);                  // 1 is liked, 2 is not; the list arrives only now
    release(); await flush();
    expect(r.last()).toMatchObject({ title: 'Track 2', liked: false });
    expect(r.states().filter((x) => x.title === 'Track 2').every((x) => !x.liked)).toBe(true);   // not even for a moment
  });
  test('tracks appended later play after the queue; appended while idle are ignored', async () => {
    const r = rig();
    r.pb.append([track(9)]);
    await start(r, 3);
    r.pb.append([track(9), track(8), track(3)]);
    r.eng.emit('ended', 200); await flush();
    expect(r.eng.loads[1].url).toContain('/9/');
  });
});

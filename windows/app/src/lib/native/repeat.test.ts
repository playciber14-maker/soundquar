// 0.9.1: repeat and the queue screen in the own player (the same cases as the Mac self-test repeatPlaybackCheck).
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import type { SiteState } from '../player';
import { CROSSFADE_LEAD_S, EMPTY_QUEUE, MAX_SKIPS, NOTICE_TOO_MANY, NativePlayback, type QueueSnapshot } from './playback';
import { makeBackends } from './backends';
import { FakeApi, FakeEngine, httpError, track } from './testkit';

const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };
const settle = async () => { for (let i = 0; i < 20; i++) await flush(); };

function rig(o: { crossfade?: number; account?: boolean; hold?: () => boolean } = {}) {
  const eng = new FakeEngine(), api = new FakeApi(), msgs: unknown[] = [], clock = { t: 1_000_000 };
  const pb = new NativePlayback({
    api, engine: eng, emit: (m) => msgs.push(m), now: () => clock.t, sleep: async () => undefined, random: () => 0.5,
    crossfade: () => o.crossfade ?? 0, account: o.account ? makeBackends(api) : undefined, stopAtEnd: o.hold,
  });
  const states = () => msgs.filter((m): m is SiteState => typeof (m as SiteState).title === 'string');
  const queues = () => msgs.filter((m): m is { queue: QueueSnapshot } => typeof m === 'object' && m !== null && 'queue' in m).map((m) => m.queue);
  const notices = () => msgs.filter((m): m is { notice: string } => typeof (m as { notice?: unknown }).notice === 'string').map((m) => m.notice);
  const plays = () => api.writes.filter((w) => w.kind === 'play').map((w) => (w as { trackId: number }).trackId);
  return { pb, eng, api, msgs, clock, last: () => states().at(-1)!, queues, notices, plays };
}
type Rig = ReturnType<typeof rig>;
const list = [track(1), track(2), track(3)];                    // 200 s each

/** A list starts at `start` and sounds. */
async function playing(r: Rig, l = list, start = l[0].id) {
  r.pb.playTracks(l, start);
  await flush();
  r.eng.emit('loading');
  r.eng.emit('playing', 1, 200);
  await flush();
}
/** The current track ends; the next one (a new load) starts to sound. */
async function endAndNext(r: Rig) {
  r.eng.emit('ended', 200, 200);
  await flush();
  r.eng.emit('loading');
  r.eng.emit('playing', 1, 200);
  await flush();
}

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

describe('repeat one track', () => {
  test('the track starts again in place: no new address, no new load, no second play report', async () => {
    const r = rig({ account: true });
    r.pb.setRepeat('one');
    await playing(r);
    expect(r.plays()).toEqual([1]);
    expect(r.api.count('/tracks/1')).toBe(1);                       // the start only: the same track is not prepared in advance
    const loads = r.eng.loads.length, asked = r.api.count('/tracks/1'), plays = r.eng.count('play');
    for (let lap = 0; lap < 3; lap++) {
      r.eng.emit('ended', 200, 200);
      await flush();
      expect(r.last()).toMatchObject({ title: 'Track 1', position: 0, playing: true });
      r.eng.emit('playing', 1, 200);
      await flush();
    }
    expect(r.eng.count('play')).toBe(plays + 3);                    // the engine plays an ended stream from the start
    expect(r.eng.loads.length).toBe(loads);
    expect(r.api.count('/tracks/1')).toBe(asked);
    expect(r.api.count('/tracks/2')).toBe(0);                       // nor is the next track prepared: it does not come
    expect(r.plays()).toEqual([1]);
  });
  test('Next and Previous still change the track', async () => {
    const r = rig();
    r.pb.setRepeat('one');
    await playing(r);
    r.pb.command('next');
    expect(r.last().title).toBe('Track 2');
    await flush(); r.eng.emit('loading'); r.eng.emit('playing', 1, 200); await flush();
    r.pb.command('previous');
    expect(r.last().title).toBe('Track 1');
  });
  test('no crossfade into itself, and the sleep timer is told the track simply ends', async () => {
    const r = rig({ crossfade: 5 });
    r.pb.setRepeat('one');
    await playing(r);
    expect(r.pb.crossfadeLead()).toBe(0);
    r.eng.emit('playing', 200 - (5 + CROSSFADE_LEAD_S) + 1, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
    expect(r.last()).toMatchObject({ title: 'Track 1', playing: true });
  });
  test('a broken track goes to the next one instead of trying itself forever', async () => {
    const r = rig();
    r.pb.setRepeat('one');
    r.api.failures['/tracks/1'] = [httpError(404)];
    r.pb.playTracks(list, 1);
    await settle();
    expect(r.last().title).toBe('Track 2');
    expect(r.notices()[0]).toContain('Не удалось сыграть «Track 1»');
  });
});

describe('repeat the list', () => {
  test('after the last track the list again; no similar tracks are asked for', async () => {
    const r = rig({ account: true });
    r.api.related = [50, 51];
    r.pb.setRepeat('all');
    await playing(r, [track(1), track(2)]);
    const titles = [r.last().title];
    for (let i = 0; i < 3; i++) { await endAndNext(r); titles.push(r.last().title); }
    expect(titles).toEqual(['Track 1', 'Track 2', 'Track 1', 'Track 2']);
    expect(r.api.requests.some((p) => p.includes('/related'))).toBe(false);
    expect(r.plays()).toEqual([1, 2, 1, 2]);                        // a round of several tracks: each play is reported
  });
  test('repeat off again: at the end the similar tracks come', async () => {
    const r = rig({ account: true });
    r.api.related = [50];
    r.pb.setRepeat('all');
    await playing(r, [track(1)]);
    r.pb.setRepeat('off');
    r.eng.emit('ended', 200, 200);
    await settle();
    expect(r.last().title).toBe('Related 50');
    const q = r.queues().at(-1)!;
    expect(q.current?.source).toBe('related');
  });
  test('a round of one track starts again in place like repeat one', async () => {
    const r = rig({ account: true });
    r.pb.setRepeat('all');
    await playing(r, [track(1)]);
    const loads = r.eng.loads.length;
    r.eng.emit('ended', 200, 200);
    await flush();
    r.eng.emit('playing', 1, 200);
    await flush();
    expect(r.eng.loads.length).toBe(loads);
    expect(r.plays()).toEqual([1]);
  });
  test('crossfade goes on across the round: from the last track into the first one', async () => {
    const r = rig({ crossfade: 5 });
    r.pb.setRepeat('all');
    await playing(r, [track(1), track(2)], 2);
    expect(r.api.count('/tracks/1')).toBeGreaterThan(0);          // the first track of the next round is prepared
    r.eng.emit('playing', 200 - (5 + CROSSFADE_LEAD_S), 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(1);
    expect(r.eng.crossfades[0].url).toContain('/1/playlist.m3u8');
    expect(r.last().title).toBe('Track 2');                       // heard to its end
    r.eng.emit('loading', 0, 0);
    r.eng.emit('playing', 0, 200);
    expect(r.last().title).toBe('Track 1');
  });
  test('a list where every track breaks stops after one try of each, with a message', async () => {
    const r = rig();
    r.pb.setRepeat('all');
    r.api.failures['/tracks/1'] = [httpError(404), httpError(404)];
    r.api.failures['/tracks/2'] = [httpError(404), httpError(404)];
    r.pb.playTracks([track(1), track(2)], 1);
    await settle();
    expect(r.last()).toMatchObject({ playing: false });
    expect(r.api.count('/tracks/1')).toBe(1);
    expect(r.api.count('/tracks/2')).toBe(1);
    expect(r.notices().at(-1)).toBe('Не удалось сыграть «Track 2»: трек удалён.');
  });
  test('a single broken track does not go round', async () => {
    const r = rig();
    r.pb.setRepeat('all');
    r.api.failures['/tracks/1'] = [httpError(404), httpError(404)];
    r.pb.playTracks([track(1)], 1);
    await settle();
    expect(r.api.count('/tracks/1')).toBe(1);
    expect(r.last().playing).toBe(false);
  });
  test('the limit of skips in a row still holds with repeat', async () => {
    const r = rig();
    r.pb.setRepeat('all');
    const many = Array.from({ length: 8 }, (_, i) => track(i + 1));
    for (const t of many) r.api.failures[`/tracks/${t.id}`] = [httpError(404)];
    r.pb.playTracks(many, 1);
    await settle();
    expect(r.notices().at(-1)).toBe(NOTICE_TOO_MANY);
    expect(r.notices().length).toBe(MAX_SKIPS);
  });
});

describe('the sleep timer "until the end of the track"', () => {
  test('repeat one does not start the track again', async () => {
    let hold = false;
    const r = rig({ hold: () => hold });
    r.pb.setRepeat('one');
    await playing(r);
    hold = true;
    const plays = r.eng.count('play');
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.count('play')).toBe(plays);
    expect(r.last()).toMatchObject({ title: 'Track 1', playing: false });
  });
  test('repeat of the list: the next track is only loaded, paused, and not faded in', async () => {
    let hold = false;
    const r = rig({ hold: () => hold, crossfade: 5 });
    r.pb.setRepeat('all');
    await playing(r, [track(1), track(2)]);
    hold = true;
    expect(r.pb.crossfadeLead()).toBe(0);
    r.eng.emit('playing', 200 - (5 + CROSSFADE_LEAD_S) + 1, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(0);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.loads.at(-1)).toMatchObject({ autoplay: false });
    expect(r.last()).toMatchObject({ title: 'Track 2', playing: false });
  });
  test('without repeat, at the end of the list, no similar tracks are started', async () => {
    const r = rig({ account: true, hold: () => true });
    r.api.related = [50];
    await playing(r, [track(1)]);
    r.eng.emit('ended', 200, 200);
    await settle();
    expect(r.api.requests.some((p) => p.includes('/related'))).toBe(false);
    expect(r.last().title).toBe('Track 1');
  });
});

describe('the queue screen', () => {
  test('is told when the queue changes, not on every position report', async () => {
    const r = rig();
    await playing(r);
    const n = r.queues().length;
    expect(r.queues().at(-1)!.upcoming.map((e) => e.track.id)).toEqual([2, 3]);
    for (let i = 2; i < 30; i++) r.eng.emit('playing', i, 200);
    await flush();
    expect(r.queues().length).toBe(n);
    r.pb.setRepeat('all');
    expect(r.queues().at(-1)!.repeat).toBe('all');
  });
  test('Play next, Add to queue, remove, move, clear, and a click on a waiting track', async () => {
    const r = rig();
    await playing(r);
    const ids = () => r.queues().at(-1)!.upcoming.map((e) => e.track.id);
    expect(r.pb.enqueue(track(9), true)).toBe(true);
    expect(r.pb.enqueue(track(8), false)).toBe(true);
    expect(ids()).toEqual([9, 8, 2, 3]);
    expect(r.queues().at(-1)!.upcoming[0].queued).toBe(true);
    const key3 = r.queues().at(-1)!.upcoming[3].key;
    r.pb.moveQueued(3, 0);
    expect(ids()).toEqual([3, 9, 8, 2]);
    r.pb.removeQueued(r.queues().at(-1)!.upcoming[1].key);
    expect(ids()).toEqual([3, 8, 2]);
    r.pb.playQueued(key3);
    expect(r.last().title).toBe('Track 3');
    expect(ids()).toEqual([8, 2]);
    await flush(); r.eng.emit('loading'); r.eng.emit('playing', 1, 200); await flush();
    const loads = r.eng.loads.length, stops = r.eng.count('stop');
    r.pb.playQueued(r.queues().at(-1)!.current!.key);                  // the current track: nothing happens
    await flush();
    expect(r.eng.loads.length).toBe(loads);
    expect(r.eng.count('stop')).toBe(stops);
    r.pb.clearUpcoming();
    expect(ids()).toEqual([]);
    r.pb.append([track(4)]);                                            // the rest of a list still loading is not added
    expect(ids()).toEqual([]);
  });
  test('with nothing playing, enqueue says so (the caller starts the track); stopping empties the screen', async () => {
    const r = rig();
    expect(r.pb.enqueue(track(9), true)).toBe(false);
    await playing(r);
    r.pb.stop();
    expect(r.queues().at(-1)).toEqual(EMPTY_QUEUE);
  });
  test('the same listening is not reported twice when a broken stream is loaded again', async () => {
    const r = rig({ account: true });
    await playing(r);
    expect(r.plays()).toEqual([1]);
    r.eng.emit('failed', 50, 200, { message: 'net', permanent: false });
    await flush();
    r.eng.emit('loading');
    r.eng.emit('playing', 50, 200);
    await flush();
    expect(r.eng.loads.length).toBe(2);
    expect(r.plays()).toEqual([1]);
  });
});

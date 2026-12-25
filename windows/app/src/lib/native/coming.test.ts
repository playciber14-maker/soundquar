// The seconds between "start the next track" and its first sound (0.14.0): the old track is heard, so it is shown and every button is about it.
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import type { FlowSignal } from '../flow';
import type { SiteState } from '../player';
import { makeBackends } from './backends';
import { COMING_GRACE_S, CROSSFADE_LEAD_S, NativePlayback, STALE_AFTER_MS, type QueueSnapshot } from './playback';
import { FakeApi, FakeEngine, track } from './testkit';

const flush = async () => { for (let i = 0; i < 30; i++) await Promise.resolve(); };
type Msg = Partial<SiteState> & { flow?: FlowSignal; queue?: QueueSnapshot; coming?: { artwork: string; url: string }; notice?: string };

function rig(o: { seconds?: number; hold?: () => boolean; n?: number } = {}) {
  const eng = new FakeEngine(), api = new FakeApi(), msgs: Msg[] = [], clock = { t: 1_000_000 }, seconds = o.seconds ?? 5;
  const pb = new NativePlayback({
    api, engine: eng, emit: (m) => msgs.push(m as Msg), now: () => clock.t, sleep: async () => undefined, random: () => 0.5,
    crossfade: () => seconds, stopAtEnd: o.hold, account: makeBackends(api),
  });
  const list = Array.from({ length: o.n ?? 4 }, (_, i) => track(i + 1));
  const last = () => msgs.filter((m) => typeof m.title === 'string').at(-1) as SiteState;
  const flows = () => msgs.flatMap((m) => (m.flow ? [m.flow] : []));
  const queue = () => msgs.filter((m) => m.queue).at(-1)!.queue!;
  /** Time passes for the clock and for the timers. */
  const pass = async (s: number) => { for (let i = 0; i < Math.round(s * 4); i++) { clock.t += 250; vi.advanceTimersByTime(250); await flush(); } };
  return { pb, eng, api, msgs, clock, seconds, list, last, flows, queue, pass };
}
type Rig = ReturnType<typeof rig>;

/** Track 1 is at its end (200 s long), track 2 is on its way and the engine has begun with it. */
async function waiting(o: Parameters<typeof rig>[0] = {}): Promise<Rig> {
  const r = rig(o);
  r.pb.playTracks(r.list, 1);
  await flush();
  r.eng.emit('loading');
  r.eng.emit('playing', 10, 200);
  await flush();
  r.eng.emit('playing', 200 - r.seconds - CROSSFADE_LEAD_S, 200);
  await flush();
  expect(r.eng.crossfades).toHaveLength(1);
  r.eng.emit('loading', 0, 0);
  await flush();
  return r;
}

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

describe('until the next track is heard', () => {
  test('the old one stays, goes on by the clock, and so does the queue; the first sound changes everything at once', async () => {
    const r = await waiting();
    r.eng.emit('buffering', 0, 190);
    await r.pass(3);
    r.pb.republish();
    expect(r.last()).toMatchObject({ title: 'Track 1', playing: true });
    expect(r.last().position).toBeCloseTo(194, 1);
    expect(r.queue().current?.track.id).toBe(1);
    r.msgs.length = 0;
    r.eng.emit('playing', 0, 190);
    expect(r.msgs[0].flow).toEqual({ kind: 'began', seconds: 5, tail: 5 });          // before anything on the screen changes
    expect(r.msgs[1].flow).toEqual({ kind: 'at', elapsed: 0, running: true });
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 0, duration: 190, playing: true });
    expect(r.queue().current?.track.id).toBe(2);
    expect(r.queue().upcoming.map((e) => e.track.id)).toEqual([3, 4]);
  });

  test('a late first sound: the old one is heard only as long as it lasts', async () => {
    const r = await waiting();
    await r.pass(7);
    r.eng.emit('playing', 0, 190);
    const b = r.flows().at(-2) as { tail: number };
    expect(b.tail).toBeCloseTo(2, 1);
  });

  test('later than the end of the old one: the next one is shown while it loads, with a short wave, and plays when it can', async () => {
    const r = await waiting();
    await r.pass(9 + COMING_GRACE_S - 0.5);
    expect(r.last().title).toBe('Track 1');
    r.pb.republish();
    expect(r.last().position).toBe(200);
    await r.pass(1);
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 0, playing: true });
    expect(r.flows()).toEqual([{ kind: 'began', seconds: 0, tail: 0 }]);
    expect(r.queue().current?.track.id).toBe(2);
    r.eng.emit('playing', 1, 190);
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 1 });
    expect(r.flows()).toHaveLength(1);
    expect(r.eng.loads).toHaveLength(1);                           // nothing was loaded anew
  });

  test('that never comes: after the usual time it is started again', async () => {
    const r = await waiting();
    await r.pass(9 + COMING_GRACE_S + 31);
    expect(r.eng.loads.at(-1)?.url).toContain('/2/playlist.m3u8');
  });

  test('the heart is the old one\'s; the new one brings its own', async () => {
    const r = rig();
    r.api.liked = [2];
    r.pb.playTracks(r.list, 1);
    await flush();
    r.eng.emit('loading');
    r.eng.emit('playing', 10, 200);
    await flush();
    r.eng.emit('playing', 191, 200);
    await flush();
    r.eng.emit('loading', 0, 0);
    r.pb.toggleLike();
    await flush();
    expect(r.api.writes.filter((w) => w.kind === 'like')).toEqual([expect.objectContaining({ on: true, trackId: 1 })]);
    expect(r.last()).toMatchObject({ title: 'Track 1', liked: true });
    r.msgs.length = 0;
    r.eng.emit('playing', 0, 190);
    expect(r.msgs.find((m) => m.title === 'Track 2')).toMatchObject({ liked: true });        // from its first appearance
  });

  test('pause holds the old one where it is, play goes on, and the first sound comes later', async () => {
    const r = await waiting();
    await r.pass(1);
    r.pb.command('pause');
    expect(r.last()).toMatchObject({ title: 'Track 1', playing: false });
    expect(r.last().position).toBeCloseTo(192, 1);
    r.eng.emit('paused', 0, 190);
    await r.pass(60);
    expect(r.last()).toMatchObject({ title: 'Track 1', playing: false });
    expect(r.last().position).toBeCloseTo(192, 1);
    r.pb.command('play');
    expect(r.eng.calls.at(-1)).toBe('play');                       // the engine plays both on
    await r.pass(1);
    expect(r.eng.count('stay')).toBe(0);
    r.eng.emit('playing', 0, 190);
    expect(r.last()).toMatchObject({ title: 'Track 2', playing: true });
  });

  test('a pause so long that the address may be dead: the old track is loaded anew at its place', async () => {
    const r = await waiting();
    r.pb.command('pause');
    r.clock.t += STALE_AFTER_MS + 1;
    r.pb.command('play');
    await flush();
    expect(r.eng.loads.at(-1)).toMatchObject({ startAt: 191, autoplay: true });
    expect(r.eng.loads.at(-1)?.url).toContain('/1/playlist.m3u8');
    expect(r.last().title).toBe('Track 1');
  });

  test('a pause in the very moment of the first sound: the new track is shown, paused, its wave stands', async () => {
    const r = await waiting();
    r.pb.command('pause');
    r.eng.emit('playing', 0, 190);
    expect(r.last()).toMatchObject({ title: 'Track 2', playing: false });
    expect(r.flows().at(-1)).toEqual({ kind: 'at', elapsed: 0, running: false });
  });

  test('a seek is the old one\'s: the next one is called off and started again when it is time', async () => {
    const r = await waiting();
    r.pb.seekFraction(0.5);
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 100 });
    r.eng.emit('buffering', 0, 190);                               // the next one's last words
    await flush();
    r.eng.emit('loading', 0, 190);
    expect(r.eng.calls.slice(-2)).toEqual(['stay', 'seek']);
    expect(r.eng.seeks).toEqual([100]);
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 100 });
    r.eng.emit('playing', 101, 200);
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 101 });
    r.eng.emit('playing', 191, 200);
    await flush();
    expect(r.eng.crossfades).toHaveLength(2);
    expect(r.eng.crossfades[1].url).toBe(r.eng.crossfades[0].url);        // its address was kept
    expect(r.eng.loads).toHaveLength(1);
  });

  test('"previous" starts the old one again', async () => {
    const r = await waiting();
    r.pb.command('previous');
    await flush();
    expect(r.eng.seeks).toEqual([0]);
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 0 });
  });

  test('a seek that comes too late (the engine has just made the first sound): the new track is shown and is not moved', async () => {
    const r = await waiting();
    r.eng.stays = false;
    r.pb.seekFraction(0.5);
    r.eng.emit('playing', 0, 190);                                 // before the engine's answer
    await flush();
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 0 });
    expect(r.eng.seeks).toEqual([]);
    const q = await waiting();
    q.eng.stays = false;
    q.pb.seekFraction(0.5);
    await flush();
    q.eng.emit('playing', 0, 190);                                 // after it
    expect(q.last()).toMatchObject({ title: 'Track 2', position: 0 });
    expect(q.eng.seeks).toEqual([]);
  });

  test('the old one ended while the next one was being called off: the end is not lost', async () => {
    const r = await waiting();
    r.pb.seekFraction(0.5);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.last().title).toBe('Track 2');
    expect(r.eng.loads.at(-1)?.url).toContain('/2/playlist.m3u8');
  });

  test('"next" shows the track that was on its way, with the address that is ready', async () => {
    const r = await waiting();
    const asked = r.api.count('/tracks/2');
    r.pb.command('next');
    await flush();
    expect(r.last()).toMatchObject({ title: 'Track 2', position: 0 });
    expect(r.eng.loads.at(-1)?.url).toContain('/2/playlist.m3u8');
    expect(r.api.count('/tracks/2')).toBe(asked);
    expect(r.flows()).toEqual([{ kind: 'began', seconds: 0, tail: 0 }]);
    expect(r.queue().current?.track.id).toBe(2);
  });

  test.each<[string, (r: Rig) => void]>([
    ['another track next', (r) => r.pb.enqueue(track(9), true)],
    ['the next one removed', (r) => r.pb.removeQueued(r.queue().upcoming[0].key)],
    ['the order changed', (r) => r.pb.moveQueued(0, 2)],
    ['the rest cleared', (r) => r.pb.clearUpcoming()],
    ['repeat of one track', (r) => r.pb.setRepeat('one')],
  ])('%s: the one on its way is called off, the old one plays on', async (_n, act) => {
    const r = await waiting();
    act(r);
    await flush();
    expect(r.eng.count('stay')).toBe(1);
    r.eng.emit('playing', 192, 200);
    expect(r.last()).toMatchObject({ title: 'Track 1', position: 192 });
    expect(r.flows()).toEqual([]);
    expect(r.queue().current?.track.id).toBe(1);
  });

  test('a change of the queue that leaves the next one alone changes nothing', async () => {
    const r = await waiting();
    r.pb.append([track(9)]);
    r.pb.moveQueued(1, 2);
    r.pb.removeQueued(r.queue().upcoming.at(-1)!.key);
    r.pb.setRepeat('all');
    await flush();
    expect(r.eng.count('stay')).toBe(0);
    r.eng.emit('playing', 0, 190);
    expect(r.last().title).toBe('Track 2');
  });

  test('the sleep timer is set to the end of this track: the next one is called off', async () => {
    let hold = false;
    const r = await waiting({ hold: () => hold });
    hold = true;
    await r.pass(0.5);
    expect(r.eng.count('stay')).toBe(1);
    r.eng.emit('ended', 200, 200);
    await flush();
    expect(r.eng.loads.at(-1)).toMatchObject({ autoplay: false });
  });

  test('a list started meanwhile, or the player stopped: the first sound of the old plan changes nothing', async () => {
    const r = await waiting();
    r.pb.playTracks([track(7), track(8)], 7);
    r.eng.emit('playing', 0, 190);
    await flush();
    expect(r.last().title).toBe('Track 7');
    const q = await waiting();
    q.pb.stop();
    q.msgs.length = 0;
    q.eng.emit('playing', 0, 190);
    await q.pass(20);
    expect(q.msgs).toEqual([]);
  });

  test('the next track is announced early, so that its pictures are ready', async () => {
    const r = rig();
    r.pb.playTracks(r.list, 1);
    await flush();
    r.eng.emit('loading');
    r.eng.emit('playing', 1, 200);
    expect(r.msgs.find((m) => m.coming)?.coming).toEqual({ artwork: r.list[1].artworkUrl, url: r.list[1].permalinkUrl });
  });
});

describe('the picture of the transition goes with the sound', () => {
  async function mixing(o: Parameters<typeof rig>[0] = {}) {
    const r = await waiting(o);
    r.eng.emit('playing', 0, 190);
    r.msgs.length = 0;
    return r;
  }

  test('every report says how far it is, until it is over', async () => {
    const r = await mixing();
    for (const p of [0.5, 1, 4.9, 5.4, 6]) r.eng.emit('playing', p, 190);
    expect(r.flows()).toEqual([0.5, 1, 4.9, 5.4].map((elapsed) => ({ kind: 'at', elapsed, running: true })));
  });

  test('a slow network and a pause stop it, a seek and "next" cut it short', async () => {
    const r = await mixing();
    r.eng.emit('buffering', 1, 190);
    expect(r.flows().at(-1)).toEqual({ kind: 'at', elapsed: 1, running: false });
    r.eng.emit('playing', 1, 190);
    r.pb.command('pause');
    expect(r.flows().at(-1)).toEqual({ kind: 'hold' });
    r.pb.command('play');
    r.eng.emit('playing', 1.2, 190);
    r.pb.seekFraction(0.5);
    expect(r.flows().at(-1)).toEqual({ kind: 'ended' });
    r.eng.emit('playing', 95, 190);
    expect(r.flows().at(-1)).toEqual({ kind: 'ended' });           // nothing more about a wave that is over
    const q = await mixing();
    q.pb.command('next');
    expect(q.flows()).toEqual([{ kind: 'began', seconds: 0, tail: 0 }]);
  });

  test('the first track, the same track again and a reload after a break move nothing', async () => {
    const r = rig({ seconds: 0, n: 1 });
    r.pb.playTracks(r.list, 1);
    await flush();
    r.eng.emit('loading');
    r.eng.emit('playing', 20, 200);
    r.eng.emit('failed', 20, 200, { message: 'http 500', permanent: false });
    await flush();
    r.eng.emit('loading');
    r.eng.emit('playing', 20, 200);
    r.pb.setRepeat('one');
    r.eng.emit('ended', 200, 200);
    r.eng.emit('playing', 0, 200);
    expect(r.flows()).toEqual([]);
  });

  test('two transitions in a row: the second one is as whole as the first', async () => {
    const r = await mixing();
    r.eng.emit('playing', 6, 190);
    await flush();
    r.eng.emit('playing', 190 - 9, 190);
    await flush();
    expect(r.eng.crossfades).toHaveLength(2);
    r.eng.emit('loading', 0, 0);
    r.msgs.length = 0;
    r.eng.emit('playing', 0.1, 180);
    expect(r.flows()).toEqual([{ kind: 'began', seconds: 5, tail: 5 }, { kind: 'at', elapsed: 0.1, running: true }]);
    expect(r.last().title).toBe('Track 3');
  });
});

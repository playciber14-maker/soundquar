// The sleep timer's "until the end of the track" with a smooth transition: the own player says when the next track will start.
import { afterEach, beforeEach, expect, test, vi } from 'vitest';
import { CROSSFADE_LEAD_S, NativePlayback } from './playback';
import { FakeApi, FakeEngine, track } from './testkit';

const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };

function rig(seconds: number) {
  const eng = new FakeEngine();
  const pb = new NativePlayback({
    api: new FakeApi(), engine: eng, emit: () => undefined, now: () => 1_000_000, sleep: async () => undefined, random: () => 0.5,
    crossfade: () => seconds,
  });
  return { pb, eng };
}
async function start(r: ReturnType<typeof rig>, list = [track(1), track(2)]) {
  r.pb.playTracks(list, list[0].id);
  await flush();
  r.eng.emit('loading');
  r.eng.emit('playing', 10, 200);
  await flush();
}

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

test('with a transition and a next track: the next one starts transition + lead seconds before the end', async () => {
  const r = rig(5);
  await start(r);
  expect(r.pb.crossfadeLead()).toBe(5 + CROSSFADE_LEAD_S);
});
test('no transition, or nothing after this track: the track simply ends', async () => {
  const off = rig(0);
  await start(off);
  expect(off.pb.crossfadeLead()).toBe(0);
  const last = rig(5);
  await start(last, [track(1)]);
  expect(last.pb.crossfadeLead()).toBe(0);
});
test('a pause just before that point comes before the transition', async () => {
  const r = rig(5);
  await start(r);
  r.eng.emit('playing', 200 - r.pb.crossfadeLead() - 0.4, 200);
  await flush();
  r.pb.command('pause');
  r.eng.emit('playing', 200 - r.pb.crossfadeLead() + 1, 200);
  await flush();
  expect(r.eng.crossfades).toHaveLength(0);
});

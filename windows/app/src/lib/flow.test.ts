import { describe, expect, test } from 'vitest';
import { FLOW_HURRY, FLOW_SHORT, NO_FLOW, TrackFlow, elapsedAt, flowProgress, isFlowSignal } from './flow';

function rig() {
  const c = { t: 1000 }, f = new TrackFlow(() => c.t);
  let told = 0;
  f.subscribeFlow(() => { told++; });
  return { c, f, p: () => flowProgress(f.getFlow(), c.t), told: () => told };
}

describe('the clock of a change of track', () => {
  test('without mixing the wave is short and goes by itself', () => {
    const r = rig();
    expect(r.p()).toBe(1);
    r.f.take({ kind: 'began', seconds: 0, tail: 0 });
    expect(r.f.getFlow().wave).toEqual({ id: 1, seconds: FLOW_SHORT, tail: 0, mixing: false });
    r.c.t += FLOW_SHORT * 500;
    expect(r.p()).toBeCloseTo(0.5, 5);
    r.f.take({ kind: 'at', elapsed: 0, running: false });
    r.f.take({ kind: 'hold' });
    r.f.take({ kind: 'ended' });
    r.c.t += FLOW_SHORT * 500;
    expect(r.p()).toBeCloseTo(1, 5);
  });

  test('a mixed one stands until the new track moves, then goes exactly as long as the mixing', () => {
    const r = rig();
    r.f.take({ kind: 'began', seconds: 5, tail: 4 });
    r.c.t += 700;
    expect(r.p()).toBe(0);
    r.f.take({ kind: 'at', elapsed: 0, running: true });
    r.c.t += 2500;
    expect(r.p()).toBeCloseTo(0.5, 5);
    r.c.t += 2500;
    expect(r.p()).toBe(1);
  });

  test('a report that agrees changes nothing, one that does not sets the wave right', () => {
    const r = rig();
    r.f.take({ kind: 'began', seconds: 5, tail: 5 });
    r.f.take({ kind: 'at', elapsed: 0, running: true });
    const n = r.told();
    r.c.t += 500;
    r.f.take({ kind: 'at', elapsed: 0.45, running: true });
    expect(r.told()).toBe(n);
    r.c.t += 500;
    r.f.take({ kind: 'at', elapsed: 0.6, running: true });
    expect(r.told()).toBe(n + 1);
    expect(r.p()).toBeCloseTo(0.6 / 5, 5);
  });

  test('a pause and a slow network stop it, and it goes on from there', () => {
    const r = rig();
    r.f.take({ kind: 'began', seconds: 4, tail: 4 });
    r.f.take({ kind: 'at', elapsed: 0, running: true });
    r.c.t += 1000;
    r.f.take({ kind: 'hold' });
    r.c.t += 60_000;
    expect(r.p()).toBeCloseTo(0.25, 5);
    r.f.take({ kind: 'at', elapsed: 1, running: false });
    expect(r.p()).toBeCloseTo(0.25, 5);
    r.f.take({ kind: 'at', elapsed: 1, running: true });
    r.c.t += 1000;
    expect(r.p()).toBeCloseTo(0.5, 5);
  });

  test('cut short: what is left goes by quickly and later reports do not pull it back', () => {
    const r = rig();
    r.f.take({ kind: 'began', seconds: 12, tail: 12 });
    r.f.take({ kind: 'at', elapsed: 0, running: true });
    r.c.t += 2000;
    r.f.take({ kind: 'ended' });
    r.f.take({ kind: 'at', elapsed: 0.1, running: false });
    r.c.t += FLOW_HURRY * 1000;
    expect(r.p()).toBeCloseTo(1, 5);
  });

  test('two in a row: the second one has its own number and starts from nothing', () => {
    const r = rig();
    r.f.take({ kind: 'began', seconds: 5, tail: 5 });
    r.f.take({ kind: 'at', elapsed: 0, running: true });
    r.c.t += 2000;
    r.f.take({ kind: 'began', seconds: 0, tail: 0 });
    expect(r.f.getFlow().wave?.id).toBe(2);
    expect(r.p()).toBe(0);
  });

  test('only what the player may say is a signal; a clock never runs backwards', () => {
    for (const x of [{ kind: 'hold' }, { kind: 'ended' }, { kind: 'began', seconds: 5, tail: 0 }, { kind: 'at', elapsed: 1, running: true }]) expect(isFlowSignal(x)).toBe(true);
    for (const x of [null, 5, {}, { kind: 'began', seconds: NaN, tail: 0 }, { kind: 'began', seconds: 5 }, { kind: 'at', elapsed: -1, running: true }, { kind: 'at', elapsed: 1 }, { kind: 'x' }]) expect(isFlowSignal(x)).toBe(false);
    expect(elapsedAt({ elapsed: 2, at: 5000, rate: 1 }, 4000)).toBe(2);
    expect(NO_FLOW.wave).toBeNull();
  });
});

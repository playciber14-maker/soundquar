import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { FLOW_HURRY, FLOW_SHORT, TrackFlow } from '../../lib/flow';
import { PRESETS, type PresetId } from '../../lib/design';
import { edgeAlpha, edgePlace, lookOf } from './edge';
import { oldProgress } from './BarsWave';
import { FLOW_PATIENCE, freshWave, runFlow } from './run';

let flow: TrackFlow, frames: (() => void)[];
/** `n` frames, 16 ms each. */
const go = (n: number) => { for (let i = 0; i < n; i++) { vi.advanceTimersByTime(16); const f = frames; frames = []; f.forEach((x) => x()); } };
beforeEach(() => {
  vi.useFakeTimers(); vi.setSystemTime(1_000_000); flow = new TrackFlow(); frames = [];
  vi.stubGlobal('requestAnimationFrame', (f: () => void) => frames.push(f)); vi.stubGlobal('cancelAnimationFrame', () => { frames = []; });
});
afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); });
const mix = (seconds: number) => { flow.take({ kind: 'began', seconds, tail: seconds }); return flow.getFlow().wave!; };
const start = (wave = flow.getFlow().wave!, motion: 'wave' | 'fade' = 'wave') => { const seen: number[] = []; let done = 0; const run = runFlow({ flow, wave, motion, draw: (p) => seen.push(p), done: () => { done++; } }); return { seen, run, done: () => done }; };

describe('one wave in one view', () => {
  test('stands until the new track is heard, then goes with it to the end', () => {
    mix(4); const r = start();
    go(60); expect(r.seen).toEqual([0]);                       // nothing is drawn while it stands
    flow.take({ kind: 'at', elapsed: 0, running: true }); go(125);
    expect(r.seen.at(-1)).toBeCloseTo(0.5, 1);
    go(130); expect(r.done()).toBe(1);
  });
  test('a pause stops it and the frames; a seek ends it soon', () => {
    mix(8); const r = start(); flow.take({ kind: 'at', elapsed: 0, running: true }); go(60);
    flow.take({ kind: 'hold' }); go(2);
    const n = r.seen.length, at = r.seen.at(-1)!;
    go(100); expect(r.seen.length).toBe(n); expect(frames).toEqual([]);
    flow.take({ kind: 'at', elapsed: at * 8, running: true }); go(10); expect(r.seen.at(-1)!).toBeGreaterThan(at);
    flow.take({ kind: 'ended' }); go(Math.ceil((FLOW_HURRY * 1000) / 16) + 2); expect(r.done()).toBe(1);
  });
  test('a plain change, or a view that is late, has a short one of its own', () => {
    flow.take({ kind: 'began', seconds: 0, tail: 0 }); vi.advanceTimersByTime(900);           // the picture took a while
    const a = start(); expect(a.run.seconds).toBe(FLOW_SHORT); expect(a.seen).toEqual([0]);
    mix(2); flow.take({ kind: 'at', elapsed: 1.9, running: true });
    expect(start().run.seconds).toBe(FLOW_SHORT); expect(start(undefined, 'fade').run.seconds).toBe(FLOW_HURRY);
  });
  test('after stop nothing comes any more; another wave does not move this one', () => {
    const w = mix(4), r = start(w); flow.take({ kind: 'at', elapsed: 0, running: true }); go(5);
    const n = r.seen.length; mix(6); expect(r.seen.length).toBe(n);
    r.run.stop(); go(20); expect(r.done()).toBe(0); expect(r.seen.length).toBe(n);
  });
  test('a view draws a wave once, and none that is long over', () => {
    expect(freshWave(flow, 0)).toBe(null);
    const w = mix(3); expect(freshWave(flow, 0)).toBe(w); expect(freshWave(flow, w.id)).toBe(null);
    flow.take({ kind: 'at', elapsed: 0, running: true }); vi.advanceTimersByTime(3100); expect(freshWave(flow, 0)).toBe(null);
    flow.take({ kind: 'began', seconds: 0, tail: 0 }); expect(freshWave(flow, w.id)).not.toBe(null);
    vi.advanceTimersByTime(FLOW_PATIENCE + 1); expect(freshWave(flow, w.id)).toBe(null);
  });
});

describe('its edge', () => {
  test('starts and ends out of sight', () => {
    const half = 24, e = { w: 100, pad: 35 };
    expect(edgeAlpha(0, edgePlace(e, 0), half)).toBe(0); expect(edgeAlpha(100, edgePlace(e, 1), half)).toBe(1);
    expect(edgeAlpha(50, edgePlace(e, 0.5), half)).toBeCloseTo(0.55);
  });
  test('every look has its own', () => {
    expect((Object.keys(PRESETS) as PresetId[]).map(lookOf).sort()).toEqual(['film', 'gloss', 'glitch', 'pixel', 'smoke', 'soft', 'soft', 'soft', 'soft'].sort());
  });
  test('the old played part runs to its end while it is heard', () => {
    expect(oldProgress(0.9, 4, 2)).toBeCloseTo(0.95); expect(oldProgress(0.9, 4, 9)).toBe(1); expect(oldProgress(0.3, 0, 9)).toBe(0.3);
  });
});

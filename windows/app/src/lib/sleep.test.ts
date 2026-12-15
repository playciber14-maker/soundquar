// The same cases as the Mac self-test (Data/SelfTest.swift sleepLogicCheck), with an invented clock.
import { afterEach, describe, expect, test, vi } from 'vitest';
import { SLEEP_MINUTES, SleepLogic, SleepTimer, sleepCurve, sleepLabel, type SleepEffect, type SleepPlayback } from './sleep';

const T0 = 1_000_000;
const at = (s: number) => T0 + s * 1000;
function play(id: string, pos: number, o: { dur?: number; playing?: boolean; at: number; starting?: boolean }): SleepPlayback {
  return { id, position: pos, duration: o.dur ?? 200, playing: o.playing ?? true, starting: o.starting ?? false, reportedAt: at(o.at) };
}
const p = (pos: number, s: number, playing = true) => play('a', pos, { at: s, playing });
const gain = (g: number): SleepEffect => ({ kind: 'gain', gain: g });
const PAUSE: SleepEffect = { kind: 'pause' };
const near = (a: number, b: number) => Math.abs(a - b) < 0.0001;

describe('curve and text', () => {
  test('fade curve', () => {
    expect([sleepCurve(20, 20), sleepCurve(10, 20), sleepCurve(0, 20), sleepCurve(99, 20)]).toEqual([1, 0.25, 0, 1]);
  });
  test('time left as text', () => {
    expect([2700, 2461, 61, 60, 45, 44.2, 1, 0].map(sleepLabel)).toEqual(['45 м', '42 м', '2 м', '1:00', '0:45', '0:45', '0:01', '0:00']);
  });
});

describe('minutes', () => {
  test.each(SLEEP_MINUTES)('%i min: full volume, then a fade to a pause, the volume back once the pause is confirmed', (m) => {
    const l = new SleepLogic(), end = m * 60;
    expect(l.start({ kind: 'minutes', minutes: m }, T0, p(0, 0))).toEqual([]);
    expect(l.active).toBe(true);
    expect(l.step(at(end - 21), p(5, end - 21))).toEqual([]);
    expect(l.gain).toBe(1);
    expect(l.step(at(end - 10), p(5, end - 10))).toEqual([gain(0.25)]);
    expect(l.step(at(end), p(5, end))).toEqual([gain(0), PAUSE]);
    expect(l.step(at(end + 1), p(5, end, false))).toEqual([]);
    expect(l.gain).toBe(0);
    expect(l.step(at(end + 2.1), p(5, end, false))).toEqual([gain(1), { kind: 'finished' }]);
    expect(l.active).toBe(false);
  });
  test('the fade only goes down', () => {
    const l = new SleepLogic();
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    let prev = 1, ok = true;
    for (let k = 870; k <= 900; k += 0.25) { l.step(at(k), p(3, k)); if (l.gain > prev) ok = false; prev = l.gain; }
    expect(ok).toBe(true);
    expect(prev).toBe(0);
  });
  test('past the end after the computer slept: pauses at once', () => {
    const l = new SleepLogic();
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    expect(l.step(at(9000), p(5, 9000))).toEqual([gain(0), PAUSE]);
  });
  test('cancel during the fade brings the volume back; a new choice starts over', () => {
    const l = new SleepLogic();
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    l.step(at(890), p(5, 890));
    expect(l.cancel()).toEqual([gain(1)]);
    expect(l.active).toBe(false);
    expect(l.mode).toBe(null);
    expect(l.step(at(2000), p(5, 2000))).toEqual([]);
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    l.step(at(890), p(5, 890));
    expect(l.start({ kind: 'minutes', minutes: 30 }, at(891), p(5, 891))).toEqual([gain(1)]);
    expect(l.remaining).toBe(1800);
  });
  test('a failed pause is tried again in silence, the person is told once', () => {
    const l = new SleepLogic();
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    const log: SleepEffect[] = [];
    for (let k = 900; k <= 940; k += 0.5) log.push(...l.step(at(k), p(5, k)));
    expect(log.filter((e) => e.kind === 'stuck').length).toBe(1);
    expect(log.filter((e) => e.kind === 'pause').length).toBeGreaterThanOrEqual(5);
    expect(l.gain).toBe(0);
    expect(l.active).toBe(true);
    l.step(at(951), p(5, 951, false));
    expect(l.active).toBe(false);
    expect(l.gain).toBe(1);
  });
  test('Play while it runs does nothing; Play while it is finishing gives the sound back', () => {
    const l = new SleepLogic();
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    expect(l.userPlays()).toEqual([]);
    expect(l.active).toBe(true);
    l.step(at(900), p(5, 900));
    expect(l.userPlays()).toEqual([gain(1)]);
    expect(l.active).toBe(false);
  });
  test('a track still starting is paused too', () => {
    const l = new SleepLogic();
    l.start({ kind: 'minutes', minutes: 15 }, T0, p(0, 0));
    l.step(at(900), p(5, 900));
    expect(l.step(at(903), play('a', 5, { at: 900, playing: false, starting: true }))).toEqual([PAUSE]);
    expect(l.gain).toBe(0);
  });
});

describe('until the end of the track', () => {
  const eot = { kind: 'endOfTrack' } as const;
  test('counts the rest, fades, follows seeks, pauses before the next track', () => {
    const l = new SleepLogic();
    l.start(eot, T0, p(100, 0));
    expect(l.remaining).toBe(100);
    expect(l.gain).toBe(1);
    expect(l.step(at(90), p(190, 90))).toEqual([gain(0.25)]);
    l.step(at(91), p(190, 90));
    expect(near(l.gain, 0.2025)).toBe(true);                       // goes on between two reports
    expect(l.step(at(95), p(50, 95))).toEqual([gain(1)]);          // a seek back brings the sound back
    expect(l.remaining).toBe(150);
    l.step(at(235), p(190, 235));
    expect(near(l.gain, 0.25)).toBe(true);
    expect(l.step(at(244.8), p(199.7, 244.8))).toEqual([gain(0), PAUSE]);
  });
  test('stands still while paused', () => {
    const l = new SleepLogic();
    l.start(eot, T0, p(100, 0));
    expect(l.step(at(5000), p(100, 0, false))).toEqual([]);
    expect(l.remaining).toBe(100);
  });
  test('the next track that began by itself during the fade is stopped at once', () => {
    const l = new SleepLogic();
    l.start(eot, T0, p(100, 0));
    l.step(at(98), p(198, 98));
    expect(l.step(at(100), play('b', 0, { at: 100 }))).toEqual([gain(0), PAUSE]);
  });
  test('a skip by the person, early or during the fade: the new track counts', () => {
    const l = new SleepLogic();
    l.start(eot, T0, p(100, 0));
    l.userChangesTrack(at(1), 5);
    expect(l.step(at(2), play('b', 0, { dur: 300, at: 2 }))).toEqual([]);
    expect(l.remaining).toBe(300);
    l.step(at(292), play('b', 290, { dur: 300, at: 292 }));
    l.userChangesTrack(at(292), 5);
    expect(l.step(at(293), play('c', 0, { dur: 100, at: 293 }))).toEqual([gain(1)]);
    expect(l.active).toBe(true);
  });
  test('less than 20 s left, at the start or after a seek: no sudden drop', () => {
    const l = new SleepLogic();
    expect(l.start(eot, T0, p(190, 0))).toEqual([]);
    l.step(at(5), p(195, 5));
    expect(near(l.gain, 0.25)).toBe(true);
    const k = new SleepLogic();
    k.start(eot, T0, p(100, 0));
    expect(k.step(at(1), p(192, 1))).toEqual([]);
    expect(k.gain).toBe(1);
  });
  test('waits for the length of a new track', () => {
    const l = new SleepLogic();
    l.start(eot, T0, p(100, 0));
    l.userChangesTrack(T0, 5);
    expect(l.step(at(1), play('b', 0, { dur: 0, at: 1 }))).toEqual([]);
    expect(l.active).toBe(true);
    expect(l.remaining).toBe(null);
  });
});

describe('SleepTimer', () => {
  afterEach(() => vi.useRealTimers());
  test('ticks only while on, publishes a short text, refuses "end of track" without a length', () => {
    vi.useFakeTimers();
    vi.setSystemTime(T0);
    let pb: SleepPlayback = p(0, 0);
    const done: SleepEffect[] = [];
    const t = new SleepTimer({ playback: () => ({ ...pb, reportedAt: Date.now() }), perform: (e) => done.push(e) });
    let redraws = 0;
    t.subscribe(() => redraws++);
    pb = { ...pb, id: '', duration: 0 };
    t.start({ kind: 'endOfTrack' });
    expect(t.getView().mode).toBe(null);
    expect(vi.getTimerCount()).toBe(0);
    pb = p(0, 0);
    t.start({ kind: 'minutes', minutes: 15 });
    expect(t.getView()).toEqual({ mode: { kind: 'minutes', minutes: 15 }, label: '15 м' });
    expect(vi.getTimerCount()).toBe(1);
    const before = redraws;
    vi.advanceTimersByTime(30_000);                              // 120 ticks, the text stays "15 м"
    expect(redraws).toBe(before);
    vi.advanceTimersByTime(15 * 60_000);
    expect(done).toContainEqual(PAUSE);
    pb = { ...pb, playing: false };
    vi.advanceTimersByTime(3000);
    expect(done.at(-1)).toEqual({ kind: 'finished' });
    expect(t.getView()).toEqual({ mode: null, label: null });
    expect(vi.getTimerCount()).toBe(0);
    t.dispose();
  });
});

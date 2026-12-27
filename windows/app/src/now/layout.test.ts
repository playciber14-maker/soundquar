import { describe, expect, it } from 'vitest';
import { FramePace, TapeClock, TapeMap, TapeWords, loudness, planOf, rollEase, rowsOf } from './layout';

describe('time', () => {
  it('goes on between two reports and stops without news', () => {
    const c = new TapeClock();
    c.restart(10, true, 100); c.report(10, true, 100);
    expect(c.value(100.4)).toBeCloseTo(10.4); expect(c.value(100.9)).toBeCloseTo(10.9); expect(c.value(103)).toBeCloseTo(10.9);
  });
  it('is not shaken by reports a little off: never back, never more than a tenth of a second away', () => {
    const k = new TapeClock();
    let last = 0, back = 0, off = 0;
    k.restart(0, true, 0); k.report(0, true, 0);
    for (let i = 1; i <= 600; i++) {
      const now = i / 60;
      if (i % 30 === 0 && k.report(now + 0.08 * Math.sin(i * 1.7), true, now)) back = 9;
      const v = k.value(now);
      back = Math.max(back, last - v); off = Math.max(off, Math.abs(v - now)); last = v;
    }
    expect(back).toBeLessThanOrEqual(0.0005); expect(off).toBeLessThan(0.1);
  });
  it('a far report is a jump, then it waits for the sound; a chosen second stands though the player still tells the old one', () => {
    const c = new TapeClock();
    c.restart(10, true, 100); c.report(10, true, 100);
    expect(c.report(40, true, 101)).toBe(true); expect(c.value(101)).toBeCloseTo(40); expect(c.value(101.3)).toBeCloseTo(40.3); expect(c.value(102)).toBeCloseTo(40.35);
    c.hold(60, 102); expect(c.value(102.2)).toBe(60);
    expect(c.report(40.6, true, 102.2)).toBe(false); expect(c.value(102.3)).toBe(60);
    expect(c.report(60, true, 102.4)).toBe(false); expect(c.value(102.5)).toBeCloseTo(60.1);
    c.report(60.5, false, 102.9); expect(c.value(110)).toBeCloseTo(60.5, 2);
  });
});

/** Every letter as wide as 0.55 of its height. */
const measure = (font: number) => (s: string) => [...s].length * font * 0.55;
const dense = [[4, 'one'], [5, 'two'], [5.3, 'three is a little longer than the others, so it takes two rows of the tape'], [5.9, 'four'], [6.1, 'five'], [30, 'six'], [33, 'seven']].map(([t, text]) => ({ t: t as number, text: text as string }));
const words = new TapeWords(dense, 25, 400, 60, measure(25));

describe('the tape', () => {
  it.each([0, 0.3, 1])('every second has its own place, there and back (%s)', (u) => {
    const m = words.map.eased(u);
    let last = -Infinity, ok = true;
    for (let i = 0; i <= 6000; i++) { const s = i / 100, y = m.yAt(s); if (y <= last || Math.abs(m.tAt(y) - s) > 1e-6) ok = false; last = y; }
    expect(ok).toBe(true);
  });
  it('lines never lie on each other, and the first row of each is at its second', () => {
    const m = words.map;
    for (let i = 0; i + 1 < words.lines.length; i++) expect(words.top(i + 1, m) - words.top(i, m)).toBeGreaterThanOrEqual(words.lines[i].height + 9.9);
    for (const l of words.lines) expect(m.yAt(l.t)).toBeCloseTo(words.top(words.lineAt(l.t), m) + words.above, 6);
  });
  it('words come from where the sound alone stood; no lines, or two at once, break nothing', () => {
    expect(words.map.eased(0).yAt(20)).toBe(TapeMap.plain.yAt(20));
    expect(TapeMap.of([]).yAt(10)).toBe(240); expect(TapeMap.of([{ t: 0, height: 30 }, { t: 0, height: 30 }]).t).toHaveLength(1);
  });
  it('knows the line that is sung and where nobody sings', () => {
    expect([3.9, 4, 5.95, 99].map((s) => words.lineAt(s))).toEqual([-1, 0, 3, 6]);
    expect(words.empty(15)).toBeGreaterThan(0.99); expect(words.empty(5)).toBe(0); expect(words.empty(31)).toBe(0); expect(words.empty(50)).toBeGreaterThan(0.99);
    expect(new TapeWords([], 21, 200, 100, measure(21)).empty(50)).toBeGreaterThan(0.99);
  });
});

describe('rows', () => {
  const m = measure(20);                                                       // 11 a letter
  it('are about as long as each other', () => {
    expect(rowsOf('one two three four five six', 165, m)).toEqual(['one two three', 'four five six']);
    expect(rowsOf('short', 165, m)).toEqual(['short']);
    expect(rowsOf('слово-с-дефисами остаётся целым', 220, m)).toEqual(['слово-с-дефисами', 'остаётся целым']);
  });
  it('take a script without spaces, a word longer than the row, emoji and nothing at all', () => {
    const jp = rowsOf('夜の舟は静かに、遠くへ流れていく。', 110, m);
    expect(jp.join('')).toBe('夜の舟は静かに、遠くへ流れていく。'); expect(jp.every((r) => m(r) <= 110 && !/^[、。]/.test(r))).toBe(true);
    expect(rowsOf('a'.repeat(300), 110, m)).toHaveLength(12); expect(rowsOf('a'.repeat(25), 110, m).join('')).toBe('a'.repeat(25));
    expect(rowsOf('ok 🖤🖤', 400, m)).toEqual(['ok 🖤🖤']); expect(rowsOf('', 100, m)).toEqual([]); expect(rowsOf('   ', 100, m)).toEqual([]);
  });
  it('stay inside the width', () => {
    for (const w of [120, 260, 400, 900]) for (const l of new TapeWords([...dense, { t: 50, text: 'あ'.repeat(300) }, { t: 55, text: 'one\nперевод' }], 25, w, 60, measure(25)).lines) { expect(l.width).toBeLessThanOrEqual(w); expect(l.rows.length).toBeLessThanOrEqual(12); }
  });
});

describe('the window', () => {
  it.each([[860, 528, true], [1180, 748, false], [1440, 868, false], [2560, 1408, false], [1000, 1300, false], [900, 480, true]])('everything has room in %i × %i', (w, h, narrow) => {
    const p = planOf(w, h);
    expect(p.narrow).toBe(narrow); expect(h - p.cover).toBeGreaterThanOrEqual(190); expect(p.cover).toBeLessThanOrEqual(w / 2); expect(p.textX + p.textWidth).toBeLessThanOrEqual(w - 44); expect(p.textWidth).toBeGreaterThan(250);
  });
  it('loudness goes smoothly between two values, is even without a picture of the sound, and nothing outside the track', () => {
    expect(loudness([0, 1, 0], 100, 25)).toBeCloseTo(0.5); expect(loudness([0, 1, 0], 100, 50)).toBe(1);
    expect(loudness([], 100, 50)).toBe(0.14); expect(loudness(null, 100, 50)).toBe(0); expect(loudness([1, 1], 100, 101)).toBe(0); expect(loudness([1, 1], 100, -1)).toBe(0); expect(loudness([1], 0, 0)).toBe(0);
  });
  it('a change begins and ends slowly', () => { expect(rollEase(0)).toBe(0); expect(rollEase(1)).toBe(1); expect(rollEase(0.5)).toBeCloseTo(0.5); expect(rollEase(0.1)).toBeLessThan(0.01); });
});

describe('pictures a second', () => {
  let t = 1000;
  const run = (hz: number, seconds: number, p = new FramePace(), late = (_: number) => 0) => { let n = 0; for (let i = 0; i < hz * seconds; i++) { t += 1000 / hz + late(i); if (p.take(t)) n++; } return n / seconds; };
  it.each([[60, 60], [75, 75], [100, 100], [120, 60], [144, 72], [165, 82.5], [240, 80]])('on a display of %i Hz: %i', (hz, want) => { expect(run(hz, 10)).toBeCloseTo(want, 0); });
  it('calm effects: about 30', () => { for (const hz of [60, 75, 120, 144]) { const n = run(hz, 10, new FramePace(true)); expect(n).toBeGreaterThan(27); expect(n).toBeLessThan(38.5); } });
  it('a computer that cannot keep up gets 30, then 15; one stutter changes nothing', () => {
    const p = new FramePace(); run(60, 10, p, (i) => (i % 60 === 0 ? 80 : 0)); expect(p.level).toBe(0);
    run(25, 5, p); expect(p.level).toBe(1);
    const q = new FramePace(); run(12, 40, q); expect(q.level).toBe(2);
    const r = new FramePace(); run(30, 3, r); expect(r.level).toBe(0); run(30, 1, r); expect(r.level).toBe(1); expect(run(60, 10, r)).toBeCloseTo(30, 0);
  });
});

import { describe, expect, test } from 'vitest';
import type { HistoryDay, Track } from '../lib/models';
import { twinkle } from './motion';
import { SIDES, likesText } from './pages/Catalog';
import { pieces, ribEnd, ribShare, spineOf, topsOf } from './pages/History';
import { boneWidth } from './pages/Playlist';
import { SECTIONS, loadSection, skullPlan } from './pages/Settings';
import { spanOf } from './shelf';

const track = (id: number): Track => ({ id, title: `t${id}`, genre: null, tags: '', durationMs: 1000, artworkUrl: null, permalinkUrl: null, playbackCount: 0, artist: '', artistAvatarUrl: null, artistId: null, createdAt: null, displayDate: null, waveformUrl: null }) as unknown as Track;
const days = (...counts: number[]): HistoryDay[] => { let id = 0; return counts.map((n, d) => ({ title: `День ${d}`, entries: Array.from({ length: n }, () => ({ track: track(id), playedAt: 1e12 - id++ })) })); };

describe('what is in sight of pieces of different heights', () => {
  const tops = [0, 68, 120, 172, 240, 292];
  test('the pieces that touch the window', () => {
    expect(spanOf(tops, 0, 100)).toEqual({ start: 0, end: 2 }); expect(spanOf(tops, 68, 120)).toEqual({ start: 1, end: 2 });
    expect(spanOf(tops, 119, 173)).toEqual({ start: 1, end: 4 }); expect(spanOf(tops, 200, 9999)).toEqual({ start: 3, end: 5 });
  });
  test('a few more on both sides, never outside', () => { expect(spanOf(tops, 119, 173, 1)).toEqual({ start: 0, end: 5 }); expect(spanOf(tops, 0, 10, 50)).toEqual({ start: 0, end: 5 }); });
  test('above, below, nothing at all', () => {
    expect(spanOf(tops, -500, -100)).toEqual({ start: 0, end: 0 }); const below = spanOf(tops, 900, 1000); expect(below.end - below.start).toBe(0);
    expect(spanOf([0], 0, 100)).toEqual({ start: 0, end: 0 });
  });
});

describe('history', () => {
  test('ribs make a chest: the middle ones are longest, none is longer than the film', () => {
    const s = Array.from({ length: 12 }, (_, j) => ribShare(j, 12));
    expect(Math.max(...s)).toBeLessThanOrEqual(1); expect(Math.min(...s)).toBeGreaterThan(0.55);
    expect(s[0]).toBeLessThan(s[5]); expect(s[11]).toBeLessThan(s[6]);
    for (const w of [300, 190]) expect(ribEnd(spineOf(w), 1)[0] + 19).toBeLessThanOrEqual(w);      // the light of the bulb too
  });
  test('every play is on its own rib, the wire goes on to the next day', () => {
    const p = pieces(days(2, 1, 3));
    expect(p.map((x) => x.kind[0]).join('')).toBe('dppdpdppp');
    const plays = p.filter((x) => x.kind === 'play');
    expect(plays.map((x) => x.at)).toEqual([0, 1, 2, 3, 4, 5]); expect(plays.map((x) => x.end)).toEqual([false, true, true, false, false, true]);
    expect(plays.map((x) => x.next?.down ?? null)).toEqual([52, 120, 120, 52, 52, null]); expect(plays[1].next!.share).toBe(plays[2].share);
    expect(new Set(p.map((x) => x.key)).size).toBe(p.length);
    expect(topsOf(p)).toEqual([0, 68, 120, 172, 240, 292, 360, 412, 464, 516]);
  });
  test('the ring is drawn once, on the latest play of the track', () => {
    const p = pieces(days(3, 3), (t) => t.id === 1 || t.id === 4).filter((x) => x.kind === 'play');
    expect(p.map((x) => x.ring)).toEqual([false, true, false, false, false, false]);
  });
  test('no history', () => { expect(pieces([])).toEqual([]); expect(topsOf([])).toEqual([0]); });
});

describe('catalog and playlist', () => {
  test('all twelve bones have one place for their words', () => {
    expect([...SIDES.left, ...SIDES.right].sort((a, b) => a - b)).toEqual(Array.from({ length: 12 }, (_, i) => i));
    for (const y of [SIDES.leftY, SIDES.rightY]) y.forEach((v, i) => { if (i) expect(v - y[i - 1]).toBeGreaterThan(40); });
  });
  test('likes in words', () => { expect(likesText(0)).toBe(''); expect(likesText(1)).toBe('1 отметка «нравится»'); expect(likesText(22)).toBe('22 отметки «нравится»'); expect(likesText(6700)).toMatch(/^6[.,]7K отметок/); });
  test('the longest track has the longest bone, the shortest can still be seen', () => {
    expect(boneWidth(300_000, 300_000, 250)).toBe(250); expect(boneWidth(150_000, 300_000, 250)).toBe(125); expect(boneWidth(1000, 7_200_000, 250)).toBe(60); expect(boneWidth(0, 0, 250)).toBe(250);
  });
  test('bulbs twinkle each in its own time', () => {
    const t = Array.from({ length: 40 }, (_, i) => twinkle(i));
    for (const x of t) { expect(x.low).toBeGreaterThanOrEqual(0.12); expect(x.low).toBeLessThanOrEqual(0.32); expect(x.seconds).toBeGreaterThanOrEqual(2.4); expect(x.from).toBeLessThanOrEqual(x.seconds); }
    expect(new Set(t.map((x) => x.seconds.toFixed(3))).size).toBeGreaterThan(35); expect(twinkle(3)).toEqual(twinkle(3));
  });
});

describe('settings', () => {
  const kv = (v: string | null) => ({ get: () => v, set: () => undefined, remove: () => undefined });
  test('the skull has a bone for each of the six sections, all on the film', () => {
    expect(SECTIONS.map((s) => s.title)).toEqual(['Свой CSS', 'Внешний вид', 'Обновления', 'Мини-плеер', 'Discord', 'Дополнительно']);
    for (const s of SECTIONS) { expect(s.bone[0]).toBeLessThan(330); expect(s.bone[1]).toBeLessThan(712); }
  });
  test('the names fit next to the page at any height and do not touch each other', () => {
    for (const h of [712, 660, 560, 400]) { const p = skullPlan(h); expect(p.y(5) + 40).toBeLessThanOrEqual(h); expect(p.y(1) - p.y(0)).toBeGreaterThan(38); expect(p.k).toBeLessThanOrEqual(1); }
  });
  test('opens where it was left, and at the looks when nothing is known', () => {
    expect(loadSection(kv('discord') as never)).toBe('discord'); expect(loadSection(kv(null) as never)).toBe('look'); expect(loadSection(kv('nothing') as never)).toBe('look');
  });
});

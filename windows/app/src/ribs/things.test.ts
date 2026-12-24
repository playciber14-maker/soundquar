import { describe, expect, test } from 'vitest';
import { CUTS, Shelf, coverSize, hash, kindOf, outline, pixelsOf } from './disc';
import { boxes, bulb, fingerEnd, lay, palette, place, type Grey } from './still';
import { fit, frame } from './shelf';
import { valueAt } from './controls';
import { followers, playlistCardHeight, trackCardHeight } from './cards';
import { fingers } from './pages/Library';

describe('records', () => {
  test('a size chooses its kind, pixels go in steps and never above the most', () => {
    expect([42, 60, 61, 230, 231].map(kindOf)).toEqual(['small', 'small', 'card', 'card', 'big']);
    expect(pixelsOf(191, 1)).toBe(192); expect(pixelsOf(186, 1)).toBe(192); expect(pixelsOf(193, 1)).toBe(240);
    expect(pixelsOf(191, 4)).toBe(CUTS.card.side); expect(pixelsOf(42, 1)).toBe(48);
  });
  test('the site picture is just sharp enough', () => { expect([96, 192, 240, 384].map(coverSize)).toEqual(['t120x120', 't200x200', 't300x300', 't500x500']); });
  test('the outline is cut by hand, the same for the same cover', () => {
    const a = outline(7);
    expect(outline(7)).toEqual(a); expect(outline(8)).not.toEqual(a);
    expect(a.length).toBeGreaterThanOrEqual(20); expect(a.length).toBeLessThanOrEqual(25);
    for (const [x, y] of a) { const r = Math.hypot(x, y); expect(r).toBeLessThanOrEqual(1); expect(r).toBeGreaterThan(0.98); }
    expect(hash('a')).not.toBe(hash('b'));
  });
  test('the shelf forgets the oldest when there is no room', () => {
    const c = (n: number) => ({ width: n, height: 1 }) as HTMLCanvasElement, s = new Shelf(400);
    s.put('a', c(50)); s.put('b', c(40)); expect(s.get('a')).toBeDefined();      // a was used last
    s.put('c', c(40)); expect(s.get('b')).toBeUndefined(); expect(s.get('a')).toBeDefined(); expect(s.size).toBe(2);
    s.put('huge', c(999)); expect(s.get('huge')).toBeDefined();                    // the one just asked for always stays
  });
});

describe('film', () => {
  const g = (w: number, h: number, px: number[]): Grey => ({ w, h, scale: 1, px: Uint8Array.from(px) });
  test('exposures add up where they lie, outside nothing happens', () => {
    const out = lay({ grey: g(3, 1, [0, 128, 255]), at: { x: 10, y: 0, w: 3, h: 1 } }, [{ grey: g(2, 1, [128, 128]), at: { x: 9, y: 0, w: 2, h: 1 } }, { grey: g(2, 1, [255, 9]), at: { x: 11, y: 0, w: 2, h: 1 } }]);
    expect([...out.px]).toEqual([128, 255, 255]);
  });
  test('colours: whole film is opaque, light and cut let the table through', () => {
    const film = palette('film', 'film'), light = palette('film', 'light'), cut = palette('red', 'cut');
    expect(film[3]).toBe(255); expect(light[3]).toBe(0); expect(light[255 * 4 + 3]).toBeGreaterThan(200);
    expect(cut[58 * 4 + 3]).toBe(0); expect(cut[88 * 4 + 3]).toBe(255); expect(cut[150 * 4]).toBeGreaterThan(cut[150 * 4 + 2]);
  });
  test('marked places get their boxes', () => {
    const b = boxes(g(4, 2, [0, 1, 1, 0, 0, 2, 0, 0]), 3, (v) => v - 1);
    expect(b).toEqual([{ x: 0.25, y: 0, w: 0.5, h: 0.5 }, { x: 0.25, y: 0.5, w: 0.25, h: 0.5 }, { x: 0, y: 0, w: 0, h: 0 }]);
  });
  test('a finger is lit from a third to its tip, the lamps go in the order of the garland', () => {
    expect(fingerEnd(1)).toBe(50); expect(fingerEnd(0)).toBe(16); expect([0, 1, 2, 3].map(bulb)).toEqual(['red', 'amber', 'green', 'red']);
    expect(place('hand')).toEqual({ x: 0, y: 0, w: 280, h: 400 });
  });
});

describe('pages', () => {
  test('things fill the width', () => {
    expect(fit(1296, 186, 30, 200)).toEqual({ n: 6, size: 191 }); expect(fit(1296, 240, 40, 270)).toEqual({ n: 4, size: 270 });
    expect(fit(100, 186, 30, 200)).toEqual({ n: 1, size: 100 }); expect(frame(1800)).toEqual({ w: 1368, inner: 1296, side: 216 }); expect(frame(700).inner).toBe(628);
    expect(trackCardHeight(100)).toBe(148); expect(playlistCardHeight(100, false)).toBeLessThan(playlistCardHeight(100, true));
  });
  test('a bone slider lands on whole steps', () => {
    expect(valueAt(0, 130, 1, 12, 1)).toBe(1); expect(valueAt(130, 130, 1, 12, 1)).toBe(12); expect(valueAt(65, 130, 0, 10, 1)).toBe(5); expect(valueAt(-50, 130, 1, 12, 1)).toBe(1);
  });
  test('the biggest genre takes the middle finger; no genres, no fingers', () => {
    const s = (name: string, percent: number, isOther = false) => ({ name, percent, isOther, count: percent });
    const f = fingers({ shares: [s('A', 40), s('B', 20), s('C', 10), s('Другое', 30, true)], totalTracks: 10, unspecified: 0 });
    expect(f).toEqual([{ id: 2, name: 'A', percent: 40, share: 1 }, { id: 1, name: 'B', percent: 20, share: 0.5 }, { id: 3, name: 'C', percent: 10, share: 0.25 }]);
    expect(fingers(null)).toEqual([]);
  });
  test('followers', () => { expect(followers(1)).toBe('1 подписчик'); expect(followers(3)).toBe('3 подписчика'); expect(followers(12)).toBe('12 подписчиков'); expect(followers(1200)).toContain('подписчиков'); });
});

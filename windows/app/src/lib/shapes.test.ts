import { describe, expect, test } from 'vitest';
import { SPRITES, SPRITE_COLORS, biohazard, butterfly, cornerThorns, fleuryCross, hood, ironCross, pixelPolygon, sigil, sparkle, spikySkull, spriteRuns, tribalCorner, type SpriteId } from './shapes';

const sound = (d: string) => d.length > 20 && !/NaN|undefined|Infinity/.test(d) && /^M/.test(d) && /Z$/.test(d);

describe('shapes', () => {
  test('every drawing gives a sound path with no NaN', () => {
    for (const d of [sigil(100, 100), cornerThorns(80, 80), ironCross(60, 60), fleuryCross(60, 60), spikySkull(80, 80), sparkle(18, 22), butterfly(40, 30), tribalCorner(60, 60), hood(48)]) {
      expect(sound(d), d.slice(0, 40)).toBe(true);
    }
    const b = biohazard(96);
    for (const d of [b.lobes, b.holes, b.gap]) expect(sound(d)).toBe(true);
    expect(b.ring).toMatch(/^M/);
    expect(b.ring).not.toMatch(/NaN/);
  });
  test('shapes scale with the box', () => {
    const coords = (d: string) => (d.match(/-?\d+(\.\d+)?/g) ?? []).map(Number);
    expect(Math.max(...coords(ironCross(50, 50)))).toBeLessThanOrEqual(50.5);
    expect(Math.max(...coords(ironCross(200, 200)))).toBeGreaterThan(150);
  });
  test('sprites are rectangles of known colours', () => {
    for (const id of Object.keys(SPRITES) as SpriteId[]) {
      const rows = SPRITES[id];
      expect(rows.length, id).toBeGreaterThan(2);
      for (const r of rows) {
        expect(r.length, id).toBe(rows[0].length);
        for (const ch of r) expect(ch === '.' || ch in SPRITE_COLORS, `${id} ${ch}`).toBe(true);
      }
    }
  });
  test('runs cover exactly the painted pixels', () => {
    for (const id of Object.keys(SPRITES) as SpriteId[]) {
      const painted = SPRITES[id].join('').replace(/\./g, '').length;
      expect(spriteRuns(id).reduce((a, r) => a + r.w, 0), id).toBe(painted);
    }
  });
  test('the pixel corner polygon is a valid clip-path', () => {
    expect(pixelPolygon(4)).toMatch(/^polygon\(.+\)$/);
    expect(pixelPolygon(4).split(',').length).toBe(20);
  });
});

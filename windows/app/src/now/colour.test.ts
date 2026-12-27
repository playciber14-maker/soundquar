import { describe, expect, it } from 'vitest';
import { BAR, NEED, away, contrast, lettersOn, mainColour, readable, rgb, tint, type RGB } from './colour';
import { PRESETS } from '../lib/design';

const flat = (hex: number, n: number) => Uint8ClampedArray.from({ length: n * n * 4 }, (_, i) => (i % 4 === 3 ? 255 : (hex >> (16 - 8 * (i % 4))) & 255));
const px = (d: Uint8ClampedArray, k: number): RGB => [d[k * 4] / 255, d[k * 4 + 1] / 255, d[k * 4 + 2] / 255];

describe.each(['black', 'white', 'gray'] as const)('colours of a cover on %s', (id) => {
  const ground = rgb(PRESETS[id].contentTop), ink = rgb(PRESETS[id].textPrimary);
  it.each([0x000000, 0xffffff, 0x2c2c2c, 0x808080, 0xffff00, 0x0000ff, 0x00ff00, 0x1a0005, 0xffe9f0, 0xff5500, 0x4a4a4a, 0xc2c2c2, 0x6e6e6e])('are read and seen: %s', (hex) => {
    const main = mainColour(flat(hex, 48)), accent = main ? readable(main, ground) : ink;
    expect(contrast(accent, ground)).toBeGreaterThanOrEqual(4.5); expect(contrast(lettersOn(accent), accent)).toBeGreaterThanOrEqual(4.5);
    const d = flat(hex, 4); tint(d, ground, BAR[id], accent);
    expect(contrast(px(d, 0), ground)).toBeGreaterThanOrEqual(1.55);              // the played sound is seen on the ground
    expect(away(px(d, 0), BAR[id])).toBeGreaterThanOrEqual(0.24);                 // and is not like the sound to come
  });
});

describe('the main colour', () => {
  it('is the hue with the most colour, not the average', () => {
    const d = flat(0x202020, 48);
    for (let k = 0; k < 48 * 12; k++) d.set([230, 40, 30, 255], k * 4);
    for (let k = 48 * 12; k < 48 * 16; k++) d.set([40, 60, 200, 255], k * 4);
    const c = mainColour(d)!; expect(c[0]).toBeGreaterThan(0.8); expect(c[2]).toBeLessThan(0.3);
    expect(mainColour(flat(0x777777, 48))).toBeNull();
  });
  it('keeps the hue when it is made readable', () => { const c = readable([0.1, 0, 0.4], [0, 0, 0]); expect(c[2]).toBeGreaterThan(c[0]); expect(c[0]).toBeGreaterThan(c[1]); expect(contrast(c, [0, 0, 0])).toBeGreaterThanOrEqual(NEED); });
});

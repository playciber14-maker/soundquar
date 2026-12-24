import { describe, expect, test } from 'vitest';
import { AMBER, FILM, GREEN, RED, RIBS, RIBS_TOKENS, negativeTables, negativeTone, relightTables, tone, toneTable } from './film';
import { line, ring, seeded, tally, wax } from './pencil';
import { contrast } from '../lib/design';

const lum = ([r, g, b]: [number, number, number]) => 0.2126 * r + 0.7152 * g + 0.0722 * b;

describe('film', () => {
  test('a curve gives its stops and stays inside its ends', () => {
    expect(tone(FILM, 0)).toEqual([8, 17, 30]);
    expect(tone(FILM, 1)).toEqual([228, 241, 244]);
    expect(tone(FILM, 0.6)).toEqual([98, 140, 164]);
    expect(tone(FILM, -3)).toEqual(tone(FILM, 0));
    expect(tone(FILM, 9)).toEqual(tone(FILM, 1));
  });
  test('denser bone is always lighter, in every lamp', () => {
    for (const c of [FILM, RED, AMBER, GREEN]) for (let i = 1; i <= 100; i++) expect(lum(tone(c, i / 100))).toBeGreaterThan(lum(tone(c, (i - 1) / 100)));
  });
  test('a table has a row of 256 for every curve', () => {
    const t = toneTable([FILM, RED, AMBER, GREEN]);
    expect(t.length).toBe(4096);
    expect([...t.slice(0, 4)]).toEqual([8, 17, 30, 255]);
    expect([...t.slice(2044, 2048)]).toEqual([255, 220, 206, 255]);
  });
  test('a negative: dark parts of a cover turn pale, light parts dark, never bare black or white', () => {
    expect(lum(negativeTone(0))).toBeGreaterThan(150);
    expect(lum(negativeTone(1))).toBeLessThan(40);
    for (const t of negativeTables()) { const v = t.split(' ').map(Number); expect(v).toHaveLength(33); expect(Math.min(...v)).toBeGreaterThan(0); expect(Math.max(...v)).toBeLessThan(1); }
  });
  test('relighting takes the blue film to the red lamp and back to the same place on the curve', () => {
    const [r] = relightTables(RED, 256).map((t) => t.split(' ').map(Number));
    const g = Math.round(tone(FILM, 0.6)[1]);
    expect(r[g] * 255).toBeCloseTo(tone(RED, 0.6)[0], -1);
  });
});

describe('words on the table can be read', () => {
  const pairs: [string, number, number, number][] = [
    ['ink on the lamp', RIBS.ink, RIBS.lamp, 4.5], ['second text on the lamp', RIBS_TOKENS.textSecondary, RIBS.lamp, 4.5], ['small print on the lamp', RIBS_TOKENS.textMuted, RIBS.lamp, 4.5],
    ['ink on the rail', RIBS.ink, RIBS.rail, 4.5], ['second text on the rail', RIBS_TOKENS.textSecondary, RIBS.rail, 4.5], ['pencil on the lamp', RIBS.pencil, RIBS.lamp, 4.5],
    ['big pencil on the rail', RIBS.pencil, RIBS.rail, 3], ['ink on paper', RIBS.ink, RIBS.kraft, 4.5], ['white on ink', 0xffffff, RIBS.ink, 4.5], ['white on the pencil', 0xffffff, RIBS.pencil, 4.5],
    ['on film', RIBS.onFilm, RIBS.film, 4.5], ['soft on film', RIBS.onFilmSoft, RIBS.film, 4.5], ['playing title on film', RIBS.litTitle, RIBS.film, 4.5],
    ['big red title on paper', 0xb8190f, RIBS.kraft, 3], ['old data on the lamp', 0x7d5200, RIBS.lamp, 4.5], ['a choice that is not chosen', RIBS.ink, 0xd7e1e5, 4.5], ['words of a field', RIBS_TOKENS.textMuted, 0xdfe7ea, 4.5],
    ['on the lit side of the queue', RIBS.onFilm, 0x0c1d2e, 4.5], ['soft on the queue', RIBS.onFilmSoft, 0x0c1d2e, 4.5], ['added by hand', 0xf3be5b, 0x0c1d2e, 4.5], ['soft on a dragged vertebra', RIBS.onFilmSoft, 0x17324a, 4.5],
    ['the line to the open section', RIBS.pencil, RIBS.lamp, 3], ['the edge of a field', RIBS.ink, 0xdfe7ea, 3],
  ];
  test.each(pairs)('%s', (_, a, b, least) => { expect(contrast(a, b)).toBeGreaterThanOrEqual(least); });
});

describe('pencil', () => {
  test('the same seed draws the same line, another seed another one', () => {
    expect(line([0, 5], [200, 5], 5, 2, 7)).toBe(line([0, 5], [200, 5], 5, 2, 7));
    expect(line([0, 5], [200, 5], 5, 2, 7)).not.toBe(line([0, 5], [200, 5], 5, 2, 8));
    const r = seeded(4), v = Array.from({ length: 500 }, r);
    expect(Math.min(...v)).toBeGreaterThanOrEqual(0); expect(Math.max(...v)).toBeLessThan(1);
  });
  test('too few points draw nothing, a ring closes, a tally has a stroke a day', () => {
    expect(wax([[0, 0], [1, 1]], 3)).toBe('');
    expect(ring(100, 40)).toMatch(/^M.*Z$/);
    expect(tally(8).match(/Z/g)).toHaveLength(8);
    expect(tally(0)).toBe('');
    expect(ring(120, 50)).not.toContain('NaN');
  });
});

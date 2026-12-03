import { describe, expect, test } from 'vitest';
import { canonicalGenre, fingerprint, genreKey, percentages, OTHER_NAME } from './genres';

const tr = (genre: string | null) => ({ genre });

describe('canonical genres', () => {
  test('aliases collapse to one name', () => {
    for (const g of ['Hip-Hop & Rap', 'hip hop & rap', 'hiphop', 'Hip Hop', 'Rap', ' HIP-HOP  &  RAP '])
      expect(canonicalGenre(g)?.display, g).toBe('Hip-Hop & Rap');
    for (const g of ['Drum & Bass', 'drum and bass', 'DnB', "drum'n'bass", 'Drum&Bass']) expect(canonicalGenre(g)?.display, g).toBe('Drum & Bass');
    for (const g of ['R&B & Soul', 'RnB', 'R&B', 'R & B']) expect(canonicalGenre(g)?.display, g).toBe('R&B & Soul');
    expect(canonicalGenre(' electronic ')?.display).toBe('Electronic');
    expect(canonicalGenre('Pop')?.display).toBe('Pop');
  });
  test('meaningless genres are unspecified', () => {
    for (const g of [null, undefined, '', '   ', 'none', 'Other', '.', '-', '123', 'Unknown', 'x', 'Другое', 'РАЗНОЕ'])
      expect(canonicalGenre(g), String(g)).toBe(null);
  });
  test('unknown real genres are kept, spellings group together', () => {
    expect(canonicalGenre('Archivecore')?.display).toBe('Archivecore');
    expect(canonicalGenre('cockroach-techno')?.key).toBe(canonicalGenre('Cockroach Techno')?.key);
    expect(canonicalGenre('Русский рэп')?.display).toBe('Русский рэп');
    expect(genreKey('R&B')).toBe('randb');
  });
});

describe('percentages', () => {
  test('always add up to 100', () => {
    for (const s of [[1, 1, 1], [56, 28, 6, 6, 6], [5], [3, 3], [7, 6, 5, 4, 3, 3], [1, 2, 3, 4, 5, 6, 7], [99, 1], [1, 1, 1, 1, 1, 1, 1]]) {
      const p = percentages(s);
      expect(p.reduce((a, b) => a + b, 0), String(s)).toBe(100);
      expect(p.every((x) => x >= 0)).toBe(true);
    }
  });
  test('edge cases', () => {
    expect(percentages([])).toEqual([]);
    expect(percentages([0, 0])).toEqual([0, 0]);
    expect(percentages([1, 1, 1])).toEqual([34, 33, 33]);     // the tie goes to the first
  });
});

describe('fingerprint', () => {
  const mixed = [
    ...['Hip-Hop & Rap', 'hiphop', 'Hip Hop', 'rap', 'HIP-HOP & RAP'].map(tr),
    ...['Drum & Bass', 'dnb', 'drum and bass'].map(tr),
    tr('Pop'), tr(null),
  ];
  test('unspecified goes to "Другое" by default', () => {
    const fp = fingerprint(mixed);
    expect([fp.totalTracks, fp.unspecified]).toEqual([10, 1]);
    expect(fp.shares.map((s) => s.name)).toEqual(['Hip-Hop & Rap', 'Drum & Bass', 'Pop', OTHER_NAME]);
    expect(fp.shares.map((s) => s.percent)).toEqual([50, 30, 10, 10]);
    expect(fp.shares.at(-1)?.isOther).toBe(true);
  });
  test('unspecified can be left out', () => {
    const fp = fingerprint(mixed, 5, false);
    expect(fp.shares.map((s) => s.name)).toEqual(['Hip-Hop & Rap', 'Drum & Bass', 'Pop']);
    expect(fp.shares.map((s) => s.percent)).toEqual([56, 33, 11]);
  });
  test('top 5 and the rest in "Другое"', () => {
    const many: { genre: string }[] = [];
    ['a1', 'b2', 'c3', 'd4', 'e5', 'f6', 'g7'].forEach((g, i) => { for (let j = 0; j < 7 - i; j++) many.push(tr(g) as { genre: string }); });
    const fp = fingerprint(many);
    expect(fp.shares.length).toBe(6);
    expect(fp.shares.at(-1)).toMatchObject({ name: OTHER_NAME, count: 3 });
    expect(fp.shares.reduce((a, s) => a + s.percent, 0)).toBe(100);
  });
  test('nothing to show', () => {
    expect(fingerprint([]).shares).toEqual([]);
    expect(fingerprint([tr(null)], 5, false).shares).toEqual([]);
  });
  test('ties are sorted by name', () => {
    expect(fingerprint([tr('Zeta'), tr('Alpha')]).shares.map((s) => s.name)).toEqual(['Alpha', 'Zeta']);
  });
  test('the most used spelling is the name', () => {
    expect(fingerprint([tr('Archive core'), tr('Archive  core'), tr('archive core')]).shares[0].count).toBe(3);
  });
});

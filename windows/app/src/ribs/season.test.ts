import { describe, expect, test } from 'vitest';
import { daysLeft, dressed, inSeason, loadSeason, saveSeason, untilMidnight } from './season';
import type { KeyValue } from '../lib/store';

const at = (y: number, m: number, d: number, h = 12) => new Date(y, m - 1, d, h);
const mem = (): KeyValue => { const m: Record<string, string> = {}; return { get: (k) => m[k] ?? null, set: (k, v) => { m[k] = v; } }; };

describe('the New Year outfit', () => {
  test.each([[11, 30, false], [12, 1, true], [12, 31, true], [1, 1, true], [1, 14, true], [1, 15, false], [7, 1, false]])('month %i, day %i: %s', (m, d, on) => { expect(inSeason(at(2026, m, d))).toBe(on); });
  test('the first and the last minute', () => {
    expect(inSeason(new Date(2026, 11, 1, 0, 0))).toBe(true);
    expect(inSeason(new Date(2027, 0, 14, 23, 59))).toBe(true);
    expect(inSeason(new Date(2027, 0, 15, 0, 0))).toBe(false);
  });
  test('always and off win over the calendar', () => {
    expect(dressed('always', at(2026, 7, 1))).toBe(true);
    expect(dressed('off', at(2026, 12, 25))).toBe(false);
    expect(dressed('season', at(2026, 12, 25))).toBe(true);
  });
  test('strokes: one a day, one on December 31, none once it has come', () => {
    expect(daysLeft(at(2026, 12, 24))).toBe(8);
    expect(daysLeft(at(2026, 12, 31, 23))).toBe(1);
    expect(daysLeft(at(2026, 12, 1, 0))).toBe(31);
    expect(daysLeft(at(2027, 1, 1))).toBeNull();
    expect(daysLeft(at(2027, 1, 14))).toBeNull();
    expect(daysLeft(at(2027, 1, 15))).toBe(351);
    expect(daysLeft(at(2028, 1, 15))).toBe(352);      // a leap year
  });
  test('midnight is on the same clock as the days', () => { expect(untilMidnight(new Date(2026, 11, 31, 23, 59, 0))).toBe(60_000); });
  test('the choice is kept, garbage means "by season"', () => {
    const kv = mem();
    expect(loadSeason(kv)).toBe('season');
    saveSeason(kv, 'always'); expect(loadSeason(kv)).toBe('always');
    kv.set('sq.ribs.newyear', 'x'); expect(loadSeason(kv)).toBe('season');
  });
});

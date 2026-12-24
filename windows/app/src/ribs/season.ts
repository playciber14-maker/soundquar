// The New Year outfit of "На рёбрах": the fir tree of ribs, toys, the garland (Mac: Data/Season.swift).
import type { KeyValue } from '../lib/store';

export type SeasonMode = 'season' | 'always' | 'off';
export const SEASONS: { id: SeasonMode; title: string }[] = [{ id: 'season', title: 'По сезону' }, { id: 'always', title: 'Всегда' }, { id: 'off', title: 'Выключен' }];

/** From December 1 to January 14. */
export const inSeason = (d: Date): boolean => d.getMonth() === 11 || (d.getMonth() === 0 && d.getDate() <= 14);
export const dressed = (mode: SeasonMode, d: Date): boolean => (mode === 'always' ? true : mode === 'off' ? false : inSeason(d));

/** Strokes on the table: one for every day until the New Year comes, one on December 31.
 *  Null in the first two weeks of January, when it has come. */
export function daysLeft(d: Date): number | null {
  if (d.getMonth() === 0 && d.getDate() <= 14) return null;
  const day = (y: number, m: number, n: number) => Date.UTC(y, m, n) / 86_400_000;      // whole days: no clock changes in between
  return day(d.getFullYear() + 1, 0, 1) - day(d.getFullYear(), d.getMonth(), d.getDate());
}

/** Milliseconds until the next local midnight, when the outfit and the strokes may change. */
export const untilMidnight = (d: Date): number => new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime() - d.getTime();

const KEY = 'sq.ribs.newyear';
export function loadSeason(kv: KeyValue): SeasonMode {
  try { const v = kv.get(KEY); return v === 'always' || v === 'off' ? v : 'season'; } catch { return 'season'; }
}
export function saveSeason(kv: KeyValue, m: SeasonMode) { try { kv.set(KEY, m); } catch { /* storage may be unavailable */ } }

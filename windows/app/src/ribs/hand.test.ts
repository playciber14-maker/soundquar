import { describe, expect, it } from 'vitest';
import { canWrite, fitTitle, titleHeight } from './hand';
import { ago, daysText, form } from './plural';
import { tableLayout } from './xray/layout';

const half = (s: string) => s.length * 0.5;                        // every letter half as wide as the size
describe('the handwriting', () => {
  it('writes Russian and Latin, leaves the rest to the plain face', () => {
    expect(canWrite('Колокола под водой')).toBe(true);
    expect(canWrite('Naïve Señor №5 «Ёж»')).toBe(true);
    expect(canWrite('夜のドライブ')).toBe(false);
    expect(canWrite('Party 🎉')).toBe(false);
  });
  it('keeps a short title at full size on one line', () => {
    expect(fitTitle('Night', 100, 448, half)).toEqual({ hand: true, size: 100, lines: ['Night'], width: 250 });
  });
  it('shrinks a longer one, but not below two thirds', () => {
    const f = fitTitle('Night Drives', 100, 448, half);
    expect(f.lines).toEqual(['Night Drives']); expect(f.size).toBeCloseTo(74.67, 1); expect(f.width).toBe(448);
  });
  it('breaks a long one where the longer line is shortest', () => {
    const f = fitTitle('Колокола под тёмной водой', 100, 448, half);
    expect(f.lines).toEqual(['Колокола под', 'тёмной водой']); expect(f.size).toBeLessThanOrEqual(64); expect(half(f.lines[0]) * f.size).toBeLessThanOrEqual(449);
  });
  it('never gets smaller than a third, whatever comes', () => {
    const f = fitTitle('х'.repeat(300), 100, 448, half);
    expect(f.size).toBeCloseTo(36); expect(f.lines).toHaveLength(1); expect(f.width).toBe(448);
    expect(titleHeight(f)).toBeGreaterThan(0);
    expect(fitTitle('', 100, 448, half).lines).toEqual(['']);
  });
});
describe('the table', () => {
  it('keeps the words under the films and the spine under the buttons at every width', () => {
    for (let w = 560; w <= 3000; w += 20) for (const words of [0, 90, 190, 260]) {
      const l = tableLayout(w, true, words);
      expect(l.titleY).toBeGreaterThanOrEqual(244 * l.u + 30);
      expect(l.actionsY).toBeGreaterThanOrEqual(l.titleY + words);
      expect(l.spineY).toBeGreaterThanOrEqual(l.actionsY + 80 - 0.001);
      expect(l.height).toBeGreaterThan(l.spineY + 88 * l.u);
      expect(l.ox).toBeGreaterThanOrEqual(0);
    }
  });
});
describe('Russian forms', () => {
  it('after numbers', () => {
    expect([1, 2, 5, 11, 12, 21, 22, 25, 111].map(daysText)).toEqual(['1 день', '2 дня', '5 дней', '11 дней', '12 дней', '21 день', '22 дня', '25 дней', '111 дней']);
    expect(form(0, 'трек', 'трека', 'треков')).toBe('треков');
  });
  it('how long ago', () => {
    const now = Date.UTC(2026, 11, 24, 12), h = 3_600_000;
    expect([0.5, 5, 21, 30, 72, 24 * 8, 24 * 15, 24 * 29, 24 * 40, 24 * 95].map((x) => ago(now - x * h, now))).toEqual(['сейчас', '5 часов', '21 час', 'вчера', '3 дня', 'неделя', '2 недели', '4 недели', 'месяц', '3 месяца']);
    expect(ago(null, now)).toBe(''); expect(ago(now + h, now)).toBe('сейчас');
  });
});

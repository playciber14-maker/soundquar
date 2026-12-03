import { describe, expect, test } from 'vitest';
import { averageColor, counts, flashLevel, motionMode, pulseLevel, rnd, slowFactor } from './backdrop';

describe('rnd', () => {
  test('is deterministic and inside 0...1', () => {
    for (let i = 0; i < 200; i++) {
      const v = rnd(i, 3);
      expect(v).toBeGreaterThanOrEqual(0);
      expect(v).toBeLessThan(1);
      expect(rnd(i, 3)).toBe(v);
    }
  });
  test('different pieces and channels get different values', () => {
    const vals = new Set(Array.from({ length: 50 }, (_, i) => rnd(500 + i, 1)));
    expect(vals.size).toBeGreaterThan(40);
    expect(rnd(5, 1)).not.toBe(rnd(5, 2));
  });
});

describe('motion', () => {
  test('off or reduced motion draws one still frame; a hidden window pauses', () => {
    expect(motionMode('full', false, false)).toBe('run');
    expect(motionMode('calm', false, false)).toBe('run');
    expect(motionMode('off', false, false)).toBe('still');
    expect(motionMode('full', true, false)).toBe('still');
    expect(motionMode('full', false, true)).toBe('paused');
    expect(motionMode('off', false, true)).toBe('still');
  });
  test('calm draws fewer pieces and moves slower', () => {
    expect(counts('gothic', true).glyphs).toBeLessThan(counts('gothic', false).glyphs!);
    expect(counts('y2k', true).sparkles).toBeLessThan(counts('y2k', false).sparkles!);
    expect(counts('y2k', true).butterfly).toBe(false);
    expect(counts('y2k', false).butterfly).toBe(true);
    expect(slowFactor(true)).toBeGreaterThan(slowFactor(false));
  });
});

describe('pulse', () => {
  const bars = [0, 0, 1, 1, 1, 0, 0, 0, 0, 0];
  test('follows the waveform at the playing position', () => {
    expect(pulseLevel(bars, 3, 10)).toBeCloseTo(1, 5);
    expect(pulseLevel(bars, 8, 10)).toBe(0);
    expect(pulseLevel(bars, 5, 10)).toBeCloseTo(1 / 3, 5);
  });
  test('stays inside 0...1 and survives odd input', () => {
    expect(pulseLevel([], 3, 10)).toBe(0);
    expect(pulseLevel(bars, 3, 0)).toBe(0);
    expect(pulseLevel(bars, 99, 10)).toBe(0);
    expect(pulseLevel([5, 5, 5], 1, 3)).toBe(1);
  });
  test('the corner flash lights only on loud parts', () => {
    expect(flashLevel(0.4)).toBe(0);
    expect(flashLevel(0.55)).toBe(0);
    expect(flashLevel(1)).toBeCloseTo(1, 6);
  });
});

describe('averageColor', () => {
  test('averages opaque pixels and ignores transparent ones', () => {
    expect(averageColor([255, 0, 0, 255, 0, 0, 255, 255, 9, 9, 9, 0])).toEqual([128, 0, 128]);
    expect(averageColor([1, 2, 3, 0])).toBeNull();
    expect(averageColor([])).toBeNull();
  });
});

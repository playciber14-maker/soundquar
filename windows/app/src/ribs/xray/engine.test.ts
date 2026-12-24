import { describe, expect, it } from 'vitest';
import { Load } from './engine';

const feed = (l: Load, gap: number, n: number, from = 0, asked = 0) => { let t = from, changed = 0; for (let i = 0; i < n; i++) { t += gap; if (l.add(gap, asked, t)) changed++; } return { t, changed }; };
describe('a computer that does not keep up', () => {
  it('leaves a fast one alone', () => {
    const l = new Load(); feed(l, 16.7, 2000); expect(l.level).toBe(0); expect(l.rate(60)).toBe(60);
  });
  it('is not fooled by one long pause or by a 50 Hz screen', () => {
    const l = new Load(); feed(l, 16.7, 60); l.add(900, 0, 2000); feed(l, 20, 500, 2000); expect(l.level).toBe(0);
  });
  it('draws fewer frames after a slow second and a half, then stands still', () => {
    const l = new Load(); expect(feed(l, 45, 89).changed).toBe(0);
    expect(feed(l, 45, 1).changed).toBe(1); expect(l.level).toBe(1); expect(l.rate(60)).toBe(30); expect(l.rate(20)).toBe(12);
    feed(l, 45, 200); expect(l.level).toBe(1);
    feed(l, 110, 90, 0, 33); expect(l.level).toBe(2); expect(l.rate(60)).toBe(1);
  });
  it('does not count waits it asked for', () => {
    const l = new Load(); feed(l, 45, 90); expect(l.level).toBe(1);
    feed(l, 36, 900, 0, 33); expect(l.level).toBe(1);
  });
  it('tries again after two minutes, then after four', () => {
    const l = new Load(), a = feed(l, 45, 90).t;
    expect(l.rest(a + 100_000)).toBe(false); expect(l.rest(a + 121_000)).toBe(true); expect(l.level).toBe(0);
    const b = feed(l, 45, 90, a + 121_000).t; expect(l.level).toBe(1);
    expect(l.rest(b + 200_000)).toBe(false); expect(l.rest(b + 241_000)).toBe(true);
  });
});

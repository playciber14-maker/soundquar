import { describe, expect, test } from 'vitest';
import { PlayQueue, listWith } from './queue';

const mk = (...ids: number[]) => ids.map((id) => ({ id }));
const seeded = (seed = 1) => () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };
const ids = (q: PlayQueue<{ id: number }>) => [q.current?.id, ...q.upcoming.map((t) => t.id)];

describe('PlayQueue', () => {
  test('plays in order from the chosen track; duplicates once', () => {
    const q = new PlayQueue<{ id: number }>();
    q.set(mk(1, 2, 3, 2, 4), 3);
    expect(q.current?.id).toBe(3);
    expect(q.upcoming.map((t) => t.id)).toEqual([4]);
    q.set(mk(1, 2, 3), 99);
    expect(q.current?.id).toBe(1);
    expect(q.next()?.id).toBe(2);
    expect(q.next()?.id).toBe(3);
    expect(q.next()).toBeNull();
    expect(q.current?.id).toBe(3);
    expect(q.hasNext).toBe(false);
  });
  test('previous: restart after 3 s, else the track before, at the start restart', () => {
    const q = new PlayQueue<{ id: number }>();
    q.set(mk(1, 2, 3), 2);
    expect(q.previous(10)).toEqual({ kind: 'restart' });
    expect(q.current?.id).toBe(2);
    expect(q.previous(1)).toEqual({ kind: 'track', track: { id: 1 } });
    expect(q.previous(1)).toEqual({ kind: 'restart' });
    expect(new PlayQueue<{ id: number }>().previous(0)).toEqual({ kind: 'none' });
  });
  test('shuffle keeps the chosen track first and plays everything once', () => {
    const q = new PlayQueue<{ id: number }>(seeded());
    q.set(mk(1, 2, 3, 4, 5, 6, 7, 8), 4, true);
    const all = ids(q);
    expect(all[0]).toBe(4);
    expect([...all].sort()).toEqual([1, 2, 3, 4, 5, 6, 7, 8]);
    expect(all.slice(1)).not.toEqual([1, 2, 3, 5, 6, 7, 8]);
  });
  test('switching shuffle keeps the current track; off goes back to the list order after it', () => {
    const q = new PlayQueue<{ id: number }>(seeded(3));
    q.set(mk(1, 2, 3, 4, 5), 2);
    q.next();                                 // 3 is current
    q.setShuffle(true);
    expect(q.current?.id).toBe(3);
    expect([...ids(q)].sort()).toEqual([3, 4, 5]);
    q.setShuffle(false);
    expect(q.current?.id).toBe(3);
    expect(q.upcoming.map((t) => t.id)).toEqual([4, 5]);
    expect(q.shuffle).toBe(false);
  });
  test('append drops what is already there and mixes only the new ones when shuffled', () => {
    const q = new PlayQueue<{ id: number }>(seeded());
    q.set(mk(1, 2), 1);
    expect(q.append(mk(2, 3, 4, 3))).toBe(2);
    expect(q.upcoming.map((t) => t.id)).toEqual([2, 3, 4]);
    expect(q.append(mk(1, 2, 3, 4))).toBe(0);
  });
  test('listWith: the first list that holds the track, else the track alone', () => {
    const a = mk(1, 2), b = mk(3, 4);
    expect(listWith({ id: 3 }, a, undefined, b)).toEqual(b);
    expect(listWith({ id: 9 }, a, b)).toEqual([{ id: 9 }]);
    expect(listWith({ id: 1 }, a)).not.toBe(a);
  });
  test('empty queue', () => {
    const q = new PlayQueue<{ id: number }>();
    expect(q.isEmpty).toBe(true);
    expect(q.current).toBeNull();
    expect(q.next()).toBeNull();
    q.setShuffle(true);
    expect(q.shuffle).toBe(true);
  });
});

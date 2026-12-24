// 0.9.1: the queue screen's edits, "Play next" / "Add to queue" and repeat (the same cases as the Mac self-test queueEditCheck).
import { describe, expect, test } from 'vitest';
import { HISTORY_LIMIT, PlayQueue, QUEUE_TAIL_TEXT, followingRepeat, queueTail, storedRepeat, type Advance } from './queue';

type T = { id: number };
const mk = (...ids: number[]): T[] => ids.map((id) => ({ id }));
const seeded = (seed = 1) => () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647; };
const up = (q: PlayQueue<T>) => q.upcoming.map((t) => t.id);
const q123 = (start = 1, shuffle = false, random = seeded()) => { const q = new PlayQueue<T>(random); q.set(mk(1, 2, 3, 4, 5), start, shuffle); return q; };
const adv = (a: Advance<T>) => (a.kind === 'track' ? a.track.id : a.kind);
const keyOf = (q: PlayQueue<T>, id: number) => q.upcomingEntries.find((e) => e.track.id === id)!.key;

describe('repeat mode', () => {
  test('stored values; nonsense is off; the button goes off → list → track → off', () => {
    expect(storedRepeat('all')).toBe('all');
    expect(storedRepeat('one')).toBe('one');
    expect(storedRepeat('off')).toBe('off');
    expect(storedRepeat(null)).toBe('off');
    expect(storedRepeat('ALL')).toBe('off');
    expect(storedRepeat(1)).toBe('off');
    expect(followingRepeat('off')).toBe('all');
    expect(followingRepeat('all')).toBe('one');
    expect(followingRepeat('one')).toBe('off');
  });
  test('what the queue screen says comes after the list', () => {
    expect(QUEUE_TAIL_TEXT[queueTail('one', true)]).toBe('Повтор трека: текущий трек будет играть снова');
    expect(QUEUE_TAIL_TEXT[queueTail('all', false)]).toBe('Повтор списка: дальше список сначала');
    expect(QUEUE_TAIL_TEXT[queueTail('off', true)]).toBe('Потом похожие треки');
    expect(QUEUE_TAIL_TEXT[queueTail('off', false)]).toBe('Потом тишина');
  });
});

describe('Play next and Add to queue', () => {
  test('Play next goes right after the current track; Add to queue after what was added, before the rest of the list', () => {
    const q = q123();
    expect(q.insert({ id: 10 }, true)).toBe(true);
    expect(up(q)).toEqual([10, 2, 3, 4, 5]);
    q.insert({ id: 11 }, false);
    expect(up(q)).toEqual([10, 11, 2, 3, 4, 5]);
    q.insert({ id: 12 }, true);
    expect(up(q)).toEqual([12, 10, 11, 2, 3, 4, 5]);
    q.insert({ id: 13 }, false);
    expect(up(q)).toEqual([12, 10, 11, 13, 2, 3, 4, 5]);
    expect(q.upcomingEntries.slice(0, 4).every((e) => e.queued)).toBe(true);
    expect(q.upcomingEntries[4].queued).toBe(false);
  });
  test('a track already waiting is moved, not doubled; the current track stays where it is', () => {
    const q = q123();
    q.insert({ id: 4 }, true);
    expect(up(q)).toEqual([4, 2, 3, 5]);
    expect(q.upcomingEntries[0].source).toBe('list');
    q.insert({ id: 1 }, false);                         // the current track can be put in again: it plays once more later
    expect(up(q)).toEqual([4, 1, 2, 3, 5]);
    expect(q.current?.id).toBe(1);
  });
  test('with nothing playing nothing is put in', () => {
    const q = new PlayQueue<T>();
    expect(q.insert({ id: 1 }, true)).toBe(false);
    expect(q.isEmpty).toBe(true);
  });
  test('every place has its own key, also for the same track twice', () => {
    const q = q123();
    q.insert({ id: 1 }, true);
    const keys = q.entries.map((e) => e.key);
    expect(new Set(keys).size).toBe(keys.length);
  });
});

describe('editing the queue screen', () => {
  test('remove takes out a waiting place only; a removed list track does not come back with shuffle off', () => {
    const q = q123(2);
    expect(q.remove(q.currentEntry!.key)).toBe(false);
    expect(q.remove(q.entries[0].key)).toBe(false);     // a played place
    expect(q.remove(keyOf(q, 4))).toBe(true);
    expect(up(q)).toEqual([3, 5]);
    q.setShuffle(true);
    q.setShuffle(false);
    expect(up(q)).toEqual([3, 5]);
    expect(q.remove(999)).toBe(false);
  });
  test('move: a waiting place goes to another place among the waiting ones', () => {
    const q = q123();
    expect(q.move(0, 2)).toBe(true);
    expect(up(q)).toEqual([3, 4, 2, 5]);
    q.move(3, 0);
    expect(up(q)).toEqual([5, 3, 4, 2]);
    q.move(1, 99);
    expect(up(q)).toEqual([5, 4, 2, 3]);
    expect(q.move(9, 0)).toBe(false);
    expect(q.move(-1, 0)).toBe(false);
    expect(q.move(0.5, 1)).toBe(false);
    expect(q.current?.id).toBe(1);
  });
  test('a click on a place makes it current; the ones jumped over count as played (Previous goes back to them)', () => {
    const q = q123();
    expect(q.jumpToEntry(keyOf(q, 4))?.id).toBe(4);
    expect(up(q)).toEqual([5]);
    expect(q.previous(0)).toEqual({ kind: 'track', track: { id: 3 } });
    expect(q.jumpToEntry(12345)).toBeNull();
  });
  test('Clear next: nothing waits, the rest of a list still loading is not added, similar tracks still are', () => {
    const q = q123(2);
    q.clearUpcoming();
    expect(up(q)).toEqual([]);
    expect(q.closed).toBe(true);
    expect(q.append(mk(6, 7))).toBe(0);
    expect(up(q)).toEqual([]);
    expect(q.appendRelated(mk(20))).toBe(1);
    expect(up(q)).toEqual([20]);
    q.set(mk(1, 2), 1);                                  // a new list opens the queue again
    expect(q.closed).toBe(false);
    expect(q.append(mk(3))).toBe(1);
  });
  test('more of the list goes before similar tracks waiting at the end; nothing the queue had comes twice', () => {
    const q = q123(4);
    q.appendRelated(mk(20, 21));
    q.append(mk(6, 2, 20, 7));
    expect(up(q)).toEqual([5, 6, 7, 20, 21]);
    expect(q.upcomingEntries.map((e) => e.source)).toEqual(['list', 'list', 'list', 'related', 'related']);
  });
});

describe('repeat', () => {
  test('off: the queue ends; one: the same track again (also at the end), Next still goes on', () => {
    const q = q123(4);
    expect(adv(q.advance())).toBe(5);
    expect(adv(q.advance())).toBe('none');
    q.setRepeat('one');
    expect(adv(q.advance())).toBe('again');
    expect(q.current?.id).toBe(5);
    expect(q.peekAdvance()?.id).toBe(5);
    q.jumpToEntry(q.entries[0].key);
    expect(q.next()?.id).toBe(2);                      // the user's Next is not held back
    expect(adv(q.advance())).toBe('again');
    expect(q.current?.id).toBe(2);
  });
  test('all: after the last track the list again, as many times as it takes; Next wraps too', () => {
    const q = q123(4);
    q.setRepeat('all');
    expect(adv(q.advance())).toBe(5);
    expect(q.peekAdvance()?.id).toBe(1);
    expect(adv(q.advance())).toBe(1);
    expect(up(q)).toEqual([2, 3, 4, 5]);
    for (const id of [2, 3, 4, 5]) expect(q.next()?.id).toBe(id);
    expect(q.next()?.id).toBe(1);
    expect(q.previous(0)).toEqual({ kind: 'track', track: { id: 5 } });   // Previous goes back over the wrap
  });
  test('the round is the list as shown: no tracks put in by hand, no similar ones, none taken out', () => {
    const q = q123();
    q.setRepeat('all');
    q.insert({ id: 10 }, true);
    q.remove(keyOf(q, 3));
    q.appendRelated(mk(20));
    const order: (number | string)[] = [];
    for (let i = 0; i < 6; i++) order.push(adv(q.advance()));
    expect(order).toEqual([10, 2, 4, 5, 20, 1]);
    expect(up(q)).toEqual([2, 4, 5]);
  });
  test('a round of one track: the same track again, not a new start', () => {
    const q = new PlayQueue<T>();
    q.set(mk(7), 7);
    q.setRepeat('all');
    expect(q.peekAdvance()?.id).toBe(7);
    expect(adv(q.advance())).toBe('again');
    expect(adv(q.advance())).toBe('again');
    expect(q.next()?.id).toBe(7);
  });
  test('a track put in by hand plays once; the round goes back to the list track', () => {
    const q = new PlayQueue<T>();
    q.set(mk(1), 1);
    q.clearUpcoming();
    q.setRepeat('all');
    q.insert({ id: 9 }, true);
    expect(adv(q.advance())).toBe(9);
    expect(adv(q.advance())).toBe(1);                  // the round started with track 1
  });
  test('shuffle with repeat: every round has every track once, mixed anew, not starting with the one that just played; the peek is what comes', () => {
    const q = q123(1, true, seeded(7));
    q.setRepeat('all');
    const rounds: number[][] = [];
    let round = [q.current!.id];
    for (let i = 0; i < 5 * 6; i++) {
      const peek = q.peekAdvance()!.id;
      const a = q.advance();
      expect(a.kind).toBe('track');
      const id = (a as { track: T }).track.id;
      expect(id).toBe(peek);
      if (round.length === 5) { expect(id).not.toBe(round[4]); rounds.push(round); round = []; }
      round.push(id);
    }
    for (const r of rounds) expect([...r].sort()).toEqual([1, 2, 3, 4, 5]);
    expect(new Set(rounds.map((r) => r.join())).size).toBeGreaterThan(1);
  });
  const roundOf = (q: PlayQueue<T>, n: number) => {        // the next whole round, after what still waits
    while (q.hasNext) q.advance();
    return Array.from({ length: n }, () => adv(q.advance()));
  };
  test('shuffle switched off in the middle: the round is still the whole list, in its own order', () => {
    const q = q123(3, true);
    q.setRepeat('all');
    q.setShuffle(false);
    expect(up(q)).toEqual([4, 5]);
    expect(roundOf(q, 6)).toEqual([1, 2, 3, 4, 5, 1]);
    const later = q123(3, true);                           // some shuffled tracks have played, one waits by hand
    later.setRepeat('all');
    later.next();
    later.insert(later.upcoming[1], true);
    later.setShuffle(false);
    expect([...roundOf(later, 5)].sort()).toEqual([1, 2, 3, 4, 5]);
    const again = q123(3, true);                           // and mixed again: nothing is lost
    again.setRepeat('all');
    again.setShuffle(false);
    again.setShuffle(true);
    expect([...roundOf(again, 5)].sort()).toEqual([1, 2, 3, 4, 5]);
  });
  test('shuffle switched off: the next round goes in the list order, and a drag in it is kept for the one after', () => {
    const q = q123(5, true);                               // 5 has played out of turn
    q.setRepeat('all');
    while (q.current!.id !== 2) q.next();
    q.setShuffle(false);
    expect(roundOf(q, 6)).toEqual([1, 2, 3, 4, 5, 1]);
    q.move(3, 0);
    expect(roundOf(q, 5)).toEqual([1, 5, 2, 3, 4]);
  });
  test('a track taken out stays out of the later rounds, with shuffle off too', () => {
    const q = q123(1);
    q.setRepeat('all');
    q.remove(keyOf(q, 4));
    expect(roundOf(q, 1)).toEqual([1]);
    q.setShuffle(true);
    q.setShuffle(false);
    expect(up(q)).toEqual([2, 3, 5]);
    expect(roundOf(q, 5)).toEqual([1, 2, 3, 5, 1]);
  });
  test('Back over the start of the round and then an edit: the next round loses no track', () => {
    const back = () => { const q = q123(1); q.setRepeat('all'); roundOf(q, 1); q.previous(0); q.previous(0); return q; };
    const gone = back();
    expect(gone.current?.id).toBe(4);
    gone.remove(gone.upcomingEntries[0].key);              // the 5 played in the round before
    expect([...roundOf(gone, 4)].sort()).toEqual([1, 2, 3, 4]);
    const moved = back();
    moved.move(1, 0);
    expect([...roundOf(moved, 5)].sort()).toEqual([1, 2, 3, 4, 5]);
    const put = back();
    put.insert({ id: 9 }, true);
    expect([...roundOf(put, 5)].sort()).toEqual([1, 2, 3, 4, 5]);
    const mixed = back();
    mixed.setShuffle(true);
    expect([...roundOf(mixed, 5)].sort()).toEqual([1, 2, 3, 4, 5]);
    const cleared = back();
    cleared.clearUpcoming();
    expect(adv(cleared.advance())).toBe('again');          // only the current one is left
  });
  test('the played places kept for Previous are bounded, however many rounds play', () => {
    const q = new PlayQueue<T>(seeded());
    q.set(Array.from({ length: 1200 }, (_, i) => ({ id: i + 1 })), 1);
    q.setRepeat('all');
    for (let i = 0; i < 2500; i++) q.advance();
    expect(q.entries.length).toBeLessThanOrEqual(HISTORY_LIMIT + 1200);
    expect(q.current?.id).toBe((2500 % 1200) + 1);
    expect(q.previous(0).kind).toBe('track');
  });
});

describe('a big list', () => {
  test('5000 tracks: opening, more batches, edits and a whole round stay fast', () => {
    const t0 = performance.now();
    const q = new PlayQueue<T>(seeded());
    q.set(Array.from({ length: 50 }, (_, i) => ({ id: i + 1 })), 1, true);
    for (let b = 1; b < 100; b++) q.append(Array.from({ length: 50 }, (_, i) => ({ id: b * 50 + i + 1 })));
    expect(q.upcoming.length).toBe(4999);
    q.setRepeat('all');
    for (let i = 0; i < 200; i++) { q.insert({ id: 90_000 + i }, i % 2 === 0); q.move(i % 50, (i * 7) % 100); }
    for (let i = 0; i < 300; i++) q.peekAdvance();
    for (let i = 0; i < 5300; i++) q.advance();
    expect(performance.now() - t0).toBeLessThan(1500);
  });
});

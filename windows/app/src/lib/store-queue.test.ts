// 0.9.1: repeat, the queue screen and "Play next" / "Add to queue" in the player store, the own player's transport and the
// queue screen's arithmetic.
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { NO_QUEUE, PlayerStore, type KeyValue, type Transport } from './store';
import { EMPTY_STATE, type SiteState } from './player';
import type { Track } from './models';
import type { Opened, Resolver } from './native/open';
import { NativeTransport } from './native/transport';
import { FakeApi, FakeEngine, track as nativeTrack } from './native/testkit';
import { dropTarget, queueItems, upcomingLabel, visibleRange, type QueueItem } from './queueView';
import type { QueueEntry } from './native/queue';

class FakeTransport implements Transport {
  calls: { name: string; args?: unknown[] }[] = [];
  private cbs = new Set<(m: unknown) => void>();
  active = false;
  native = { active: () => this.active };
  call(name: string, args?: unknown[]) { this.calls.push({ name, args }); return Promise.resolve(); }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  named(n: string) { return this.calls.filter((c) => c.name === n); }
}
function mem(init: Record<string, string> = {}): KeyValue & { data: Record<string, string> } {
  const data: Record<string, string> = { ...init };
  return { data, get: (k) => (k in data ? data[k] : null), set: (k, v) => { data[k] = v; } };
}
const state = (o: Partial<SiteState> = {}): SiteState => ({ ...EMPTY_STATE, title: 'Song', artist: 'Art', duration: 120, position: 5, canShuffle: true, ...o });
const tr = (id: number) => ({ id, title: `T${id}`, artist: 'A', durationMs: 1000, permalinkUrl: `https://soundcloud.com/a/t${id}` }) as never as Track;
const flushAll = async () => { for (let i = 0; i < 30; i++) await Promise.resolve(); };

let t: FakeTransport, kv: ReturnType<typeof mem>, s: PlayerStore;
beforeEach(() => { vi.useFakeTimers(); t = new FakeTransport(); kv = mem(); s = new PlayerStore(t, kv); });
afterEach(() => { s.dispose(); vi.useRealTimers(); });

describe('repeat in the store', () => {
  test('off at first; the button goes list → track → off, each step saved and sent', () => {
    expect(s.getView().repeatWanted).toBe('off');
    expect(t.named('setRepeat')).toEqual([{ name: 'setRepeat', args: ['off'] }]);       // told at the start
    s.cycleRepeat();
    expect(s.getView().repeatWanted).toBe('all');
    expect(kv.data['sq.repeat']).toBe('all');
    s.cycleRepeat();
    expect(kv.data['sq.repeat']).toBe('one');
    s.cycleRepeat();
    expect(kv.data['sq.repeat']).toBe('off');
    expect(t.named('setRepeat').map((c) => c.args![0])).toEqual(['off', 'all', 'one', 'off']);
  });
  test('kept between launches; nonsense in the storage is off', () => {
    s.dispose();
    const t2 = new FakeTransport();
    s = new PlayerStore(t2, mem({ 'sq.repeat': 'one' }));
    expect(s.getView().repeatWanted).toBe('one');
    expect(t2.named('setRepeat')).toEqual([{ name: 'setRepeat', args: ['one'] }]);
    s.dispose();
    s = new PlayerStore(new FakeTransport(), mem({ 'sq.repeat': 'twice' }));
    expect(s.getView().repeatWanted).toBe('off');
  });
  test('the media keys still change the track with repeat one', () => {
    s.setRepeat('one');
    t.active = true;
    t.emit(state({ playing: true }));
    s.systemKey('next');
    s.systemKey('previous');
    expect(t.named('command').map((c) => c.args![0])).toEqual(['next', 'previous']);
  });
});

describe('the queue screen in the store', () => {
  test('opens only with a track, and closes when the track is gone', () => {
    s.toggleQueue();
    expect(s.getView().queueOpen).toBe(false);
    t.emit(state());
    s.toggleQueue();
    expect(s.getView().queueOpen).toBe(true);
    s.toggleQueue();
    expect(s.getView().queueOpen).toBe(false);
    s.toggleQueue();
    t.emit(state({ title: '' }));
    expect(s.getView().queueOpen).toBe(false);
    t.emit(state());
    s.toggleQueue(); s.closeQueue();
    expect(s.getView().queueOpen).toBe(false);
  });
  test('takes the queue the own player sends and tells the screen', () => {
    let told = 0;
    s.subscribeQueue(() => told++);
    const q = { current: null, upcoming: [{ key: 1, track: tr(1), source: 'list', queued: false }], repeat: 'all', continues: true };
    t.emit({ queue: q });
    expect(s.getQueue()).toBe(q);
    expect(told).toBe(1);
    t.emit({ queue: null });
    expect(s.getQueue()).toBe(NO_QUEUE);
    t.emit({ queue: { upcoming: 'x' } });
    expect(s.getQueue()).toBe(NO_QUEUE);
  });
  test('Play next / Add to queue: with a session they go into the queue with a short message', () => {
    t.active = true;
    t.emit(state());
    s.enqueue(tr(5), true);
    s.enqueue(tr(6), false);
    expect(t.named('enqueue').map((c) => [(c.args![0] as Track).id, c.args![1]])).toEqual([[5, true], [6, false]]);
    expect(s.getView().notice).toBe('В очереди: «T6»');
    vi.advanceTimersByTime(3100);
    expect(s.getView().notice).toBeNull();
    expect(t.named('playTracks')).toEqual([]);
  });
  test('with nothing playing the track just starts', () => {
    s.enqueue(tr(5), true);
    expect(t.named('enqueue')).toEqual([]);
    expect(t.named('playTracks').map((c) => [(c.args![0] as Track[]).map((x) => x.id), c.args![1]])).toEqual([[[5], 5]]);
    expect(s.getView().starting).toBe(true);
  });
  test('a click in the queue, remove, move and clear are sent; a move to the same place is not', () => {
    s.playQueued(7);
    expect(s.getView().skipping).toBe(true);
    s.removeQueued(8);
    s.moveQueued(2, 2);
    s.moveQueued(2, 0);
    s.clearUpcoming();
    expect(t.calls.filter((c) => /Queued|clearUpcoming/.test(c.name))).toEqual([
      { name: 'playQueued', args: [7] }, { name: 'removeQueued', args: [8] }, { name: 'moveQueued', args: [2, 0] }, { name: 'clearUpcoming', args: undefined },
    ]);
  });
  test('Clear next also stops the rest of a list that is still loading', async () => {
    let open: () => void = () => undefined;
    const gate = new Promise<void>((r) => { open = r; });
    const r: Resolver = {
      byUrl: async () => null,
      playlist: async () => ({ ids: Array.from({ length: 120 }, (_, i) => i + 1), full: [tr(1)] }) as Opened,
      tracks: async (ids: number[]) => { await gate; return ids.map(tr); },
    };
    s.useResolver(r);
    s.playList({ id: '1', isSystem: false });
    await flushAll();
    expect(t.named('playTracks')).toHaveLength(1);
    s.clearUpcoming();
    open();
    await flushAll();
    expect(t.named('appendTracks')).toEqual([]);
  });
  test('the sleep timer "until the end of the track" holds the end; minutes do not', () => {
    t.emit(state({ playing: true, duration: 200, position: 10 }));
    expect(s.sleepHoldsEnd()).toBe(false);
    s.sleepStart({ kind: 'minutes', minutes: 15 });
    expect(s.sleepHoldsEnd()).toBe(false);
    s.sleepStart({ kind: 'endOfTrack' });
    expect(s.sleepHoldsEnd()).toBe(true);
    s.sleepCancel();
    expect(s.sleepHoldsEnd()).toBe(false);
  });
});

describe('the own player transport', () => {
  const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };
  class Inner implements Transport {
    calls: string[] = [];
    call(name: string) { this.calls.push(name); return Promise.resolve(); }
    onMessage() { return () => undefined; }
  }
  test('repeat chosen before anything plays is used by the player when it starts; the new calls never reach the site', async () => {
    const inner = new Inner(), eng = new FakeEngine(), api = new FakeApi();
    let hold = false;
    const nt = new NativeTransport(inner, { engine: eng, api: () => api, stopAtEnd: () => hold });
    const seen: unknown[] = [];
    nt.onMessage((m) => seen.push(m));
    inner.calls.length = 0;
    await nt.call('setRepeat', ['one']);
    await nt.call('enqueue', [nativeTrack(5), true, false]);            // nothing plays: it starts
    await flush();
    eng.emit('loading'); eng.emit('playing', 1, 200);
    await flush();
    expect(nt.native.active()).toBe(true);
    eng.emit('ended', 200, 200);
    await flush();
    expect(eng.count('play')).toBe(1);                                  // repeat one: played again in place
    expect(eng.loads).toHaveLength(1);
    await nt.call('enqueue', [nativeTrack(6), false]);
    const q = seen.filter((m): m is { queue: { upcoming: QueueEntry<Track>[] } } => typeof m === 'object' && m !== null && 'queue' in m).at(-1)!.queue;
    expect(q.upcoming.map((e) => e.track.id)).toEqual([6]);
    await nt.call('moveQueued', [0, 0]);
    await nt.call('removeQueued', [q.upcoming[0].key]);
    await nt.call('playQueued', [999]);
    await nt.call('clearUpcoming');
    hold = true;                                                         // the sleep timer reaches the player through the transport
    eng.emit('ended', 200, 200);
    await flush();
    expect(eng.count('play')).toBe(1);
    expect(inner.calls).toEqual([]);
    nt.dispose();
  });
});

describe('the queue screen arithmetic', () => {
  const e = (key: number, source: QueueEntry<Track>['source'] = 'list'): QueueEntry<Track> => ({ key, track: tr(key), source, queued: false });
  test('a divider before the first similar track only', () => {
    expect(queueItems({ upcoming: [e(1), e(2)] }).map((x) => x.kind)).toEqual(['entry', 'entry']);
    const items = queueItems({ upcoming: [e(1), e(2, 'related'), e(3, 'related')] });
    expect(items.map((x) => (x.kind === 'entry' ? x.index : 'd'))).toEqual([0, 'd', 1, 2]);
    expect(queueItems({ upcoming: [e(1, 'related')] }).map((x) => x.kind)).toEqual(['divider', 'entry']);
  });
  test('only the rows in sight are drawn, with a few more around', () => {
    expect(visibleRange(0, 520, 52, 5000, 6)).toEqual({ start: 0, end: 17 });
    expect(visibleRange(52 * 2500, 520, 52, 5000, 6)).toEqual({ start: 2494, end: 2517 });
    expect(visibleRange(52 * 4999, 520, 52, 5000, 6)).toEqual({ start: 4993, end: 5000 });
    expect(visibleRange(-100, 520, 52, 3, 6)).toEqual({ start: 0, end: 3 });
    expect(visibleRange(0, 520, 52, 0)).toEqual({ start: 0, end: 0 });
  });
  test('a dragged row lands after every row whose middle is above the pointer', () => {
    const items: QueueItem[] = queueItems({ upcoming: [e(1), e(2), e(3), e(4)] });
    const H = 52;
    expect(dropTarget(items, 0, 10, H)).toBe(0);                     // still at the top
    expect(dropTarget(items, 0, H * 1.6, H)).toBe(1);                // past the middle of the second row
    expect(dropTarget(items, 0, H * 2.4, H)).toBe(1);
    expect(dropTarget(items, 0, H * 9, H)).toBe(3);                  // below the list: last
    expect(dropTarget(items, 3, 0, H)).toBe(0);
    expect(dropTarget(items, 3, H * 1.6, H)).toBe(2);
    const withDivider = queueItems({ upcoming: [e(1), e(2, 'related'), e(3, 'related')] });   // rows: 1, divider, 2, 3
    expect(dropTarget(withDivider, 0, H * 2.6, H)).toBe(1);          // past track 2: the divider is not a place
    expect(dropTarget(withDivider, 3, H * 1.4, H)).toBe(1);
  });
  test('"Далее: N" in Russian', () => {
    expect([1, 2, 5, 11, 21, 22, 25, 111].map(upcomingLabel)).toEqual(['Далее: 1 трек', 'Далее: 2 трека', 'Далее: 5 треков', 'Далее: 11 треков', 'Далее: 21 трек', 'Далее: 22 трека', 'Далее: 25 треков', 'Далее: 111 треков']);
  });
});

import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { RemotePlayer, applyMiniCommand, loadMiniSettings, parseMiniCommand, relayBars, parseMiniBars, relaySnapshots, saveMiniSettings, snapshotOf, type MiniCommand, type MiniSnapshot } from './mini';
import { PlayerStore, type KeyValue, type Transport } from './store';
import { NO_FLOW } from './flow';
import { EMPTY_STATE, type SiteState } from './player';

function mem(): KeyValue & { data: Record<string, string> } {
  const data: Record<string, string> = {};
  return { data, get: (k) => (k in data ? data[k] : null), set: (k, v) => { data[k] = v; } };
}

describe('commands from the small window', () => {
  test('the allowed ones pass', () => {
    const ok: MiniCommand[] = [
      { name: 'togglePlay' }, { name: 'next' }, { name: 'previous' }, { name: 'toggleLike' }, { name: 'sleepCancel' },
      { name: 'seek', fraction: 0 }, { name: 'seek', fraction: 0.5 }, { name: 'seek', fraction: 1 },
      { name: 'sleep', mode: { kind: 'endOfTrack' } }, { name: 'sleep', mode: { kind: 'minutes', minutes: 45 } },
    ];
    for (const c of ok) expect(parseMiniCommand(JSON.parse(JSON.stringify(c)))).toEqual(c);
  });
  test('anything else is refused, and extra fields are dropped', () => {
    const bad = [
      null, 1, 'next', {}, { name: 'playUrl', args: ['https://x'] }, { name: 'setVolume' }, { name: 'seek' }, { name: 'seek', fraction: 2 },
      { name: 'seek', fraction: -0.1 }, { name: 'seek', fraction: '0.5' }, { name: 'seek', fraction: Number.NaN },
      { name: 'sleep' }, { name: 'sleep', mode: { kind: 'minutes', minutes: 7 } }, { name: 'sleep', mode: { kind: 'minutes', minutes: '15' } },
      { name: 'sleep', mode: { kind: 'forever' } }, { name: 'constructor' }, { name: '__proto__' },
    ];
    for (const b of bad) expect(parseMiniCommand(b), JSON.stringify(b)).toBe(null);
    expect(parseMiniCommand({ name: 'next', evil: 'x' })).toEqual({ name: 'next' });
  });
});

describe('the main window side', () => {
  class FakeTransport implements Transport {
    calls: { name: string; args?: unknown[] }[] = [];
    private cbs = new Set<(m: unknown) => void>();
    call(name: string, args?: unknown[]) { this.calls.push({ name, args }); return Promise.resolve(); }
    onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
    emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  }
  const track = (o: Partial<SiteState> = {}): SiteState => ({ ...EMPTY_STATE, title: 'Song', artist: 'Art', url: 'https://soundcloud.com/a/song', duration: 120, position: 5, canLike: true, ...o });
  let t: FakeTransport, s: PlayerStore;
  beforeEach(() => { vi.useFakeTimers(); t = new FakeTransport(); s = new PlayerStore(t, mem()); });
  afterEach(() => { s.dispose(); vi.useRealTimers(); });

  test('commands run on the player like its own buttons', () => {
    t.emit(track({ playing: true }));
    applyMiniCommand(s, { name: 'togglePlay' });
    applyMiniCommand(s, { name: 'next' });
    applyMiniCommand(s, { name: 'seek', fraction: 0.25 });
    applyMiniCommand(s, { name: 'toggleLike' });
    expect(t.calls.filter((c) => c.name !== 'setVolume' && c.name !== 'setRepeat').map((c) => [c.name, c.args])).toEqual([
      ['command', ['pause']], ['command', ['next']], ['seekTo', [0.25]], ['toggleLike', undefined],
    ]);
    applyMiniCommand(s, { name: 'sleep', mode: { kind: 'minutes', minutes: 30 } });
    expect(s.getSleep().label).toBe('30 м');
    applyMiniCommand(s, { name: 'sleepCancel' });
    expect(s.getSleep().mode).toBe(null);
  });
  test('the change of a track reaches the small window before the track, as it is', () => {
    const remote = new RemotePlayer(() => undefined, { ...s.getView() }), order: string[] = [];
    t.emit(track({ title: 'Old', url: 'https://soundcloud.com/a/old', playing: true }));
    const stop = relaySnapshots(s, (snap) => remote.receive(JSON.parse(JSON.stringify(snap)) as MiniSnapshot));
    vi.advanceTimersByTime(1000);
    remote.subscribeFlow(() => order.push(`flow ${remote.getFlow().wave?.id ?? 0}, shows ${remote.getView().track.title}`));
    remote.subscribeView(() => order.push(remote.getView().track.title));
    t.emit({ flow: { kind: 'began', seconds: 4, tail: 4 } });
    t.emit(track({ title: 'New', url: 'https://soundcloud.com/a/new', playing: true }));
    vi.advanceTimersByTime(1000);
    expect(order[0]).toBe('flow 1, shows Old');
    expect(order).toContain('New');
    expect(remote.getFlow()).toEqual(s.getFlow());
    const n = order.length;
    t.emit(track({ title: 'New', url: 'https://soundcloud.com/a/new', playing: true, position: 7 }));
    vi.advanceTimersByTime(1000);
    expect(order.slice(n).filter((x) => x.startsWith('flow'))).toEqual([]);           // the clock alone does not stir the pictures
    stop();
  });
  test('the small window gets a snapshot at once and after each change, and none after the stop', () => {
    const got: MiniSnapshot[] = [];
    const stop = relaySnapshots(s, (x) => got.push(x));
    expect(got).toHaveLength(1);
    t.emit(track());
    expect(got.at(-1)!.view.track.title).toBe('Song');
    expect(got.at(-1)!.canSleepWithTrack).toBe(true);
    s.sleepStart({ kind: 'minutes', minutes: 15 });
    expect(got.at(-1)!.sleep.label).toBe('15 м');
    stop();
    const n = got.length;
    t.emit(track({ position: 9 }));
    expect(got).toHaveLength(n);
  });
});

describe('the small window side', () => {
  const empty = { ...snapshotOfEmpty() };
  function snapshotOfEmpty(): MiniSnapshot {
    const s = new PlayerStore({ call: () => Promise.resolve(), onMessage: () => () => undefined }, mem());
    const x = snapshotOf(s);
    s.dispose();
    return x;
  }
  test('commands go out; snapshots redraw only what changed', () => {
    const sent: MiniCommand[] = [];
    const r = new RemotePlayer((c) => sent.push(c), empty.view);
    expect(r.ready).toBe(false);
    let views = 0, clocks = 0, sleeps = 0;
    r.subscribeView(() => views++); r.subscribeClock(() => clocks++); r.subscribeSleep(() => sleeps++);
    const a: MiniSnapshot = { ...empty, view: { ...empty.view, hasTrack: true, track: { ...empty.view.track, title: 'A' } }, clock: { position: 1, at: 10, duration: 100, playing: true } };
    r.receive(a);
    expect([r.ready, views, clocks, sleeps]).toEqual([true, 1, 1, 0]);
    r.receive({ ...a, view: JSON.parse(JSON.stringify(a.view)), clock: { ...a.clock, position: 2, at: 1010 } });   // only the position moved
    expect([views, clocks, sleeps]).toEqual([1, 2, 0]);
    r.receive({ ...a, clock: { ...a.clock, position: 2, at: 1010 }, sleep: { mode: { kind: 'minutes', minutes: 15 }, label: '15 м' }, canSleepWithTrack: true });
    expect([views, clocks, sleeps]).toEqual([1, 2, 1]);
    expect(r.getSleep().label).toBe('15 м');
    expect(r.canSleepWithTrack()).toBe(true);
    r.togglePlay(); r.seek(1.7); r.sleepStart({ kind: 'endOfTrack' }); r.sleepCancel();
    expect(sent).toEqual([{ name: 'togglePlay' }, { name: 'seek', fraction: 1 }, { name: 'sleep', mode: { kind: 'endOfTrack' } }, { name: 'sleepCancel' }]);
    for (const c of sent) expect(parseMiniCommand(c)).toEqual(c);           // everything it sends is accepted by the main window
  });
});

describe('settings', () => {
  test('on top and the shortcut are on until turned off', () => {
    const kv = mem();
    expect(loadMiniSettings(kv)).toEqual({ onTop: true, hotkey: true });
    saveMiniSettings(kv, { onTop: false, hotkey: true });
    expect(loadMiniSettings(kv)).toEqual({ onTop: false, hotkey: true });
    saveMiniSettings(kv, { onTop: true, hotkey: false });
    expect(loadMiniSettings(kv)).toEqual({ onTop: true, hotkey: false });
  });
});

describe('the waveform for the small window', () => {
  const flush = () => new Promise((r) => setTimeout(r, 0));
  test('is sent once for every track, and only for the one that still plays', async () => {
    let view = { track: { url: 'a' } }; const subs = new Set<() => void>(), sent: unknown[] = [], late: Record<string, (b: number[]) => void> = {};
    const p = { getView: () => view as never, subscribeView: (f: () => void) => { subs.add(f); return () => { subs.delete(f); }; } };
    const go = (url: string) => { view = { track: { url } }; subs.forEach((f) => f()); };
    const stop = relayBars(p, (u) => new Promise((r) => { late[u] = r; }), (b) => sent.push(b));
    late.a([0.123456, 1]); await flush();
    expect(sent).toEqual([{ url: 'a', bars: [0.12, 1] }]);
    go('a'); go('b'); go('c'); late.b([1]); late.c([0.5]); await flush();
    expect(sent.slice(1)).toEqual([{ url: 'c', bars: [0.5] }]);
    go('d'); stop(); late.d([1]); await flush();
    expect(sent).toHaveLength(2); expect(subs.size).toBe(0);
  });
  test('of the track that a crossfade brings goes ahead, once', async () => {
    let view = { track: { url: 'a' } }, flow = { ...NO_FLOW }; const subs = new Set<() => void>(), sent: string[] = [];
    const on = (f: () => void) => { subs.add(f); return () => { subs.delete(f); }; }, tell = () => { subs.forEach((f) => f()); };
    const stop = relayBars({ getView: () => view as never, subscribeView: on, getFlow: () => flow, subscribeFlow: on }, () => Promise.resolve([1]), (b) => sent.push(b.url));
    flow = { ...NO_FLOW, coming: { url: 'b', artwork: '' } }; tell(); await flush();
    expect(sent).toEqual(['a', 'b']);
    flow = { ...NO_FLOW }; subs.forEach((f) => f());          // it has begun, the page does not know the track yet
    view = { track: { url: 'b' } }; tell(); await flush();
    expect(sent.filter((x) => x === 'b')).toHaveLength(1);
    stop(); expect(subs.size).toBe(0);
  });
  test('is checked on arrival', () => {
    expect(parseMiniBars({ url: 'a', bars: [0, 0.5] })).toEqual({ url: 'a', bars: [0, 0.5] });
    for (const bad of [null, 'x', {}, { url: 1, bars: [] }, { url: 'a', bars: 'x' }, { url: 'a', bars: [NaN] }, { url: 'a', bars: ['1'] }, { url: 'a', bars: Array(3000).fill(0) }]) expect(parseMiniBars(bad)).toBeNull();
  });
});

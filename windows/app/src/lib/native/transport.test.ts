import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { EMPTY_STATE, type SiteState } from '../player';
import { PlayerStore, type KeyValue, type Transport } from '../store';
import { NativeTransport } from './transport';
import { FakeApi, FakeEngine, track } from './testkit';

class Inner implements Transport {
  calls: { name: string; args?: unknown[] }[] = [];
  private cbs = new Set<(m: unknown) => void>();
  call(name: string, args?: unknown[]) { this.calls.push({ name, args }); return Promise.resolve(); }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  names() { return this.calls.map((c) => c.name); }
}
const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };
const siteState = (o: Partial<SiteState> = {}): SiteState => ({ ...EMPTY_STATE, title: 'Site song', duration: 100, position: 1, ...o });
const list = [track(1), track(2)];

let inner: Inner, eng: FakeEngine, nt: NativeTransport, seen: unknown[], clock: { t: number };
beforeEach(() => {
  vi.useFakeTimers();
  inner = new Inner(); eng = new FakeEngine(); seen = []; clock = { t: 100_000 };
  nt = new NativeTransport(inner, { engine: eng, api: () => new FakeApi(), now: () => clock.t });
  nt.onMessage((m) => seen.push(m));
});
afterEach(() => { nt.dispose(); vi.useRealTimers(); });

const titles = () => seen.filter((m) => typeof (m as SiteState).title === 'string').map((m) => (m as SiteState).title);

describe('the own player is the only player (0.8.0)', () => {
  test('the site is told to keep its own sound at zero from the start', () => {
    expect(inner.calls).toEqual([{ name: 'setVolume', args: [0, true] }]);
  });
  test('the site state never reaches the bar, API answers do; start results only come from the own player', async () => {
    inner.emit(siteState());
    inner.emit({ apiResult: 'r1', i: 0, n: 1, data: '{}' });
    inner.emit({ playResult: 'not_started' });
    expect(titles()).toEqual([]);
    expect(seen).toEqual([{ apiResult: 'r1', i: 0, n: 1, data: '{}' }]);
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    eng.emit('loading'); eng.emit('playing', 1, 200);
    expect(titles().at(-1)).toBe('Track 1');
    expect(seen).toContainEqual({ playResult: 'started' });
  });
  test('when the site starts playing (Play pressed in its window) it is paused and silenced at once, at most every 2 s', () => {
    inner.calls.length = 0;
    inner.emit(siteState({ playing: true }));
    expect(inner.calls).toEqual([{ name: 'command', args: ['pause'] }, { name: 'setVolume', args: [0, true] }]);
    inner.emit(siteState({ playing: true }));
    expect(inner.calls).toHaveLength(2);
    clock.t += 2000;
    inner.emit(siteState({ playing: true }));
    expect(inner.calls).toHaveLength(4);
    inner.emit(siteState({ playing: false }));
    expect(inner.calls).toHaveLength(4);
  });
  test('player calls never reach the site, with or without a track', async () => {
    inner.calls.length = 0;
    for (const [n, a] of [['command', ['toggle']], ['command', ['next']], ['seekTo', [0.5]], ['setShuffle', [true]], ['toggleLike', undefined], ['resend', undefined], ['setVolume', [0.3, false]], ['appendTracks', [[track(5)]]]] as const) {
      await nt.call(n, a as unknown[] | undefined);
    }
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    eng.emit('loading'); eng.emit('playing', 5, 200);
    await nt.call('command', ['pause']);
    await nt.call('seekTo', [0.5]);
    await nt.call('command', ['next']);
    await flush();
    expect(inner.calls).toEqual([]);
    expect(eng.count('pause')).toBe(1);
    expect(eng.seeks).toEqual([100]);
    expect(eng.loads).toHaveLength(2);
  });
  test('other calls (the site API) still go to the site', async () => {
    inner.calls.length = 0;
    await nt.call('apiGet', ['r1', '/me']);
    expect(inner.calls).toEqual([{ name: 'apiGet', args: ['r1', '/me'] }]);
  });
  test('a track the own player cannot play is skipped, the site is not asked', async () => {
    const api = new FakeApi();
    api.presets = [{ preset: 'mp3_1_0', protocol: 'progressive', mime: 'audio/mpeg' }];
    nt.dispose();
    nt = new NativeTransport(inner, { engine: eng, api: () => api });
    nt.onMessage((m) => seen.push(m));
    inner.calls.length = 0;
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    expect(inner.names()).not.toContain('playUrl');
    expect(seen.some((m) => /Не удалось сыграть «Track 1»/.test((m as { notice?: string }).notice ?? ''))).toBe(true);
  });
  test('the volume is remembered for the own player created later', async () => {
    await nt.call('setVolume', [0.3, false]);
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    expect(eng.volumes).toContain(0.3);
    await nt.call('setVolume', [0.5, true]);
    expect(eng.volumes.at(-1)).toBe(0);
  });
  test('the heart and the queue top-up reach the own player', async () => {
    const api = new FakeApi();
    nt.dispose();
    nt = new NativeTransport(inner, { engine: eng, api: () => api });
    nt.onMessage((m) => seen.push(m));
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    inner.calls.length = 0;
    await nt.call('toggleLike');
    await flush();
    expect(api.writes).toEqual([{ kind: 'like', userId: 777, trackId: 1, on: true }]);
    await nt.call('appendTracks', [[track(7)]]);
    eng.emit('loading'); eng.emit('playing', 1, 200);
    await nt.call('command', ['next']); await flush(); eng.emit('loading');
    await nt.call('command', ['next']); await flush();
    expect(eng.loads.at(-1)!.url).toContain('/7/');
    expect(inner.calls).toEqual([]);
    expect(seen.some((m) => (m as SiteState).canLike === true)).toBe(true);
  });
  test('says whether the own player is the one playing, for the tray and the media keys', async () => {
    expect(nt.native.active()).toBe(false);
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    expect(nt.native.active()).toBe(true);
    await nt.call('command', ['pause']);
    expect(nt.native.active()).toBe(true);                       // paused is still the own player
  });
  test('a media key reaches the own player end to end and never the site while it plays', async () => {
    const kv: KeyValue = { get: () => null, set: () => undefined };
    const s = new PlayerStore(nt, kv);
    s.playTracks(list[0], list);
    await flush();
    eng.emit('loading'); eng.emit('playing', 3, 200);
    s.systemKey('toggle');
    await flush();
    expect(eng.count('pause')).toBe(1);
    s.systemKey('play');
    await flush();
    expect(eng.count('play')).toBeGreaterThan(0);
    s.systemKey('next');
    await flush();
    expect(eng.loads.at(-1)!.url).toContain('/2/');
    expect(inner.names()).not.toContain('command');
    s.dispose();
  });
  test('a media key before anything was started does nothing (and asks nothing of the site)', async () => {
    const kv: KeyValue = { get: () => null, set: () => undefined };
    const s = new PlayerStore(nt, kv);
    inner.calls.length = 0;
    for (const k of ['toggle', 'play', 'next', 'previous'] as const) s.systemKey(k);
    await flush();
    expect(inner.calls.filter((c) => c.name !== 'setVolume')).toEqual([]);
    expect(eng.calls).toEqual([]);
    s.dispose();
  });
  test('the player store plays a list through it end to end', async () => {
    const kv: KeyValue = { get: () => null, set: () => undefined };
    const s = new PlayerStore(nt, kv);
    s.playTracks(list[1], list);
    expect(s.getView().starting).toBe(true);
    await flush();
    eng.emit('loading'); eng.emit('playing', 0.2, 200);
    expect(s.getView().starting).toBe(false);
    expect(s.getView().track).toMatchObject({ title: 'Track 2', playing: true });
    s.next();
    await flush();
    expect(eng.loads).toHaveLength(1);                           // Track 2 is the last of the list: nothing after it
    s.previous();
    await flush();
    expect(eng.seeks).toEqual([]);
    expect(eng.loads).toHaveLength(2);                           // 0.2 s in: the track before
    expect(eng.loads[1].url).toContain('/1/');
    s.dispose();
  });
});

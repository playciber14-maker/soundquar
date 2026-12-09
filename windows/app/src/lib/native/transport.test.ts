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

let inner: Inner, eng: FakeEngine, on: boolean, nt: NativeTransport, seen: unknown[];
beforeEach(() => {
  vi.useFakeTimers();
  inner = new Inner(); eng = new FakeEngine(); on = true; seen = [];
  nt = new NativeTransport(inner, { enabled: () => on, engine: eng, api: () => new FakeApi() });
  nt.onMessage((m) => seen.push(m));
});
afterEach(() => { nt.dispose(); vi.useRealTimers(); });

const titles = () => seen.filter((m) => typeof (m as SiteState).title === 'string').map((m) => (m as SiteState).title);

describe('the switch', () => {
  test('knows the setting at every start', () => {
    expect(nt.native.enabled()).toBe(true);
    on = false;
    expect(nt.native.enabled()).toBe(false);
  });
  test('site messages pass while the own player is idle', () => {
    inner.emit(siteState());
    inner.emit({ apiResult: 'r1', i: 0, n: 1, data: '{}' });
    expect(titles()).toEqual(['Site song']);
    expect(seen).toHaveLength(2);
  });
  test('while the own player is active, the site state is dropped but API answers still pass', async () => {
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    inner.emit(siteState({ title: 'Other', playing: true }));
    inner.emit({ apiResult: 'r1', i: 0, n: 1, data: '{}' });
    inner.emit({ playResult: 'started' });
    expect(titles()).toEqual(['Track 1']);
    expect(seen.some((m) => (m as { apiResult?: string }).apiResult === 'r1')).toBe(true);
    expect(seen.some((m) => (m as { playResult?: string }).playResult === 'started')).toBe(true);
  });
  test('commands go to the own player while it is active, and are not sent to the site', async () => {
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    eng.emit('loading'); eng.emit('playing', 5, 200);
    inner.calls.length = 0;
    await nt.call('command', ['pause']);
    await nt.call('seekTo', [0.5]);
    await nt.call('setShuffle', [true]);
    await nt.call('toggleLike');
    await nt.call('resend');
    await nt.call('command', ['next']);
    expect(inner.calls).toEqual([]);
    expect(eng.count('pause')).toBe(1);
    expect(eng.seeks).toEqual([100]);
    await flush();
    expect(eng.loads).toHaveLength(2);
  });
  test('commands go to the site when the own player is not active', async () => {
    await nt.call('command', ['pause']);
    await nt.call('seekTo', [0.5]);
    await nt.call('toggleLike');
    expect(inner.names()).toEqual(['command', 'seekTo', 'toggleLike']);
    expect(eng.calls).toEqual([]);
  });
  test('asking for an address stops the own player and the site plays it', async () => {
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    await nt.call('playUrl', ['https://soundcloud.com/a/b']);
    expect(inner.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/b'] });
    expect(eng.count('stop')).toBeGreaterThan(0);
    inner.emit(siteState({ title: 'From site' }));
    expect(titles().at(-1)).toBe('From site');
    await nt.call('command', ['pause']);
    expect(inner.names().at(-1)).toBe('command');
  });
  test('a track the own player cannot play is started on the site with its page address', async () => {
    const api = new FakeApi();
    api.presets = [{ preset: 'aac_160k', protocol: 'hls', snipped: true }];
    nt.dispose();
    nt = new NativeTransport(inner, { enabled: () => true, engine: eng, api: () => api });
    nt.onMessage((m) => seen.push(m));
    await nt.call('playTracks', [list, 2, false]);
    await flush();
    expect(inner.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/t2'] });
    inner.emit(siteState({ title: 'T2 from site' }));            // the site speaks again
    expect(titles().at(-1)).toBe('T2 from site');
  });
  test('the site is paused when the own player starts over it', async () => {
    inner.emit(siteState({ playing: true }));
    await nt.call('playTracks', [list, 1, false]);
    expect(inner.calls).toContainEqual({ name: 'command', args: ['pause'] });
    inner.calls.length = 0;
    inner.emit(siteState({ playing: false }));
    await nt.call('playTracks', [list, 2, false]);
    expect(inner.calls).toEqual([]);
  });
  test('volume goes to the site too, and is remembered for the own player created later', async () => {
    await nt.call('setVolume', [0.3, false]);
    expect(inner.calls).toEqual([{ name: 'setVolume', args: [0.3, false] }]);
    await nt.call('playTracks', [list, 1, false]);
    await flush();
    expect(eng.volumes).toContain(0.3);
    await nt.call('setVolume', [0.5, true]);
    expect(eng.volumes.at(-1)).toBe(0);
  });
  test('the heart and the queue top-up reach the own player', async () => {
    const api = new FakeApi();
    nt.dispose();
    nt = new NativeTransport(inner, { enabled: () => true, engine: eng, api: () => api });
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

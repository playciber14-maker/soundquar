import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { discordInfoOf, isValidClientId, loadDiscord, saveDiscord, syncDiscord } from './discord';
import { EMPTY_STATE, type SiteState } from './player';
import { PlayerStore, type KeyValue, type Transport } from './store';
import type { ClockState, PlayerView } from './store';

const mem = (): KeyValue => { const d: Record<string, string> = {}; return { get: (k) => (k in d ? d[k] : null), set: (k, v) => { d[k] = v; } }; };

describe('settings', () => {
  test('application ids are long numbers', () => {
    expect(isValidClientId('123456789012345678')).toBe(true);
    expect(isValidClientId(' 123456789012345678 ')).toBe(true);
    expect(isValidClientId('')).toBe(false);
    expect(isValidClientId('12ab')).toBe(false);
    expect(isValidClientId('https://discord.com/developers/applications')).toBe(false);
  });
  test('on by default with no id; the choice is remembered; broken storage is fine', () => {
    const kv = mem();
    expect(loadDiscord(kv)).toEqual({ enabled: true, clientId: '' });
    saveDiscord(kv, false, ' 123456789012345678 ');
    expect(loadDiscord(kv)).toEqual({ enabled: false, clientId: '123456789012345678' });
    const bad: KeyValue = { get: () => { throw new Error('x'); }, set: () => { throw new Error('x'); } };
    expect(loadDiscord(bad)).toEqual({ enabled: true, clientId: '' });
    expect(() => saveDiscord(bad, true, '1')).not.toThrow();
  });
});

const view = (o: Partial<PlayerView['track']> = {}, has = true): PlayerView => {
  const { position: _p, ...rest } = EMPTY_STATE;
  return { track: { ...rest, title: 'Song', artist: 'Art', artwork: 'https://i1.sndcdn.com/a.jpg', url: 'https://soundcloud.com/a/s', duration: 200, playing: true, ...o }, hasTrack: has, skipping: false, starting: false, notice: null, volume: 1, muted: false, shuffleWanted: false };
};
const clock = (o: Partial<ClockState> = {}): ClockState => ({ position: 30, at: 10_000, duration: 200, playing: true, ...o });

describe('discordInfoOf', () => {
  test('carries the track and counts the position up to now', () => {
    expect(discordInfoOf(view(), clock(), 15_000)).toMatchObject({ title: 'Song', artist: 'Art', url: 'https://soundcloud.com/a/s', position: 35, playing: true });
  });
  test('paused time does not run; no track gives an empty status', () => {
    expect(discordInfoOf(view({ playing: false }), clock({ playing: false }), 99_000).position).toBe(30);
    expect(discordInfoOf(view({}, false), clock(), 0).playing).toBe(false);
  });
});

describe('syncDiscord', () => {
  class T implements Transport { call() { return Promise.resolve(); } onMessage(cb: (m: unknown) => void) { this.cb = cb; return () => {}; } cb: (m: unknown) => void = () => {}; }
  let t: T, store: PlayerStore;
  const site = (o: Partial<SiteState> = {}): SiteState => ({ ...EMPTY_STATE, title: 'Song', artist: 'Art', duration: 120, position: 5, ...o });
  beforeEach(() => { vi.useFakeTimers(); vi.setSystemTime(new Date('2026-12-03T12:00:00Z')); t = new T(); store = new PlayerStore(t, mem()); });
  afterEach(() => { store.dispose(); vi.useRealTimers(); });

  test('sends at start, on a change, and every few seconds while playing', () => {
    const sent: string[] = [];
    t.cb(site({ playing: true }));
    const stop = syncDiscord(store, (i) => sent.push(`${i.title}:${i.playing}`), Date.now, 5000);
    expect(sent).toEqual(['Song:true']);
    t.cb(site({ playing: false })); t.cb(site({ playing: false }));
    expect(sent).toEqual(['Song:true', 'Song:false']);              // a change is sent once
    t.cb(site({ playing: true }));
    vi.advanceTimersByTime(10_500);
    expect(sent.filter((s) => s === 'Song:true').length).toBeGreaterThanOrEqual(4);
    stop();
    const n = sent.length;
    vi.advanceTimersByTime(20_000);
    expect(sent.length).toBe(n);
  });
});

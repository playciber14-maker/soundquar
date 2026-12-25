import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { PlayerStore, type KeyValue, type PlayDiag, type Transport } from './store';
import { flowProgress } from './flow';
import { EMPTY_STATE, type SiteState } from './player';
import type { Track } from './models';
import type { Opened, Resolver } from './native/open';

class FakeTransport implements Transport {
  calls: { name: string; args?: unknown[] }[] = [];
  private cbs = new Set<(m: unknown) => void>();
  fail = false;
  diags: PlayDiag[] = [];
  diag(d: PlayDiag) { this.diags.push(d); }
  call(name: string, args?: unknown[]) {
    this.calls.push({ name, args });
    return this.fail ? Promise.reject(new Error('x')) : Promise.resolve();
  }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  names() { return this.calls.map((c) => c.name); }
}
function mem(): KeyValue & { data: Record<string, string> } {
  const data: Record<string, string> = {};
  return { data, get: (k) => (k in data ? data[k] : null), set: (k, v) => { data[k] = v; } };
}
const track = (o: Partial<SiteState> = {}): SiteState =>
  ({ ...EMPTY_STATE, title: 'Song', artist: 'Art', duration: 120, position: 5, canLike: true, canShuffle: true, ...o });

let t: FakeTransport, kv: ReturnType<typeof mem>, s: PlayerStore;
beforeEach(() => { vi.useFakeTimers(); vi.setSystemTime(new Date('2026-12-02T12:00:00Z')); t = new FakeTransport(); kv = mem(); s = new PlayerStore(t, kv); });
afterEach(() => { s.dispose(); vi.useRealTimers(); });

describe('Play/Pause', () => {
  test('shows at once, and keeps the choice until the page agrees', () => {
    t.emit(track({ playing: false }));
    s.togglePlay();
    expect(s.getView().track.playing).toBe(true);
    expect(t.calls.at(-1)).toEqual({ name: 'command', args: ['play'] });
    t.emit(track({ playing: false }));                       // the page has not caught up yet
    expect(s.getView().track.playing).toBe(true);
    t.emit(track({ playing: true }));
    expect(s.getView().track.playing).toBe(true);
  });
  test('rolls back when the page never confirms, and asks it for its state', () => {
    t.emit(track({ playing: false }));
    s.togglePlay();
    vi.advanceTimersByTime(1700);
    expect(t.names()).toContain('resend');
    t.emit(track({ playing: false }));
    expect(s.getView().track.playing).toBe(false);
  });
  test('without a track nothing is sent', () => {
    const before = t.calls.length;
    s.togglePlay(); s.next(); s.toggleLike(); s.seek(0.5);
    expect(t.calls.length).toBe(before);
  });
  test('next shows "skipping" until the new track arrives', () => {
    t.emit(track());
    s.next();
    expect(s.getView().skipping).toBe(true);
    t.emit(track({ title: 'Other' }));
    expect(s.getView().skipping).toBe(false);
  });
});

describe('position and redraws', () => {
  test('position alone does not change the view', () => {
    t.emit(track({ position: 1 }));
    const v = s.getView();
    let views = 0, clocks = 0;
    s.subscribeView(() => views++); s.subscribeClock(() => clocks++);
    t.emit(track({ position: 2 }));
    t.emit(track({ position: 3 }));
    expect(s.getView()).toBe(v);
    expect(views).toBe(0);
    expect(clocks).toBe(2);
    expect(s.getClock().position).toBe(3);
  });
  test('seek moves the bar at once and asks the page', () => {
    t.emit(track());
    s.seek(0.5);
    expect(s.getClock().position).toBe(60);
    expect(t.calls.at(-1)).toEqual({ name: 'seekTo', args: [0.5] });
  });
});

describe('like', () => {
  test('flips at once; the page value wins on the next report', () => {
    t.emit(track({ liked: false }));
    s.toggleLike();
    expect(s.getView().track.liked).toBe(true);
    expect(t.calls.at(-1)?.name).toBe('toggleLike');
    t.emit(track({ liked: false }));
    expect(s.getView().track.liked).toBe(false);
  });
});

describe('volume', () => {
  test('is sent to the site at start and saved', () => {
    expect(t.calls[0]).toEqual({ name: 'setVolume', args: [0.6, false] });
    s.setVolume(0.3);
    expect(t.calls.at(-1)).toEqual({ name: 'setVolume', args: [0.3, false] });
    expect(kv.data['sq.volume']).toBe('0.3');
    s.setVolume(7);
    expect(s.getView().volume).toBe(1);
  });
  test('mute keeps the value; a louder slider unmutes', () => {
    s.setVolume(0.4);
    s.toggleMute();
    expect(t.calls.at(-1)).toEqual({ name: 'setVolume', args: [0.4, true] });
    s.setVolume(0.5);
    expect(s.getView().muted).toBe(false);
  });
  test('the saved volume is restored', () => {
    kv.data['sq.volume'] = '0.25'; kv.data['sq.muted'] = '1';
    const s2 = new PlayerStore(new FakeTransport(), kv);
    expect(s2.getView().volume).toBe(0.25);
    expect(s2.getView().muted).toBe(true);
    s2.dispose();
  });
  test('sent again when the track changes (new sound element)', () => {
    t.emit(track({ title: 'A' }));
    const n = t.calls.filter((c) => c.name === 'setVolume').length;
    t.emit(track({ title: 'A', position: 9 }));
    expect(t.calls.filter((c) => c.name === 'setVolume').length).toBe(n);
    t.emit(track({ title: 'B' }));
    expect(t.calls.filter((c) => c.name === 'setVolume').length).toBe(n + 1);
  });
});

describe('shuffle', () => {
  test('is OFF by default', () => {
    expect(s.getView().shuffleWanted).toBe(false);
  });
  test('the site is brought back to the choice, at most 3 times', async () => {
    t.emit(track({ shuffle: true }));                         // the site remembered "on"; the choice is "off"
    expect(s.getView().track.shuffle).toBe(false);
    for (let i = 0; i < 6; i++) { vi.advanceTimersByTime(4100); t.emit(track({ shuffle: true })); await Promise.resolve(); }
    expect(t.calls.filter((c) => c.name === 'setShuffle').length).toBe(3);
  });
  test('turning on is sent, saved and shown at once', () => {
    t.emit(track({ shuffle: false }));
    s.setShuffle(true);
    expect(t.calls.at(-1)).toEqual({ name: 'setShuffle', args: [true] });
    expect(kv.data['sq.shuffle']).toBe('1');
    expect(s.getView().track.shuffle).toBe(true);
    t.emit(track({ shuffle: false }));                        // the page is still catching up
    expect(s.getView().track.shuffle).toBe(true);
  });
});

describe('starts by address and by playlist card (0.8.0: the own player)', () => {
  const tr = (id: number) => ({ id, title: `T${id}`, artist: 'A', durationMs: 1000, permalinkUrl: `https://soundcloud.com/a/t${id}` }) as never as Track;
  const flushAll = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };
  class FakeResolver implements Resolver {
    asked: string[] = [];
    lists = new Map<string, Opened | null>();
    fail = false;
    async byUrl(url: string) { this.asked.push(`url ${url}`); if (this.fail) throw new Error('x'); return this.lists.get(url) ?? null; }
    async playlist(id: string, isSystem: boolean) { this.asked.push(`list ${id} ${isSystem}`); return this.lists.get(id) ?? null; }
    async tracks(ids: number[]) { this.asked.push(`tracks ${ids.join(',')}`); return ids.filter((i) => i !== 404).map(tr); }
  }
  let r: FakeResolver;
  beforeEach(() => { r = new FakeResolver(); s.useResolver(r); });
  const played = () => t.calls.filter((c) => c.name === 'playTracks').map((c) => [(c.args![0] as Track[]).map((x) => x.id), c.args![1]]);
  const appended = () => t.calls.filter((c) => c.name === 'appendTracks').map((c) => (c.args![0] as Track[]).map((x) => x.id));

  test('a pasted track address plays that track in the own player', async () => {
    r.lists.set('https://soundcloud.com/a/b', { ids: [5], full: [tr(5)] });
    expect(s.playInput(' soundcloud.com/a/b ')).toBe(true);
    expect(s.getView().starting).toBe(true);
    await flushAll();
    expect(played()).toEqual([[[5], 5]]);
    expect(t.names()).not.toContain('playUrl');
    t.emit({ playResult: 'started' });
    expect(s.getView().starting).toBe(false);
  });
  test('a bad address is refused with a message and nothing is asked', () => {
    expect(s.playInput('https://evil.example/x')).toBe(false);
    expect(r.asked).toEqual([]);
    expect(s.getView().notice).toContain('не адрес');
  });
  test('an address that is not a track or a list, or that fails, ends the start with a message', async () => {
    s.playInput('https://soundcloud.com/someone');
    await flushAll();
    expect(s.getView()).toMatchObject({ starting: false, notice: 'По этому адресу нет трека или плейлиста.' });
    r.fail = true;
    s.playInput('https://soundcloud.com/a/b');
    await flushAll();
    expect(s.getView().starting).toBe(false);
    expect(played()).toEqual([]);
  });
  test('a list starts with its known tracks at once; the rest comes 50 at a time into the queue', async () => {
    const ids = Array.from({ length: 120 }, (_, i) => i + 1);
    r.lists.set('77', { ids, full: [tr(1), tr(2), tr(3), tr(9)] });
    s.playList({ id: '77', isSystem: false });
    await flushAll();
    expect(played()).toEqual([[[1, 2, 3], 1]]);
    expect(appended().map((a) => [a[0], a.length])).toEqual([[4, 50], [54, 50], [104, 17]]);
    expect(r.asked[0]).toBe('list 77 false');
  });
  test('a list with no tracks in full loads the first 50 before it starts', async () => {
    r.lists.set('soundcloud:system-playlists:x', { ids: [404, 7, 8], full: [] });
    s.playList({ id: 'soundcloud:system-playlists:x', isSystem: true });
    await flushAll();
    expect(r.asked).toEqual(['list soundcloud:system-playlists:x true', 'tracks 404,7,8']);
    expect(played()).toEqual([[[7, 8], 7]]);                    // a deleted track is left out
  });
  test('starting something else stops adding the rest of the old list', async () => {
    let release: () => void = () => undefined;
    r.tracks = async (ids: number[]) => { await new Promise<void>((ok) => { release = ok; }); return ids.map(tr); };
    r.lists.set('77', { ids: [1, 2, 3], full: [tr(1)] });
    s.playList({ id: '77', isSystem: false });
    await flushAll();
    s.playTracks(tr(50), [tr(50)]);
    release();
    await flushAll();
    expect(appended()).toEqual([]);
  });
  test('a list that answers after another start is dropped', async () => {
    let answer: (o: Opened) => void = () => undefined;
    r.playlist = () => new Promise((ok) => { answer = ok; });
    s.playList({ id: '77', isSystem: false });
    s.playTracks(tr(50), [tr(50)]);
    answer({ ids: [1], full: [tr(1)] });
    await flushAll();
    expect(played()).toEqual([[[50], 50]]);
  });
  test('without a resolver (the browser preview) it says so', () => {
    const s2 = new PlayerStore(t, kv);
    s2.playList({ id: '1', isSystem: false });
    expect(s2.getView().notice).toContain('только в приложении');
    s2.dispose();
  });
  test('playCollection: known tracks play at once, otherwise the address is opened', async () => {
    s.playCollection('https://soundcloud.com/a/sets/mix', [tr(1), tr(2)]);
    expect(played()).toEqual([[[1, 2], 1]]);
    r.lists.set('https://soundcloud.com/a/sets/mix', { ids: [3], full: [tr(3)] });
    s.playCollection('https://soundcloud.com/a/sets/mix', []);
    await flushAll();
    expect(played().at(-1)).toEqual([[3], 3]);
  });
});

describe('messages', () => {
  test('diagnostic messages of the W0 script are ignored', () => {
    const v = s.getView();
    t.emit({ type: 'tick', title: 'x', playing: true, duration: 1, position: 0 });
    t.emit({ type: 'loaded' });
    t.emit(null); t.emit('x');
    expect(s.getView()).toBe(v);
  });
});

describe('playTracks (the own player)', () => {
  const tr = (id: number) => ({ id, title: `T${id}`, permalinkUrl: `https://soundcloud.com/a/t${id}` }) as never;
  const list = [tr(1), tr(2), tr(3)];

  test('the list goes to the own player with the shuffle choice; "started" ends the start', () => {
    kv.set('sq.shuffle', '1');
    const s2 = new PlayerStore(t, kv);
    s2.playTracks(list[1], list);
    expect(t.calls.at(-1)).toEqual({ name: 'playTracks', args: [list, 2, true] });
    expect(s2.getView().starting).toBe(true);
    t.emit({ playResult: 'started' });
    expect(s2.getView().starting).toBe(false);
    s2.dispose();
  });
  test('other results do not end the start (the site never reports starts any more)', () => {
    s.playTracks(list[0], list);
    t.emit({ playResult: 'not_started' });
    expect(s.getView().starting).toBe(true);
    expect(t.names()).not.toContain('reloadPlay');
  });
  test('a track missing from its list is put first; a start that never answers times out with a notice and a log line', () => {
    s.playTracks(tr(9), list);
    expect((t.calls.at(-1)!.args as unknown[][])[0].map((x) => (x as { id: number }).id)).toEqual([9, 1, 2, 3]);
    vi.advanceTimersByTime(40_000);
    expect(s.getView().starting).toBe(false);
    expect(s.getView().notice).toMatch(/Не удалось запустить/);
    expect(t.diags.map((d) => d.outcome)).toEqual(['timeout']);
  });
});

describe('messages and queue top-up from the own player', () => {
  test('a notice message is shown', () => {
    t.emit({ notice: 'Не удалось поставить лайк.' });
    expect(s.getView().notice).toBe('Не удалось поставить лайк.');
  });
  test('appendTracks goes out only when there is something to add', () => {
    const tr = { id: 1, title: 'x', permalinkUrl: null } as never;
    s.appendTracks([]);
    expect(t.names()).not.toContain('appendTracks');
    s.appendTracks([tr]);
    expect(t.calls.at(-1)).toEqual({ name: 'appendTracks', args: [[tr]] });
  });
});

describe('sleep timer', () => {
  const volumes = () => t.calls.filter((c) => c.name === 'setVolume').map((c) => c.args as [number, boolean]);
  test('the sound fades and pauses, the person\'s volume stays, and comes back after the pause is confirmed', () => {
    s.setVolume(0.5);
    const saved = kv.data['sq.volume'];
    t.emit(track({ playing: true }));
    s.sleepStart({ kind: 'minutes', minutes: 15 });
    expect(s.sleep.getView().label).toBe('15 м');
    vi.advanceTimersByTime(15 * 60_000 - 10_000);                  // 10 s before the end: a quarter of the loudness
    expect(volumes().at(-1)![0]).toBeCloseTo(0.125, 3);
    expect(s.getView().volume).toBe(0.5);
    vi.advanceTimersByTime(10_000);
    expect(volumes().at(-1)).toEqual([0, false]);
    expect(t.calls.filter((c) => c.name === 'command').at(-1)).toEqual({ name: 'command', args: ['pause'] });
    expect(s.getView().track.playing).toBe(false);
    t.emit(track({ playing: false }));
    vi.advanceTimersByTime(2500);
    expect(volumes().at(-1)).toEqual([0.5, false]);
    expect(kv.data['sq.volume']).toBe(saved);
    expect(s.sleep.getView()).toEqual({ mode: null, label: null });
  });
  test('Play while it is finishing gives the sound back at once', () => {
    s.setVolume(0.8);
    t.emit(track({ playing: true }));
    s.sleepStart({ kind: 'minutes', minutes: 15 });
    vi.advanceTimersByTime(15 * 60_000);
    expect(volumes().at(-1)).toEqual([0, false]);
    s.togglePlay();
    expect(volumes().at(-1)).toEqual([0.8, false]);
    expect(s.sleep.getView().mode).toBe(null);
  });
  test('"until the end of the track" ends where the own player starts the next one', () => {
    s.dispose();
    let lead = 9;
    const tt = new FakeTransport();
    (tt as Transport).native = { endLead: () => lead };
    s = new PlayerStore(tt, mem());
    tt.emit(track({ playing: true, duration: 200, position: 145 }));
    s.sleepStart({ kind: 'endOfTrack' });
    expect(s.sleep.getView().label).toBe('0:46');                    // 46 s, not 55: the next track starts 9 s early
    lead = 0;                                                        // no next track: the real end counts
    tt.emit(track({ playing: true, duration: 200, position: 150 }));
    vi.advanceTimersByTime(250);
    expect(s.sleep.getView().label).toBe('0:50');
  });
  test('"until the end of the track" is refused without a length', () => {
    t.emit(track({ duration: 0 }));
    expect(s.canSleepWithTrack()).toBe(false);
    s.sleepStart({ kind: 'endOfTrack' });
    expect(s.sleep.getView().mode).toBe(null);
  });
});

describe('the tray and the media keys (systemKey)', () => {
  let active = false;
  beforeEach(() => { active = false; (t as Transport).native = { active: () => active }; });
  const commands = () => t.calls.filter((c) => c.name === 'command').map((c) => c.args?.[0]);

  test('while the own player plays, Play/Pause is the bar button: shown at once, and the sleep timer counts it', () => {
    active = true;
    t.emit(track({ playing: true }));
    s.systemKey('toggle');
    expect(commands()).toEqual(['pause']);
    expect(s.getView().track.playing).toBe(false);
    s.systemKey('pause');                                    // already paused: nothing more
    s.systemKey('play');
    expect(commands()).toEqual(['pause', 'play']);
    expect(s.getView().track.playing).toBe(true);
  });
  test('while the own player plays, Next and Previous are the bar buttons', () => {
    active = true;
    t.emit(track({ playing: true }));
    s.systemKey('next');
    expect(s.getView().skipping).toBe(true);
    s.systemKey('previous');
    expect(commands()).toEqual(['next', 'previous']);
  });
  test('while the site plays, the site gets the same command as before, and the bar is not changed ahead of it', () => {
    t.emit(track({ playing: true }));
    for (const k of ['toggle', 'play', 'pause', 'next', 'previous'] as const) s.systemKey(k);
    expect(commands()).toEqual(['toggle', 'play', 'pause', 'next', 'previous']);
    expect(s.getView().track.playing).toBe(true);
    expect(s.getView().skipping).toBe(false);
  });
  test('without the own player at all (no native part) the keys go to the site', () => {
    delete (t as Transport).native;
    s.systemKey('toggle');
    expect(commands()).toEqual(['toggle']);
  });
  test('a key the site could not take shows no message (the tray stayed silent before too)', async () => {
    t.fail = true;
    s.systemKey('next');
    await Promise.resolve(); await Promise.resolve();
    expect(s.getView().notice).toBeNull();
  });
});

describe('the change of a track, for the pictures', () => {
  test('is told before the new track is shown, and moves with the sound', () => {
    t.emit(track({ title: 'Old', playing: true }));
    const seen: string[] = [];
    s.subscribeFlow(() => seen.push(s.getView().track.title));
    t.emit({ coming: { artwork: 'https://i/x.jpg', url: 'https://soundcloud.com/a/new' } });
    expect(s.getFlow().coming?.url).toBe('https://soundcloud.com/a/new');
    t.emit({ flow: { kind: 'began', seconds: 6, tail: 5 } });
    t.emit(track({ title: 'New', playing: true, position: 0 }));
    expect(seen).toEqual(['Old', 'Old']);
    expect(s.getFlow().wave).toMatchObject({ seconds: 6, tail: 5, mixing: true });
    t.emit({ flow: { kind: 'at', elapsed: 0, running: true } });
    vi.advanceTimersByTime(3000);
    expect(flowProgress(s.getFlow(), Date.now())).toBeCloseTo(0.5, 5);
  });
  test('a signal that makes no sense changes nothing', () => {
    const f = s.getFlow();
    for (const x of [null, 1, {}, { kind: 'began', seconds: -1, tail: 0 }, { kind: 'at', elapsed: 'x', running: true }, { kind: 'constructor' }]) t.emit({ flow: x });
    expect(s.getFlow()).toBe(f);
  });
});

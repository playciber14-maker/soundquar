import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { LyricsClient, LyricsModel, type LyricsPath } from '../lib/lyrics';
import type { Track } from '../lib/models';
import type { QueueEntry } from '../lib/native/queue';
import { EMPTY_STATE, type SiteState } from '../lib/player';
import { PRESETS } from '../lib/design';
import { PlayerStore, type Transport } from '../lib/store';
import { NowScreen } from './screen';
import { paperOf, type NowSong } from './song';
import type { TapeView } from './tapeview';

const track = (id: number, o: Partial<Track> = {}): Track => ({ id, title: `Song ${id}`, artist: 'Art', durationMs: 200_000, genre: null, tags: '', artworkUrl: null, permalinkUrl: `https://soundcloud.com/a/t${id}`, playbackCount: 0, artistAvatarUrl: null, artistId: 1, createdAt: null, displayDate: null, waveformUrl: null, ...o });
const entry = (key: number, o: Partial<Track> = {}): QueueEntry<Track> => ({ key, track: track(key, o), source: 'list', queued: false });
const up = [entry(2), entry(3), entry(4), entry(5)];
const black = paperOf('black', PRESETS.black), white = paperOf('white', PRESETS.white);

/** A tape that only writes down what it is told. */
class FakeTape {
  told: string[] = []; reports: number[] = []; showsWords = false; aside = false; at = 0;
  show(s: NowSong, dir: number) { this.told.push(`show ${s.key} ${dir}`); }
  report(p: number) { this.reports.push(Math.round(p * 10) / 10); }
  go(t: number) { this.at = t; }
  open() { this.told.push('open'); } close() { this.told.push('close'); }
  setPaper() { this.told.push('paper'); } wordsChanged() { this.told.push('words'); }
  el = { getBoundingClientRect: () => ({ x: 0, y: 32 }) };
}

let emit: (m: unknown) => void, calls: { name: string; args?: unknown[] }[], store: PlayerStore, asked: [LyricsPath, [string, string][]][], lyrics: LyricsModel, now: NowScreen, tape: FakeTape, kv: Record<string, string>;
const state = (t: Track, position = 0, o: Partial<SiteState> = {}): SiteState => ({ ...EMPTY_STATE, title: t.title, artist: t.artist, url: t.permalinkUrl ?? '', duration: t.durationMs / 1000, position, playing: true, canLike: true, canShuffle: true, ...o });
const queue = (current: QueueEntry<Track> | null, upcoming: QueueEntry<Track>[]) => emit({ queue: { current, upcoming, repeat: 'off', continues: false } });
/** What the view does when the screen is there. */
const mount = () => { tape = new FakeTape(); now.mounted(tape as unknown as TapeView); };
const openFully = () => { now.open(); mount(); vi.advanceTimersByTime(600); };

beforeEach(() => {
  vi.useFakeTimers(); vi.setSystemTime(1_000_000); calls = []; asked = []; kv = {};
  const subs = new Set<(m: unknown) => void>();
  emit = (m) => subs.forEach((f) => f(m));
  const t: Transport = { call: (name: string, args?: unknown[]) => { calls.push({ name, args }); return Promise.resolve(); }, onMessage: (f: (m: unknown) => void) => { subs.add(f); return () => { subs.delete(f); }; } };
  store = new PlayerStore(t, { get: () => null, set: () => undefined });
  const client = new LyricsClient(async (path, query) => { asked.push([path, query]); return { status: 200, body: JSON.stringify({ trackName: 'Song 1', artistName: 'Art', duration: 200, instrumental: false, plainLyrics: null, syncedLyrics: '[00:10.00]one\n[00:20.00]two\n[01:04.00]three' }), retryAfter: null }; }, (s) => new Promise((r) => { setTimeout(r, s * 1000); }));
  lyrics = new LyricsModel(client, { get: (k) => kv[k] ?? null, set: (k, v) => { kv[k] = v; } });
  now = new NowScreen(store, lyrics, async () => []);
  now.setPaper(black);
  emit(state(up[0].track)); emit(state(entry(1).track, 64)); queue(entry(1), up);
});
afterEach(() => { now.dispose(); store.dispose(); vi.useRealTimers(); });

describe('opening and closing', () => {
  test('only with a track and only in a look that has the screen', () => {
    now.setPaper(null); now.open(); expect(now.getState().phase).toBe('closed');
    now.setPaper(black); emit({ ...EMPTY_STATE }); queue(null, []); now.open(); expect(now.getState().phase).toBe('closed');
  });
  test('the pages under it stay until it has opened, and are back before it goes', () => {
    store.toggleQueue(); now.open();
    expect(store.getView().queueOpen).toBe(false); expect(now.getState()).toMatchObject({ phase: 'opening', covered: false, coverAway: false, duration: 200 });
    mount(); expect(now.getState()).toMatchObject({ phase: 'opening', covered: false, coverAway: true }); expect(tape.told).toEqual(['show 1 0', 'open']);
    vi.advanceTimersByTime(600); expect(now.getState()).toMatchObject({ phase: 'open', covered: true });
    now.close(); expect(now.getState()).toMatchObject({ phase: 'closing', covered: false, coverAway: true }); expect(tape.told).not.toContain('close');
    vi.advanceTimersByTime(50); expect(tape.told).toContain('close');
    vi.advanceTimersByTime(600); expect(now.getState()).toMatchObject({ phase: 'closed', covered: false, coverAway: false });
  });
  test('closed in the middle of opening, opened again in the middle of closing', () => {
    now.open(); mount(); vi.advanceTimersByTime(100); now.close(); vi.advanceTimersByTime(1000);
    expect(now.getState()).toMatchObject({ phase: 'closed', covered: false });
    openFully(); now.close(); now.open(); vi.advanceTimersByTime(1000); expect(now.getState().phase).toBe('closed');
  });
  test('without movement it is there at once', () => { now.still = true; now.open(); mount(); expect(now.getState()).toMatchObject({ phase: 'open', covered: true }); expect(tape.told).not.toContain('open'); });
  test('another plain look: it stays; a look without it, or no track: gone at once', () => {
    openFully(); now.setPaper(white); expect(now.getState()).toMatchObject({ phase: 'open', covered: true }); expect(tape.told).toContain('paper');
    now.setPaper(null); expect(now.getState()).toMatchObject({ phase: 'closed', covered: false });
    now.setPaper(black); openFully(); queue(null, []); emit({ ...EMPTY_STATE }); expect(now.getState()).toMatchObject({ phase: 'closed', covered: false });
  });
});

describe('words', () => {
  test('nothing is sent before the answer, nor after "Не надо"', async () => {
    openFully(); expect(now.getState().side).toBe('question');
    lyrics.decide(false); await vi.advanceTimersByTimeAsync(2000);
    expect(now.getState()).toMatchObject({ side: 'sound', hasWords: true }); expect(asked).toEqual([]);
    now.openWords(); expect(now.getState().side).toBe('question'); expect(asked).toEqual([]);
  });
  test('found: on the tape, and the queue in their place', async () => {
    openFully(); lyrics.decide(true); expect(now.getState()).toMatchObject({ side: 'sound', hasWords: false });
    await vi.advanceTimersByTimeAsync(1000);
    expect(asked).toHaveLength(1); expect(asked[0][1]).toEqual(expect.arrayContaining([['track_name', 'Song 1'], ['artist_name', 'Art'], ['duration', '200']]));
    expect(now.getState().side).toBe('words'); expect(tape.showsWords).toBe(true); expect(tape.aside).toBe(false);
    now.setTab('queue'); expect(now.getState().side).toBe('queue'); expect(tape.showsWords).toBe(false); expect(tape.aside).toBe(true);
    now.openWords(); expect(now.getState().side).toBe('words'); expect(tape.aside).toBe(false);
  });
  test('the words belong to their track only', async () => {
    kv['sq.lyrics'] = '1'; openFully(); await vi.advanceTimersByTimeAsync(1000);
    const old = { key: 1 } as NowSong; expect(now.hooks.words(old)).toBeNull();
    let shown: NowSong | null = null; tape.show = (s) => { shown = s; };
    now.setPaper(white); expect(now.hooks.words(shown!)).toHaveLength(3);
    emit(state(up[0].track)); queue(up[0], up.slice(1)); expect(now.hooks.words(shown!)).toBeNull();
  });
  test('the old words leave with the old track: the tape is not told that they are gone', async () => {
    kv['sq.lyrics'] = '1'; openFully(); await vi.advanceTimersByTimeAsync(1000); expect(tape.told.at(-1)).toBe('words'); const n = tape.told.length;
    emit(state(up[0].track)); queue(up[0], up.slice(1)); expect(tape.told.slice(n)).toEqual(['show 2 1']); expect(now.getState().side).toBe('sound');
  });
  test('closed, it asks nobody', async () => {
    kv['sq.lyrics'] = '1'; openFully(); now.close(); await vi.advanceTimersByTimeAsync(3000); const n = asked.length;
    emit(state(up[0].track)); queue(up[0], up.slice(1)); await vi.advanceTimersByTimeAsync(3000); expect(asked).toHaveLength(n);
  });
  test('closed before the question was sent: it is not sent', async () => { kv['sq.lyrics'] = '1'; now.open(); mount(); await vi.advanceTimersByTimeAsync(100); now.close(); await vi.advanceTimersByTimeAsync(3000); expect(asked).toEqual([]); });
  test('a piece of a track gets no words and no question', () => {
    queue(entry(9, { durationMs: 30_000, fullMs: 200_000 }), up); emit(state(track(9), 3, { duration: 30 }));
    openFully(); expect(now.getState()).toMatchObject({ side: 'sound', hasWords: false, piece: true });
  });
});

describe('the track', () => {
  /** The queue and the state tell of a new track one after the other. */
  const change = (e: QueueEntry<Track>, rest: QueueEntry<Track>[], queueFirst: boolean) => {
    const got: number[] = []; now.changed = (d) => got.push(d);
    if (queueFirst) queue(e, rest); else emit(state(e.track));
    expect(got).toEqual([]);                                                     // not before both agree
    if (queueFirst) emit(state(e.track)); else queue(e, rest);
    now.changed = null;
    return got;
  };
  test.each([true, false])('comes from below when it was waiting, from above when it is an earlier one (queue first: %s)', (first) => {
    openFully();
    expect(change(up[0], up.slice(1), first)).toEqual([1]);
    expect(change(entry(1), up, first)).toEqual([-1]);
    expect(change(up[2], up.slice(3), first)).toEqual([1]);
    expect(change(entry(20), [], first)).toEqual([1]);                            // a list started anew
    expect(now.getState().duration).toBe(200);
  });
  test('the same track goes on: no change, only a report', () => {
    openFully(); const n = tape.told.length;
    emit(state(entry(1).track, 80)); emit(state(entry(1).track, 0)); expect(tape.told).toHaveLength(n); expect(tape.reports.slice(-2)).toEqual([80, 0]);
  });
  test('a like or a pause does not throw the time back to the last report', () => {
    openFully(); emit(state(entry(1).track, 80)); vi.advanceTimersByTime(400);
    store.toggleLike(); expect(tape.reports.at(-1)).toBeCloseTo(80.4); store.togglePlay(); expect(tape.reports.at(-1)).toBeCloseTo(80.4);
    vi.advanceTimersByTime(300); expect(store.getClock().position).toBeCloseTo(80.4);
  });
});

describe('seeking', () => {
  const seeks = () => calls.filter((c) => c.name === 'seekTo').map((c) => Math.round(Number(c.args?.[0]) * 2000) / 10);
  test('→ twice: the tape at once, the player once', () => {
    openFully(); emit(state(entry(1).track, 64));
    now.nudge(5); vi.advanceTimersByTime(100); now.nudge(5); expect(tape.at).toBeCloseTo(74, 0); expect(seeks()).toEqual([]);
    vi.advanceTimersByTime(200); expect(seeks()).toHaveLength(1); expect(seeks()[0]).toBeCloseTo(74, 0);
  });
  test('not before the beginning, not behind the end', () => {
    openFully(); emit(state(entry(1).track, 2)); now.nudge(-5); expect(tape.at).toBe(0); vi.advanceTimersByTime(200);
    emit(state(entry(1).track, 199)); now.nudge(5); expect(tape.at).toBeCloseTo(199.8);
  });
  test('closed or changed before the key was let go: the old place goes to nobody else', () => {
    openFully(); now.nudge(5); emit(state(up[0].track)); queue(up[0], up.slice(1)); vi.advanceTimersByTime(500); expect(seeks()).toEqual([]);
    now.nudge(5); now.close(); expect(seeks()).toHaveLength(1);
  });
  test('our own seek is not told to the tape again', () => { openFully(); const n = tape.reports.length; now.hooks.seek(50); expect(seeks()).toEqual([50]); expect(tape.reports).toHaveLength(n); });
});

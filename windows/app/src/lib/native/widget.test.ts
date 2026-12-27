// The tracks only SoundCloud's own embedded player can play (Mac: Data/SelfTestWidget.swift): with a made-up player that keeps time.
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import type { SiteState } from '../player';
import type { EngineEvent } from './engine';
import { NativePlayback } from './playback';
import { needsWidget, type Transcoding } from './stream';
import { FakeApi, FakeEngine, track } from './testkit';
import { EmbeddedTrack, OPEN_MS, parseWidget, widgetAddress, widgetPage, widgetTrack, withWidget, type WidgetEvent, type WidgetTrack } from './widget';

beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });
const run = (ms: number) => vi.advanceTimersByTimeAsync(ms);

/** SoundCloud's player as it was seen in the live trials. */
class FakeWidget implements WidgetTrack {
  onEvent: ((e: WidgetEvent) => void) | null = null;
  pos = 0; vol = 1; running = false; moving = false; closed = false; heard: { at: number; vol: number }[] = []; log: string[] = [];
  private timer: ReturnType<typeof setInterval>; private began = 0;
  constructor(readonly id: number, readonly o: { dur?: number; ready?: number; sound?: number; deny?: boolean; loseSeek?: number; losePlay?: number; mute?: boolean; stopsAt?: number; error?: boolean } = {}) {
    if (this.o.ready !== Infinity) setTimeout(() => { if (this.o.error) this.tell('error', 0); else this.tell('ready', this.dur); }, this.o.ready ?? 800);
    this.timer = setInterval(() => this.step(), 100);
  }
  get dur() { return this.o.dur ?? 60; }
  private tell(kind: WidgetEvent['kind'], at = this.pos) { if (!this.closed && !(this.o.mute && kind === 'at')) this.onEvent?.({ kind, at }); }
  private step() {
    if (!this.running) return;
    if (!this.moving) { if (Date.now() - this.began < (this.o.sound ?? 600)) return; this.moving = true; }
    this.pos = Math.min(this.dur, this.pos + 0.1);
    this.heard.push({ at: this.pos, vol: this.vol });
    if (this.o.stopsAt && this.pos >= this.o.stopsAt) { this.running = this.moving = false; this.tell('pause'); this.tell('end'); return; }
    this.tell('at');
    if (this.pos >= this.dur) { this.running = this.moving = false; this.tell('pause'); this.tell('end'); this.pos = 0; this.tell('at'); }
  }
  play() { this.log.push('play'); if (this.o.losePlay) { this.o.losePlay--; return; } if (this.running) return; this.running = true; this.began = Date.now(); this.tell('play'); if (this.o.deny) { this.running = false; this.tell('pause'); this.tell('pause'); } }
  pause() { this.log.push('pause'); if (!this.running) return; this.running = this.moving = false; this.tell('pause'); }
  seek(s: number) { this.log.push(`seek ${s}`); if (this.o.loseSeek && !this.moving) { this.o.loseSeek--; return; } this.pos = s; this.tell('at'); }
  volume(v: number) { this.vol = v; }
  ask() { this.log.push('ask'); this.onEvent?.({ kind: 'at', at: this.pos }); }
  close() { this.closed = true; this.running = this.moving = false; clearInterval(this.timer); }
  /** Seconds that were really heard. */
  get loud() { return this.heard.filter((h) => h.vol > 0); }
}
type Kind = ConstructorParameters<typeof FakeWidget>[1];
function rig(kinds: Record<number, Kind> = {}) {
  const inner = new FakeEngine(), made: FakeWidget[] = [], events: EngineEvent[] = [];
  const eng = withWidget(inner, (id) => { const w = new FakeWidget(id, { ...(kinds[id] ?? {}) }); made.push(w); return w; });
  eng.onEvent((e) => events.push(e));
  return { inner, made, events, eng, words: () => events.map((e) => e.status).filter((s, i, a) => s !== a[i - 1]), last: () => events.at(-1)! };
}
const A = widgetAddress(7);

describe('which tracks', () => {
  const t = (preset: string, proto = 'hls', mime = 'audio/mp4', snipped = false): Transcoding => ({ url: 'u', preset, proto, mime, snipped });
  test('only when no format is one for the engine; a Go+ preview plays as before', () => {
    const locked = [t('aac_160k', 'ctr-encrypted-hls'), t('aac_160k', 'cbc-encrypted-hls')];
    expect(needsWidget(locked)).toBe(true);
    expect(needsWidget([...locked, t('aac_160k')])).toBe(false);
    expect(needsWidget([...locked, t('aac_96k')])).toBe(false);
    expect(needsWidget([...locked, t('aac_160k', 'hls', 'audio/mp4', true)])).toBe(false);
    expect(needsWidget([])).toBe(false);
  });
  test('its address, and the page of the official player', () => {
    expect(widgetTrack(widgetAddress(42))).toBe(42);
    expect(widgetTrack('https://playback.media-streaming.soundcloud.cloud/42/a.m3u8')).toBeNull();
    const u = new URL(widgetPage(42));
    expect(u.origin + u.pathname).toBe('https://w.soundcloud.com/player/');
    expect(u.searchParams.get('url')).toBe('https://api.soundcloud.com/tracks/42');
    expect(u.searchParams.get('auto_play')).toBe('false');
  });
  test('its messages; odd ones are nothing', () => {
    expect(parseWidget('{"method":"playProgress","value":{"currentPosition":1500}}')).toEqual({ method: 'playProgress', ms: 1500 });
    expect(parseWidget('{"method":"getDuration","value":146655}')).toEqual({ method: 'getDuration', ms: 146655 });
    expect(parseWidget('{"method":"ready","value":null}')).toEqual({ method: 'ready', ms: 0 });
    expect(parseWidget('{"method":"getPosition","value":-5}')).toEqual({ method: 'getPosition', ms: 0 });
    for (const bad of [null, 5, {}, '', 'null', '5', '[]', '{"method":3}', `{"method":"${'x'.repeat(30_000)}"}`]) expect(parseWidget(bad), String(bad).slice(0, 20)).toBeNull();
  });
});

describe('one track there', () => {
  test('it says "loading" until it is really heard, then where it is, and ends by itself', async () => {
    const r = rig({ 7: { dur: 20 } });
    await r.eng.volume(0.4);
    await r.eng.load(A, 0, true);
    expect(r.words()).toEqual(['loading']);
    await run(1000); expect(r.words()).toEqual(['loading']);                       // it is open and says "play", but nothing is heard yet
    await run(1000); expect(r.words()).toEqual(['loading', 'playing']);
    expect(r.made[0].vol).toBe(0.4);
    expect(r.made[0].heard.every((h) => h.vol === 0.4)).toBe(true);                // never at its own full volume
    await run(5000); expect(Math.abs(r.last().position - r.made[0].pos)).toBeLessThan(0.7); expect(r.last().duration).toBe(20);
    expect(r.inner.loads).toHaveLength(0);
    await run(15_000); expect(r.words()).toEqual(['loading', 'playing', 'ended']); expect(r.last().position).toBe(20);
    await run(3000); expect(r.made[0].running).toBe(false);
  });
  test('its end is known here when the page says nothing any more', async () => {
    const r = rig({ 7: { dur: 20 } });
    await r.eng.load(A, 0, true); while (r.made[0].pos < 18) await run(100);
    r.made[0].onEvent = null;                                                      // silence from here on
    await run(1500); expect(r.last().status).toBe('playing'); await run(700); expect(r.last()).toMatchObject({ status: 'ended', position: 20 });
  });
  test('pause, play, jump, volume', async () => {
    const r = rig();
    await r.eng.load(A, 0, true); await run(3000);
    await r.eng.pause(); expect(r.last().status).toBe('paused'); await run(1500); const at = r.made[0].pos; await run(2000);
    expect(r.made[0].pos).toBe(at); expect(Math.abs(r.last().position - at)).toBeLessThan(0.3);
    await r.eng.seek(30); await r.eng.play(); expect(r.last().status).toBe('playing'); await run(2500);
    expect(r.last().position).toBeGreaterThan(31); expect(r.last().position).toBeLessThan(33.5);
    await r.eng.volume(0); expect(r.made[0].vol).toBe(0); await r.eng.volume(1); expect(r.made[0].vol).toBe(1);
    expect(r.inner.count('play') + r.inner.count('pause') + r.inner.count('seek')).toBe(0);
  });
  test('it starts from a place: silent until it is there, also when the first jump gets lost', async () => {
    const r = rig({ 7: { loseSeek: 1 } });
    await r.eng.volume(0.8); await r.eng.load(A, 30, true); await run(6000);
    expect(r.last().status).toBe('playing'); expect(r.last().position).toBeGreaterThan(30);
    expect(r.made[0].loud.length).toBeGreaterThan(5); expect(r.made[0].loud.every((h) => h.at > 29)).toBe(true);
  });
  test('loaded paused it makes no sound until it is told to', async () => {
    const r = rig();
    await r.eng.load(A, 0, false); await run(5000);
    expect(r.words()).toEqual(['loading', 'paused']); expect(r.made[0].heard).toHaveLength(0);
    await r.eng.play(); await run(1500); expect(r.words()).toEqual(['loading', 'paused', 'loading', 'playing']);
  });
  test('orders given while it opens are kept', async () => {
    const r = rig();
    await r.eng.load(A, 0, true); await r.eng.pause(); await run(4000); expect(r.made[0].heard).toHaveLength(0); expect(r.last().status).toBe('paused');
    const q = rig(); await q.eng.load(A, 0, false); await q.eng.play(); await q.eng.seek(12); await run(3500); expect(q.last().status).toBe('playing'); expect(q.last().position).toBeGreaterThan(12);
  });
  test('after its end it plays again from the start', async () => {
    const r = rig({ 7: { dur: 21 } });
    await r.eng.load(A, 0, true); await run(24_000); expect(r.last().status).toBe('ended');
    await r.eng.play(); await run(3000); expect(r.last().status).toBe('playing'); expect(r.last().position).toBeGreaterThan(1); expect(r.last().position).toBeLessThan(4);
    await run(21_000); expect(r.last().status).toBe('ended');
  });
  test('SoundCloud does not let it be played: "refused", for good', async () => {
    const r = rig({ 7: { deny: true } });
    await r.eng.load(A, 0, true); await run(8000);
    expect(r.last()).toMatchObject({ status: 'failed', error: { permanent: true } }); expect(r.last().error!.message).toContain('refused');
    const e = rig({ 7: { error: true } }); await e.eng.load(A, 0, true); await run(1500); expect(e.last().error).toMatchObject({ permanent: true });
  });
  test('an order that got lost is given again', async () => {
    const r = rig({ 7: { losePlay: 0 } });
    await r.eng.load(A, 0, true); await run(3000);
    r.made[0].running = r.made[0].moving = false; r.made[0].onEvent!({ kind: 'pause', at: r.made[0].pos });      // it stopped by itself
    await run(1500); expect(r.made[0].running).toBe(true); expect(r.last().status).toBe('playing');
    await r.eng.pause(); r.made[0].play(); await run(600); expect(r.made[0].running).toBe(false);                // and plays by itself after a pause
  });
  test('it never opens: a failure worth another try; closed meanwhile: not a word', async () => {
    const r = rig({ 7: { ready: Infinity } });
    await r.eng.load(A, 0, true); await run(OPEN_MS + 100); expect(r.last()).toMatchObject({ status: 'failed', error: { permanent: false } });
    const q = rig(); await q.eng.load(A, 0, true); await q.eng.stop(); const n = q.events.length; await run(5000); expect(q.events).toHaveLength(n); expect(q.made[0].closed).toBe(true); expect(q.made[0].heard).toHaveLength(0);
  });
  test('it stops in the middle for good: loaded again', async () => {
    const r = rig({ 7: { stopsAt: 10 } });
    await r.eng.load(A, 0, true); await run(14_000); expect(r.last()).toMatchObject({ status: 'failed', error: { permanent: false } }); expect(r.last().position).toBeGreaterThan(8);
  });
  test('no news for a while: asked, then "buffering", then it goes on', async () => {
    const r = rig(); await r.eng.load(A, 0, true); await run(3000);
    const w = r.made[0], ear = w.onEvent; w.onEvent = null; await run(1700); expect(w.log).toContain('ask'); await run(3000); expect(r.last().status).toBe('buffering');
    w.onEvent = ear; await run(700); expect(r.last().status).toBe('playing');
  });
  test('a player is let go completely', async () => {
    const w = new FakeWidget(1), t = new EmbeddedTrack(1, () => w, 1, () => Date.now()); t.start(0, true, () => undefined); await run(2000); t.close(); expect(w.closed).toBe(true); expect(vi.getTimerCount()).toBe(0);
  });
});

describe('both players', () => {
  test('ordinary addresses go to the engine as before', async () => {
    const r = rig(); await r.eng.load('https://playback.media-streaming.soundcloud.cloud/1/a.m3u8', 5, true); r.inner.emit('playing', 6); await r.eng.pause(); await r.eng.seek(9); await r.eng.play(); await r.eng.crossfade('https://x/2', 6);
    expect(r.made).toHaveLength(0); expect(r.inner.calls).toEqual(['load', 'pause', 'seek', 'play', 'crossfade']); expect(r.last()).toMatchObject({ status: 'playing', position: 6 });
  });
  test('the engine is stopped and is not heard of while the other one plays; there is no crossfade there', async () => {
    const r = rig(); await r.eng.load(A, 0, true); expect(r.inner.count('stop')).toBe(1); const n = r.events.length; r.inner.emit('idle'); expect(r.events).toHaveLength(n);
    await expect(r.eng.crossfade('https://x/2', 6)).rejects.toThrow(); await r.eng.stop(); await expect(r.eng.crossfade(A, 6)).rejects.toThrow(); r.inner.emit('loading'); expect(r.last().status).toBe('loading');
  });
  test('the next one stands ready: it is opened once and makes no sound; not needed: closed', async () => {
    const r = rig(); r.eng.prepare!(A); r.eng.prepare!(A); await run(3000); expect(r.made).toHaveLength(1); expect(r.events).toHaveLength(0); expect(r.made[0].heard).toHaveLength(0);
    await r.eng.load(A, 0, true); expect(r.made).toHaveLength(1); await run(800); expect(r.last().status).toBe('playing');
    r.eng.prepare!(widgetAddress(8)); r.eng.prepare!(widgetAddress(9)); expect(r.made.map((w) => w.closed)).toEqual([false, true, false]);
    await r.eng.load('https://x/1', 0, true); expect(r.made.every((w) => w.closed)).toBe(true);
    r.eng.prepare!(A); await run(121_000); expect(r.made.at(-1)!.closed).toBe(true);
  });
});

describe('in the queue', () => {
  /** Tracks 2 and 4 are encrypted; the engine plays the others in real time, 30 seconds each. */
  function queue(o: { fade?: number; kinds?: Record<number, Kind>; stopAtEnd?: () => boolean } = {}) {
    const inner = new FakeEngine(), made: FakeWidget[] = [], msgs: unknown[] = [], log: string[] = [], api = new FakeApi();
    const plain = api.presets, ask = api.json.bind(api);
    api.json = async <T,>(p: string) => { const m = /^\/tracks\/(\d+)$/.exec(p); api.presets = m && Number(m[1]) % 2 === 0 ? [{ preset: 'aac_160k', protocol: 'ctr-encrypted-hls' }] : plain; return ask<T>(p); };
    let pos = 0, on = false; const both: number[] = [];
    const base = inner.load.bind(inner); inner.load = async (u, at, auto) => { await base(u, at, auto); inner.emit('loading', at, 30); setTimeout(() => { on = auto; pos = at; }, 300); };
    const stop = inner.stop.bind(inner); inner.stop = async () => { on = false; await stop(); };
    setInterval(() => { if (on && made.some((w) => w.moving)) both.push(Date.now()); if (!on) return; pos += 0.25; if (pos >= 30) { on = false; inner.emit('ended', 30, 30); } else inner.emit('playing', pos, 30); }, 250);
    const eng = withWidget(inner, (id) => { const w = new FakeWidget(id, { dur: 30, ...(o.kinds?.[id] ?? {}) }); made.push(w); return w; });
    const pb = new NativePlayback({ api, engine: eng, emit: (m) => msgs.push(m), random: () => 0.5, crossfade: () => o.fade ?? 0, stopAtEnd: o.stopAtEnd, log: (what) => log.push(what) });
    const states = () => msgs.filter((m): m is SiteState => typeof (m as SiteState).title === 'string');
    return { pb, inner, made, both, log, states, last: () => states().at(-1)!, titles: () => states().map((s) => s.title).filter((t, i, a) => t !== a[i - 1]), notices: () => msgs.map((m) => (m as { notice?: string }).notice).filter(Boolean) };
  }
  const list = [1, 2, 3, 4].map((id) => track(id, { durationMs: 30_000 }));
  test.each([0, 6])('ordinary and protected ones take turns, crossfade %i s', async (fade) => {
    const q = queue({ fade }); q.pb.playTracks(list, 1); await run(5000); expect(q.last()).toMatchObject({ title: 'Track 1', asIs: false }); expect(q.made).toHaveLength(0);
    await run(12_000); expect(q.made.map((w) => w.id)).toEqual([2]); expect(q.made[0].heard).toHaveLength(0);       // got ready in time, silent
    await run(16_500); expect(q.last()).toMatchObject({ title: 'Track 2', asIs: true, playing: true }); expect(q.last().position).toBeGreaterThan(1);
    expect(q.pb.crossfadeLead()).toBe(0); await run(100_000);
    expect(q.titles()).toEqual(['Track 1', 'Track 2', 'Track 3', 'Track 4']); expect(q.both).toEqual([]); expect(q.inner.crossfades).toHaveLength(0); expect(q.log).not.toContain('engine_retry'); expect(q.notices()).toEqual([]); expect(q.made.map((w) => w.id)).toEqual([2, 4]);
  });
  test('the sleep timer knows that there is no crossfade into it', async () => {
    const q = queue({ fade: 6 }); q.pb.playTracks([1, 2].map((id) => track(id, { durationMs: 200_000 })), 1); await run(3000); expect(q.pb.crossfadeLead()).toBe(0);
    const p = queue({ fade: 6 }); p.pb.playTracks([1, 3].map((id) => track(id, { durationMs: 30_000 })), 1); await run(3000); expect(p.pb.crossfadeLead()).toBe(10);
  });
  test('pause, jump and "next" in the bar', async () => {
    const q = queue(); q.pb.playTracks(list, 2); await run(4000); q.pb.command('pause'); await run(1000); expect(q.last().playing).toBe(false); const n = q.made[0].heard.length; await run(2000); expect(q.made[0].heard).toHaveLength(n);
    q.pb.seekFraction(0.5); q.pb.command('play'); await run(2000); expect(q.last().position).toBeGreaterThan(15); expect(q.last().position).toBeLessThan(18);
    q.pb.command('next'); await run(2000); expect(q.last()).toMatchObject({ title: 'Track 3', asIs: false }); expect(q.made[0].closed).toBe(true); expect(q.both).toEqual([]);
  });
  test('repeat of one: again from the start, in the same player', async () => {
    const q = queue(); q.pb.setRepeat('one'); q.pb.playTracks(list, 2); await run(36_000); expect(q.titles()).toEqual(['Track 2']); expect(q.made).toHaveLength(1); expect(q.last().playing).toBe(true); expect(q.last().position).toBeLessThan(6);
  });
  test('the sleep timer ends with it: the next one is only loaded', async () => {
    const q = queue({ stopAtEnd: () => true }); q.pb.playTracks([list[1], list[3]], 2); await run(40_000); expect(q.last()).toMatchObject({ title: 'Track 4', playing: false }); expect(q.made.at(-1)!.heard).toHaveLength(0);
  });
  test('refused: skipped with its own words', async () => {
    const q = queue({ kinds: { 2: { deny: true } } }); q.pb.playTracks(list, 2); await run(12_000);
    expect(q.notices()[0]).toBe('Не удалось сыграть «Track 2»: трек защищён, SoundCloud не дал его сыграть. Включаю следующий.'); expect(q.last().title).toBe('Track 3'); expect(q.both).toEqual([]);
  });
});

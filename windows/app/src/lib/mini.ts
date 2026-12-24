// The mini player: the card in the main window and the small window over other programs (Mac: MiniPlayerWindow.swift).
// The small window is a second page with no player of its own: the main window sends it what plays (a snapshot) and it sends
// back only commands from the short list below. The main window checks every command before it runs it.
import { SLEEP_MINUTES, type SleepMode, type SleepView } from './sleep';
import type { ClockState, KeyValue, PlayerView } from './store';

/** What the player controls need: PlayerStore in the main window, RemotePlayer in the small one. */
export interface PlayerLike {
  getView(): PlayerView;
  subscribeView(cb: () => void): () => void;
  getClock(): ClockState;
  subscribeClock(cb: () => void): () => void;
  getSleep(): SleepView;
  subscribeSleep(cb: () => void): () => void;
  canSleepWithTrack(): boolean;
  togglePlay(): void;
  next(): void;
  previous(): void;
  toggleLike(): void;
  seek(fraction: number): void;
  sleepStart(m: SleepMode): void;
  sleepCancel(): void;
}

export interface MiniSnapshot { view: PlayerView; clock: ClockState; sleep: SleepView; canSleepWithTrack: boolean }

export type MiniCommand =
  | { name: 'togglePlay' } | { name: 'next' } | { name: 'previous' } | { name: 'toggleLike' }
  | { name: 'seek'; fraction: number }
  | { name: 'sleep'; mode: SleepMode }
  | { name: 'sleepCancel' };

const PLAIN = new Set(['togglePlay', 'next', 'previous', 'toggleLike', 'sleepCancel']);

/** A command from the small window, or null when it is not one of the allowed ones with good arguments. */
export function parseMiniCommand(x: unknown): MiniCommand | null {
  if (!x || typeof x !== 'object') return null;
  const o = x as Record<string, unknown>;
  if (typeof o.name !== 'string') return null;
  if (PLAIN.has(o.name)) return { name: o.name } as MiniCommand;
  if (o.name === 'seek') {
    const f = o.fraction;
    return typeof f === 'number' && Number.isFinite(f) && f >= 0 && f <= 1 ? { name: 'seek', fraction: f } : null;
  }
  if (o.name === 'sleep') {
    const m = o.mode as Record<string, unknown> | null;
    if (!m || typeof m !== 'object') return null;
    if (m.kind === 'endOfTrack') return { name: 'sleep', mode: { kind: 'endOfTrack' } };
    if (m.kind === 'minutes' && typeof m.minutes === 'number' && SLEEP_MINUTES.includes(m.minutes)) return { name: 'sleep', mode: { kind: 'minutes', minutes: m.minutes } };
  }
  return null;
}

export function applyMiniCommand(p: PlayerLike, c: MiniCommand) {
  switch (c.name) {
    case 'togglePlay': p.togglePlay(); break;
    case 'next': p.next(); break;
    case 'previous': p.previous(); break;
    case 'toggleLike': p.toggleLike(); break;
    case 'seek': p.seek(c.fraction); break;
    case 'sleep': p.sleepStart(c.mode); break;
    case 'sleepCancel': p.sleepCancel(); break;
  }
}

export function snapshotOf(p: PlayerLike): MiniSnapshot {
  return { view: p.getView(), clock: p.getClock(), sleep: p.getSleep(), canSleepWithTrack: p.canSleepWithTrack() };
}

/** Sends a snapshot now and after every change of the view, the position report or the sleep timer. Returns the stop. */
export function relaySnapshots(p: PlayerLike, send: (s: MiniSnapshot) => void): () => void {
  const push = () => send(snapshotOf(p));
  const offs = [p.subscribeView(push), p.subscribeClock(push), p.subscribeSleep(push)];
  push();
  return () => offs.forEach((f) => f());
}

/** The playing track's waveform for the small window: sent once for every track (the window has no network of its own). */
export interface MiniBars { url: string; bars: number[] }
export function parseMiniBars(x: unknown): MiniBars | null {
  if (!x || typeof x !== 'object') return null;
  const { url, bars } = x as Record<string, unknown>;
  return typeof url === 'string' && Array.isArray(bars) && bars.length <= 2000 && bars.every((v) => typeof v === 'number' && Number.isFinite(v)) ? { url, bars: bars as number[] } : null;
}
export function relayBars(p: Pick<PlayerLike, 'getView' | 'subscribeView'>, waveformFor: (url: string) => Promise<number[]>, send: (b: MiniBars) => void): () => void {
  let url = '', stopped = false;
  const push = () => {
    const now = p.getView().track.url;
    if (now === url) return;
    url = now;
    if (now) waveformFor(now).then((bars) => { if (!stopped && url === now) send({ url: now, bars: bars.map((v) => Math.round(v * 100) / 100) }); }, () => undefined);
  };
  const off = p.subscribeView(push);
  push();
  return () => { stopped = true; off(); };
}

/** The player as the small window sees it: the main window's snapshots in, commands out. */
export class RemotePlayer implements PlayerLike {
  private snap: MiniSnapshot | null = null;
  private view: PlayerView;
  private clock: ClockState = { position: 0, at: 0, duration: 0, playing: false };
  private sleep: SleepView = { mode: null, label: null };
  private canTrack = false;
  private viewSubs = new Set<() => void>();
  private clockSubs = new Set<() => void>();
  private sleepSubs = new Set<() => void>();

  constructor(private send: (c: MiniCommand) => void, empty: PlayerView) { this.view = empty; }

  /** True once the main window has answered. */
  get ready() { return this.snap !== null; }

  receive(s: MiniSnapshot) {
    this.snap = s;
    this.canTrack = s.canSleepWithTrack;
    if (JSON.stringify(s.view) !== JSON.stringify(this.view)) { this.view = s.view; this.viewSubs.forEach((f) => f()); }
    const c = s.clock;
    if (c.position !== this.clock.position || c.at !== this.clock.at || c.duration !== this.clock.duration || c.playing !== this.clock.playing) {
      this.clock = c; this.clockSubs.forEach((f) => f());
    }
    if (s.sleep.label !== this.sleep.label || JSON.stringify(s.sleep.mode) !== JSON.stringify(this.sleep.mode)) { this.sleep = s.sleep; this.sleepSubs.forEach((f) => f()); }
  }

  getView = () => this.view;
  getClock = () => this.clock;
  getSleep = () => this.sleep;
  subscribeView = (cb: () => void) => { this.viewSubs.add(cb); return () => { this.viewSubs.delete(cb); }; };
  subscribeClock = (cb: () => void) => { this.clockSubs.add(cb); return () => { this.clockSubs.delete(cb); }; };
  subscribeSleep = (cb: () => void) => { this.sleepSubs.add(cb); return () => { this.sleepSubs.delete(cb); }; };
  canSleepWithTrack() { return this.canTrack; }
  togglePlay() { this.send({ name: 'togglePlay' }); }
  next() { this.send({ name: 'next' }); }
  previous() { this.send({ name: 'previous' }); }
  toggleLike() { this.send({ name: 'toggleLike' }); }
  seek(fraction: number) { this.send({ name: 'seek', fraction: Math.min(1, Math.max(0, fraction)) }); }
  sleepStart(mode: SleepMode) { this.send({ name: 'sleep', mode }); }
  sleepCancel() { this.send({ name: 'sleepCancel' }); }
}

// ---- settings -------------------------------------------------------------------------------------
/** "Always on top" (on unless turned off) and "Open with Ctrl+Alt+M from any program" (on unless turned off). */
export interface MiniSettings { onTop: boolean; hotkey: boolean }
export const MINI_HOTKEY_TEXT = 'Ctrl+Alt+M';

export function loadMiniSettings(kv: KeyValue): MiniSettings {
  try { return { onTop: kv.get('sq.miniOnTop') !== '0', hotkey: kv.get('sq.miniHotkey') !== '0' }; } catch { return { onTop: true, hotkey: true }; }
}
export function saveMiniSettings(kv: KeyValue, s: MiniSettings) {
  try { kv.set('sq.miniOnTop', s.onTop ? '1' : '0'); kv.set('sq.miniHotkey', s.hotkey ? '1' : '0'); } catch { /* storage may be unavailable */ }
}

// The sleep timer (the same rules as the Mac app, Playback/SleepTimer.swift). It has no clock and no player of its own: it is
// told the time and what plays, and answers with what to do. At the end the sound fades over 20 seconds and the player is paused.
// The volume comes back only when the pause is confirmed: the site's player is paused by a click on its button, which can fail,
// and music must not come back loud at night. The person's own volume (the slider, sq.volume) is never touched.

export type SleepMode = { kind: 'minutes'; minutes: number } | { kind: 'endOfTrack' };
export const SLEEP_MINUTES = [15, 30, 45, 60, 90];

export interface SleepPlayback {
  id: string;                 // which track it is
  position: number;           // seconds
  duration: number;           // seconds, 0 while unknown (already shortened when the next track starts early, see store.ts)
  playing: boolean;
  starting: boolean;          // a start is on its way: the music can begin any moment
  reportedAt: number;         // ms, when the position was reported
}

export type SleepEffect =
  | { kind: 'gain'; gain: number }      // multiply the person's volume by this
  | { kind: 'pause' }
  | { kind: 'finished' }                // paused, the volume is back
  | { kind: 'stuck' };                  // the player does not pause: tell the person (the sound stays off, the tries go on)

type Phase = { kind: 'idle' } | { kind: 'running' } | { kind: 'pausing'; tries: number; since: number };

export const SLEEP = {
  fade: 20,
  confirmAfter: 2,            // the bar shows the wished state for 1.5 s, then the page's real one
  quickTries: 3,
  slowRetry: 10,
  endSlack: 0.35,             // the end of a track counts as reached this close to it, so the next one does not start
};

/** Quiet towards the end: the ear hears a square curve as an even fade. */
export function sleepCurve(remaining: number, length: number): number {
  if (!(length > 0)) return remaining > 0 ? 1 : 0;
  const x = Math.min(1, Math.max(0, remaining / length));
  return x * x;
}

/** Seconds left of the track. Reports come once a second, in between the position moves on by itself (2 s at most: a stalled stream stands still). */
export function trackRemaining(p: SleepPlayback, nowMs: number): number | null {
  if (!(p.duration > 0)) return null;
  const since = p.playing ? Math.min(2, Math.max(0, (nowMs - p.reportedAt) / 1000)) : 0;
  return Math.max(0, p.duration - p.position - since);
}

/** "42 м", in the last minute "0:45". */
export function sleepLabel(seconds: number): string {
  const s = Math.ceil(Math.max(0, seconds));
  return s > 60 ? `${Math.floor((s + 59) / 60)} м` : `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

export class SleepLogic {
  phase: Phase = { kind: 'idle' };
  mode: SleepMode | null = null;
  gain = 1;
  remaining: number | null = null;      // null: not known (a track without a length)
  private deadline = 0;
  private fadeLength = SLEEP.fade;
  private trackId = '';
  private last: { now: number; remaining: number } | null = null;
  private userChangeUntil = 0;

  get active() { return this.phase.kind !== 'idle'; }

  private reset() {
    this.phase = { kind: 'idle' }; this.mode = null; this.remaining = null; this.deadline = 0; this.fadeLength = SLEEP.fade;
    this.trackId = ''; this.last = null; this.userChangeUntil = 0;
  }

  start(m: SleepMode, now: number, p: SleepPlayback): SleepEffect[] {
    const out = this.setGain(1);                        // a running timer is replaced
    this.reset();
    this.mode = m;
    this.phase = { kind: 'running' };
    this.trackId = p.id;
    if (m.kind === 'minutes') this.deadline = now + m.minutes * 60_000;
    else { const r = trackRemaining(p, now); if (r !== null) this.fadeLength = Math.min(SLEEP.fade, r); }
    return out.concat(this.step(now, p));
  }

  /** Stops the timer; the volume goes back. */
  cancel(): SleepEffect[] {
    const out = this.setGain(1);
    this.reset();
    return out;
  }

  /** The person pressed Play or started a track: when the timer is just finishing, it lets go. */
  userPlays(): SleepEffect[] { return this.phase.kind === 'pausing' ? this.cancel() : []; }

  /** The person is changing the track (it arrives within `seconds`): "end of track" then means the new one. */
  userChangesTrack(now: number, seconds: number) { this.userChangeUntil = now + seconds * 1000; }

  step(now: number, p: SleepPlayback): SleepEffect[] {
    const ph = this.phase;
    if (ph.kind === 'idle') return [];
    if (ph.kind === 'pausing') {
      const waited = (now - ph.since) / 1000;
      if (waited < SLEEP.confirmAfter) return [];
      if (!p.playing && !p.starting) return [...this.cancel(), { kind: 'finished' }];
      if (ph.tries < SLEEP.quickTries) { this.phase = { kind: 'pausing', tries: ph.tries + 1, since: now }; return [{ kind: 'pause' }]; }
      if (ph.tries === SLEEP.quickTries) { this.phase = { kind: 'pausing', tries: ph.tries + 1, since: now }; return [{ kind: 'pause' }, { kind: 'stuck' }]; }
      if (waited < SLEEP.slowRetry) return [];
      this.phase = { kind: 'pausing', tries: ph.tries + 1, since: now };
      return [{ kind: 'pause' }];
    }
    if (this.mode?.kind !== 'endOfTrack') {
      const r = (this.deadline - now) / 1000;
      this.remaining = Math.max(0, r);
      if (r <= 0) return this.finish(now);
      return this.setGain(sleepCurve(r, SLEEP.fade));
    }
    return this.stepTrack(now, p);
  }

  private stepTrack(now: number, p: SleepPlayback): SleepEffect[] {
    if (p.id !== this.trackId) {
      // The track ended by itself while the sound was fading: this was the end the person asked for.
      if (this.gain < 1 && now >= this.userChangeUntil) return this.finish(now);
      this.trackId = p.id;
      this.userChangeUntil = 0;
      this.fadeLength = 0;                                // taken anew below
      this.last = null;
    }
    const r = trackRemaining(p, now);
    if (r === null) { this.remaining = null; return []; }
    this.remaining = r;
    if (r <= SLEEP.endSlack) return this.finish(now);
    // Farther from the end than the fade (a new track, a seek back): the full fade again. Sought forward into the
    // last seconds: what is left is the fade, so the sound does not drop at once.
    if (r > this.fadeLength) this.fadeLength = Math.min(SLEEP.fade, r);
    else if (this.gain >= 1 && this.last && this.last.remaining - r > (now - this.last.now) / 1000 + 3) this.fadeLength = r;
    this.last = { now, remaining: r };
    return this.setGain(sleepCurve(r, this.fadeLength));
  }

  private finish(now: number): SleepEffect[] {
    this.remaining = 0;
    this.phase = { kind: 'pausing', tries: 1, since: now };
    return [...this.setGain(0), { kind: 'pause' }];
  }

  private setGain(g: number): SleepEffect[] {
    if (g === this.gain) return [];
    this.gain = g;
    return [{ kind: 'gain', gain: g }];
  }
}

export interface SleepView { mode: SleepMode | null; label: string | null }

/** The running timer: ticks `SleepLogic` four times a second while it is on (not at all otherwise) and publishes the time left as
 *  a short text, so the player bar redraws once a minute and not on every tick. */
export class SleepTimer {
  private logic = new SleepLogic();
  private timer: ReturnType<typeof setInterval> | undefined;
  private view: SleepView = { mode: null, label: null };
  private subs = new Set<() => void>();

  constructor(private d: { playback: () => SleepPlayback; perform: (e: SleepEffect) => void; now?: () => number }) {}

  private now() { return this.d.now ? this.d.now() : Date.now(); }
  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };

  canEndWithTrack(): boolean { const p = this.d.playback(); return p.id !== '' && p.duration > 0; }

  start(m: SleepMode) {
    if (m.kind === 'endOfTrack' && !this.canEndWithTrack()) return;
    if (m.kind === 'minutes' && !(m.minutes > 0)) return;
    this.apply(this.logic.start(m, this.now(), this.d.playback()));
  }
  cancel() { this.apply(this.logic.cancel()); }
  userPlays() { this.apply(this.logic.userPlays()); }
  userChangesTrack(seconds: number) { this.logic.userChangesTrack(this.now(), seconds); }
  tick() { this.apply(this.logic.step(this.now(), this.d.playback())); }
  dispose() { if (this.timer) clearInterval(this.timer); this.timer = undefined; this.subs.clear(); }

  private apply(effects: SleepEffect[]) {
    effects.forEach((e) => this.d.perform(e));
    const label = this.logic.active ? (this.logic.remaining === null ? '…' : sleepLabel(this.logic.remaining)) : null;
    if (this.view.mode !== this.logic.mode || this.view.label !== label) {
      this.view = { mode: this.logic.mode, label };
      this.subs.forEach((f) => f());
    }
    if (this.logic.active && !this.timer) this.timer = setInterval(() => this.tick(), 250);
    else if (!this.logic.active && this.timer) { clearInterval(this.timer); this.timer = undefined; }
  }
}

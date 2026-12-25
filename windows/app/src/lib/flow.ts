// How one track takes the place of another (0.14.0, Mac: Design/Flow/TrackFlow.swift). The player tells what happens to the sound
// (a signal), the pictures that show the track (cover, waveform, names) draw it as a wave of the same length: while two tracks are
// mixed, the wave goes by the clock of the new track, the same that moves the two loudnesses, so a pause or a slow network stops
// both together. No timers and no window here.

/** A clock of a wave: at `at` (ms) so many seconds of it had passed, and how fast it goes on (0: it stands). */
export interface FlowClock { elapsed: number; at: number; rate: number }
export interface FlowWave {
  id: number;
  seconds: number;
  /** The old track is still heard for so many seconds. */
  tail: number;
  /** The two tracks sound together (otherwise only the picture moves). */
  mixing: boolean;
}
export type FlowSignal =
  /** Another track, told before anything on the screen changes: mixed into the old one over `seconds`, which sounds for `tail` more seconds; or at once (0, 0). */
  | { kind: 'began'; seconds: number; tail: number }
  /** So many seconds into the mixing. */
  | { kind: 'at'; elapsed: number; running: boolean }
  /** It stands still where it is (a pause was pressed, the engine has not answered yet). */
  | { kind: 'hold' }
  /** The mixing is over, or was cut short by a seek. */
  | { kind: 'ended' };

/** What will probably play next: the pictures get its cover and waveform ready. */
export interface FlowComing { artwork: string; url: string }
export interface FlowState { wave: FlowWave | null; clock: FlowClock; over: boolean; coming: FlowComing | null }
export const NO_FLOW: FlowState = { wave: null, clock: { elapsed: 0, at: 0, rate: 0 }, over: true, coming: null };

/** A change without mixing (Next, a chosen track, a track that just ended). */
export const FLOW_SHORT = 0.45;
/** What is left of a wave when the mixing is cut short. */
export const FLOW_HURRY = 0.25;
/** The wave may be this far from the sound before it is set right. */
export const FLOW_SLIP = 0.12;

export const elapsedAt = (c: FlowClock, now: number) => c.elapsed + (Math.max(0, now - c.at) / 1000) * c.rate;
/** 0...1 of the wave that goes on; 1 when there is none. */
export function flowProgress(s: Pick<FlowState, 'wave' | 'clock'>, now: number): number {
  return s.wave ? Math.min(1, Math.max(0, elapsedAt(s.clock, now) / s.wave.seconds)) : 1;
}

export function isFlowSignal(x: unknown): x is FlowSignal {
  if (!x || typeof x !== 'object') return false;
  const o = x as Record<string, unknown>;
  const num = (v: unknown) => typeof v === 'number' && Number.isFinite(v) && v >= 0;
  return o.kind === 'hold' || o.kind === 'ended' || (o.kind === 'began' && num(o.seconds) && num(o.tail)) || (o.kind === 'at' && num(o.elapsed) && typeof o.running === 'boolean');
}

/** The state after a signal; the same object when nothing changes. */
export function flowNext(s: FlowState, m: FlowSignal, now: number): FlowState {
  if (m.kind === 'began') {
    const mixing = m.seconds > 0;
    return {
      wave: { id: (s.wave?.id ?? 0) + 1, seconds: mixing ? m.seconds : FLOW_SHORT, tail: mixing ? m.tail : 0, mixing },
      clock: { elapsed: 0, at: now, rate: mixing ? 0 : 1 },        // a mixed one stands until the new track really moves
      over: false, coming: null,
    };
  }
  const w = s.wave;
  if (!w || !w.mixing || s.over) return s;
  const here = Math.min(w.seconds, elapsedAt(s.clock, now));
  if (m.kind === 'at') {
    const rate = m.running ? 1 : 0;
    if (rate === s.clock.rate && Math.abs(here - m.elapsed) <= FLOW_SLIP) return s;
    return { ...s, clock: { elapsed: Math.min(w.seconds, m.elapsed), at: now, rate } };
  }
  if (m.kind === 'hold') return s.clock.rate === 0 ? s : { ...s, clock: { elapsed: here, at: now, rate: 0 } };
  return { ...s, clock: { elapsed: here, at: now, rate: Math.max(1, (w.seconds - here) / FLOW_HURRY) }, over: true };
}

/** What a view needs of the player to draw the change of a track. */
export interface FlowSource { getFlow(): FlowState; subscribeFlow(cb: () => void): () => void }

export class TrackFlow implements FlowSource {
  private state = NO_FLOW;
  private subs = new Set<() => void>();
  constructor(private now: () => number = () => Date.now()) {}
  getFlow = () => this.state;
  subscribeFlow = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  take(m: FlowSignal) { this.set(flowNext(this.state, m, this.now())); }
  coming(c: FlowComing | null) { this.set({ ...this.state, coming: c }); }
  /** The small window: the main window's state as it is (both count the same milliseconds). */
  set(s: FlowState) {
    if (s === this.state) return;
    this.state = s;
    this.subs.forEach((f) => f());
  }
}

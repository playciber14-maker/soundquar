// One wave in one view: along with the sound, or, when that is (nearly) over or nothing is mixed, a short one of its own.
import { FLOW_HURRY, FLOW_SHORT, elapsedAt, flowProgress, type FlowClock, type FlowSource, type FlowWave } from '../../lib/flow';

/** How much a view may move right now. wave: the full picture; fade: the new one simply appears; none: nobody can see it. */
export type FlowMotion = 'wave' | 'fade' | 'none';

/** How long a change waits for its picture (ms). */
export const FLOW_PATIENCE = 2500;

/** The wave a view has to draw when its track changes now: one it has not drawn yet and that has only just begun. */
export function freshWave(flow: FlowSource, drawn: number, now = Date.now()): FlowWave | null {
  const s = flow.getFlow(), w = s.wave;
  if (!w || w.id === drawn) return null;
  if (w.mixing) return flowProgress(s, now) < 1 ? w : null;
  return now - s.clock.at < FLOW_PATIENCE ? w : null;
}

export interface Run { stop(): void; readonly seconds: number }

/** `draw` is called with 0...1 and the seconds that have passed, for every frame while the clock goes; `done` once at the end. */
export function runFlow(o: { flow: FlowSource; wave: FlowWave; motion: FlowMotion; draw(p: number, elapsed: number): void; done(): void }): Run {
  const s0 = o.flow.getFlow();
  const follows = o.wave.mixing && s0.wave?.id === o.wave.id && flowProgress(s0, Date.now()) < 0.9;
  const seconds = follows ? o.wave.seconds : o.motion === 'fade' ? FLOW_HURRY : FLOW_SHORT;
  let clock: FlowClock = follows ? s0.clock : { elapsed: 0, at: Date.now(), rate: 1 };
  let raf = 0, over = false;
  const stop = () => { over = true; if (raf) cancelAnimationFrame(raf); raf = 0; off(); };
  const frame = () => {
    raf = 0;
    if (over) return;
    const e = Math.min(seconds, elapsedAt(clock, Date.now()));
    if (e >= seconds) { stop(); o.done(); return; }
    o.draw(e / seconds, e);
    if (clock.rate > 0) raf = requestAnimationFrame(frame);
  };
  const off = follows ? o.flow.subscribeFlow(() => {
    const s = o.flow.getFlow();
    if (over || s.wave?.id !== o.wave.id || s.clock === clock) return;      // another wave: the view hears of it with its track
    clock = s.clock;
    if (!raf) raf = requestAnimationFrame(frame);
  }) : () => undefined;
  frame();
  return { stop, seconds };
}

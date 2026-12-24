// One painter for the window, and the beat every moving thing of the theme shares. It sleeps when nothing moves, when the
// window cannot be seen, and slows down on a computer that does not keep up.
import { GLPainter } from './gl';
import { FlatPainter } from './flat';
import type { Painter } from './painter';
import type { XRayModel } from './model';

let painter: Painter | null = null, loading = false, lostTimes = 0;
const waiting = new Set<() => void>();
const tell = () => { for (const f of [...waiting]) f(); };
/** Called when the painter is there, is another one, or has got a picture it was waiting for. */
export function onPainter(f: () => void): () => void { waiting.add(f); return () => { waiting.delete(f); }; }
export const currentPainter = () => painter;
export function forget(m: XRayModel) { if (painter instanceof GLPainter) painter.forget(m); }

const wantsFlat = () => typeof location !== 'undefined' && new URLSearchParams(location.search).has('nogl');         // to look at the still table
export function preparePainter(): void {
  if (painter || loading || typeof document === 'undefined') return;
  loading = true;
  void (async () => {
    let made: Painter | null = null;
    if (!wantsFlat() && lostTimes < 2) {
      try {
        const blob = await (await fetch('/ribs/atlas.png')).blob();
        const picture = await createImageBitmap(blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' });
        // the driver restarted or the card was unplugged: start again, twice at most
        made = GLPainter.make(picture, () => { painter = null; lostTimes++; setTimeout(preparePainter, 600); tell(); });
        picture.close();
      } catch { /* the still table is drawn instead */ }
    }
    painter = made ?? new FlatPainter(tell);
    loading = false; tell();
  })();
}

// ---- the beat ----
interface Entry { beat: (now: number) => number; due: number }

/** How much the computer keeps up: 0 all is well, 1 fewer frames, 2 a still table that moves once a second. */
export class Load {
  level = 0;
  private late: number[] = []; private raisedAt = 0; private times = 0;
  /** `gap`: milliseconds since the last frame, `asked`: how long the wait was meant to be (0: the very next frame).
   *  Returns true when the level has changed. */
  add(gap: number, asked: number, now: number): boolean {
    if (gap > 600) { this.late = []; return false; }                          // the page was asleep, not slow
    if (this.level === 0 && asked > 0) return false;                          // only frames in a row say how fast it can go
    this.late.push(gap - asked);
    if (this.late.length < 90) return false;
    const mid = this.late.sort((a, b) => a - b)[45];
    this.late = [];
    if (this.level < 2 && mid > (this.level === 0 ? 26 : 50)) { this.level++; this.raisedAt = now; this.times++; return true; }
    return false;
  }
  /** A slow minute may have been another program: after two minutes one step back, later after four, eight... */
  rest(now: number): boolean {
    if (this.level === 0 || now - this.raisedAt < 120_000 * 2 ** Math.min(6, this.times - 1)) return false;
    this.level--; this.raisedAt = now; return true;
  }
  rate(wanted: number): number { return this.level === 0 ? wanted : this.level === 1 ? Math.min(30, wanted * 0.6) : 1; }
}
export const load = new Load();
const entries = new Map<object, Entry>();
let raf = 0, timer = 0, lastRaf = 0, asked = 0, seen = true;

function tick(now: number) {
  raf = 0;
  if (lastRaf > 0 && load.add(now - lastRaf, asked, now)) tell();
  if (load.rest(now)) tell();
  let next = Infinity;
  lastRaf = entries.size > 0 ? now : 0;
  for (const [k, e] of [...entries]) {
    if (e.due <= now + 4) {
      const fps = e.beat(now);
      if (!entries.has(k)) continue;
      if (fps <= 0) { entries.delete(k); continue; }
      const step = 1000 / fps;
      e.due = e.due + step > now ? e.due + step : now + step / 2;
    }
    next = Math.min(next, e.due);
  }
  plan(next - now);
}
function plan(wait: number) {
  if (raf || timer || !seen || entries.size === 0) return;
  if (wait < 21) { asked = 0; raf = requestAnimationFrame(tick); return; }
  asked = Math.min(1000, wait);
  timer = window.setTimeout(() => { timer = 0; raf = requestAnimationFrame(tick); }, asked - 9);
}
/** Calls `beat` from the next frame on, as often as it asks; it returns the wanted frames per second, 0 to sleep. */
export function wake(key: object, beat: (now: number) => number) {
  const e = entries.get(key), now = performance.now();
  if (e) { e.beat = beat; e.due = Math.min(e.due, now); } else entries.set(key, { beat, due: now });
  if (timer) { clearTimeout(timer); timer = 0; lastRaf = 0; }
  plan(0);
}
export function hush(key: object) { entries.delete(key); }
/** The window is minimised, in the tray or covered: nothing is drawn at all until it is back. */
export function setSeen(v: boolean) {
  if (v === seen) return;
  seen = v; lastRaf = 0;
  if (!v) { cancelAnimationFrame(raf); clearTimeout(timer); raf = 0; timer = 0; } else { tell(); plan(0); }
}
export const isSeen = () => seen;
/** The player card lies over the window: what is under it stands still (a moving picture under a blur costs the most). */
let curtain: Element | null = null;
export function setCurtain(e: Element | null) { curtain = e; document.documentElement.toggleAttribute('data-curtain', !!e); tell(); }
export const covered = (e: Element) => curtain !== null && !curtain.contains(e);
/** For checks: how many things keep the beat now. */
export const beating = () => entries.size;

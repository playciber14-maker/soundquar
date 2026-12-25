// The playing track's waveform (played part in the accent colour) and how it gives way to the next one (Mac: SmoothWave.swift):
// the new bars come over the old ones from left to right, the old played part runs on to its end, and a light of the accent colour
// goes where the two meet. A track without a waveform is a thin line; a line that stands still is the page's own (it grows under
// the pointer), here it is drawn only while it changes: then the parent has `data-flow` and its line hides (index.css).
import { memo, useLayoutEffect, useRef } from 'react';
import { isPlain } from '../../lib/design';
import type { FlowSource, FlowWave } from '../../lib/flow';
import { useDesign } from '../design';
import { behind, edgePlace, makeEdge, wipe } from './edge';
import { freshWave, runFlow, type FlowMotion, type Run } from './run';
import { useFlowMotion } from './useFlowMotion';

/** A plain change waits so long (ms) for the new waveform before the old one leaves. */
export const BARS_PATIENCE = 1200;
const APPEAR = 0.25;

interface Shown { id: string; bars: number[]; progress: number }
interface BarsLook { hero: boolean; line: boolean; pixel: boolean; plain: boolean; motion: FlowMotion }
/** What leaves: a waveform that goes on for `tail` seconds, or (a change in the middle of a change) the picture as it was. */
interface Old { shown: Shown; tail: number; still: HTMLCanvasElement | null }

/** How far the old track's played part has come: it is heard to its end while the new one comes in. */
export const oldProgress = (at: number, tail: number, elapsed: number) => (tail > 0 ? at + (1 - at) * Math.min(1, elapsed / tail) : at);

class BarsChange {
  private look: BarsLook = { hero: false, line: false, pixel: false, plain: false, motion: 'wave' };
  private shown: Shown | null = null;
  private drawn: number;
  private old: Old | null = null;
  private wave: FlowWave | null = null;           // waits for the new waveform
  private run: Run | null = null;
  private patience: ReturnType<typeof setTimeout> | undefined;
  private off: () => void;

  constructor(private canvas: HTMLCanvasElement, private flow: FlowSource) {
    this.drawn = flow.getFlow().wave?.id ?? 0;
    const host = canvas.parentElement;
    if (!host || typeof ResizeObserver === 'undefined') { this.off = () => undefined; return; }
    const ro = new ResizeObserver(() => { if (!this.run) this.rest(); });
    ro.observe(host);
    this.off = () => ro.disconnect();
  }

  set(next: Shown, look: BarsLook) {
    const was = this.shown;
    this.shown = next;
    this.look = look;
    if (look.motion === 'none') { this.end(); return; }
    if (was && was.id !== next.id) {
      const w = freshWave(this.flow, this.drawn);
      if (w) { this.drawn = w.id; this.begin(w, was); return; }
      this.end();
      return;
    }
    if (this.wave && next.bars.length > 0) { this.go(this.wave); return; }
    // a waveform that comes after its track appears instead of jumping in
    if (was && !look.line && !this.old && was.bars.length === 0 && next.bars.length > 0) { this.appear(was); return; }
    if (!this.run) this.rest();
  }

  dispose() { this.end(false); this.off(); }

  private begin(w: FlowWave, was: Shown) {
    if (this.wave && this.old && !w.mixing) { this.wait(w); return; }             // Next once more: the track between was never seen
    const still = this.run ? this.copy() : null;
    this.stop();
    this.old = { shown: was, tail: w.mixing ? w.tail : 0, still };
    if (w.mixing || this.look.line || (this.shown?.bars.length ?? 0) > 0) this.go(w); else this.wait(w);
  }
  private wait(w: FlowWave) {
    clearTimeout(this.patience);
    this.wave = w;
    this.patience = setTimeout(() => { if (this.wave) this.go(this.wave); }, BARS_PATIENCE);
    this.frame(0, 0, false);
  }
  private go(w: FlowWave) {
    clearTimeout(this.patience);
    this.wave = null;
    const { motion } = this.look;
    this.run = runFlow({ flow: this.flow, wave: w, motion, draw: (p, e) => this.frame(p, e, motion === 'fade'), done: () => { this.run = null; this.end(); } });
  }
  private appear(was: Shown) {
    this.old = { shown: was, tail: 0, still: null };
    const wave: FlowWave = { id: -1, seconds: APPEAR, tail: 0, mixing: false };
    this.run = runFlow({ flow: this.flow, wave, motion: 'fade', draw: (p, e) => this.frame(p, e, true), done: () => { this.run = null; this.end(); } });
  }
  private stop() {
    clearTimeout(this.patience);
    this.run?.stop();
    this.run = null; this.wave = null;
  }
  private end(rest = true) {
    this.stop();
    this.old = null;
    if (rest) this.rest();
  }
  private copy(): HTMLCanvasElement {
    const c = document.createElement('canvas');
    c.width = this.canvas.width; c.height = this.canvas.height;
    if (c.width > 0 && c.height > 0) c.getContext('2d')?.drawImage(this.canvas, 0, 0);
    return c;
  }

  /** The canvas in its present size, empty. */
  private open(): { g: CanvasRenderingContext2D; w: number; h: number; k: number } | null {
    const c = this.canvas, host = c.parentElement;
    if (!host || host.clientWidth < 2) return null;
    const k = window.devicePixelRatio || 1, w = Math.round(host.clientWidth * k), h = Math.round(host.clientHeight * k);
    if (c.width !== w || c.height !== h) { c.width = w; c.height = h; }
    const g = c.getContext('2d');
    if (!g) return null;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.globalAlpha = 1;
    g.globalCompositeOperation = 'source-over';
    g.clearRect(0, 0, w, h);
    return { g, w, h, k };
  }
  private colours() {
    const s = getComputedStyle(this.canvas);
    return { on: s.getPropertyValue('--color-accent').trim() || '#b44cf0', rest: s.getPropertyValue('--color-fade').trim() || '#ffffff' };   // black on the light looks, white on the dark ones
  }
  private put(g: CanvasRenderingContext2D, s: Shown, W: number, H: number, k: number, c: { on: string; rest: string }, alpha = 1) {
    const w = W / k, h = H / k, n = s.bars.length;
    g.save();
    g.scale(k, k);
    if (n > 0) {
      const step = w / n, bw = Math.max(1, step - 1.5);
      for (let i = 0; i < n; i++) {
        const bh = Math.max(3, s.bars[i] * (h - 2)), played = (i + 0.5) / n <= s.progress;
        g.fillStyle = played ? c.on : c.rest; g.globalAlpha = (played ? 1 : 0.22) * alpha;
        g.beginPath();
        g.roundRect(i * step, (h - bh) / 2, bw, bh, Math.min(1.5, bw / 2));
        g.fill();
      }
    } else {
      const t = this.look.hero ? 6 : 4, y = (h - t) / 2;
      g.fillStyle = c.rest; g.globalAlpha = (this.look.line ? 0.12 : 0.1) * alpha;
      g.beginPath(); g.roundRect(0, y, w, t, t / 2); g.fill();
      if (s.progress > 0) { g.fillStyle = c.on; g.globalAlpha = alpha; g.beginPath(); g.roundRect(0, y, Math.max(0.01, w * s.progress), t, t / 2); g.fill(); }
    }
    g.restore();
  }

  /** Nothing changes: the waveform itself; a line is the page's own. */
  private rest() {
    if (this.old && !this.run) { this.frame(0, 0, false); return; }                // it waits: what was there stays
    const o = this.open(), s = this.shown;
    delete this.canvas.parentElement?.dataset.flow;
    if (o && s && s.bars.length > 0) this.put(o.g, s, o.w, o.h, o.k, this.colours());
  }
  private frame(p: number, elapsed: number, fade: boolean) {
    const o = this.open(), old = this.old, s = this.shown;
    if (!o || !old || !s) return;
    this.canvas.parentElement!.dataset.flow = '';
    const { g, w, h, k } = o, c = this.colours(), { hero, pixel, plain } = this.look;
    const leave = (alpha: number) => {
      if (old.still) { g.globalAlpha = alpha; g.drawImage(old.still, 0, 0, w, h); g.globalAlpha = 1; } else this.put(g, { ...old.shown, progress: oldProgress(old.shown.progress, old.tail, elapsed) }, w, h, k, c, alpha);
    };
    if (fade) { leave(1 - p); this.put(g, s, w, h, k, c, p); return; }
    const e = makeEdge(pixel ? 'pixel' : 'soft', w, h, hero ? 0.07 : 0.05);
    leave(1);
    if (p <= 0) return;
    wipe(g, e, p);
    behind(g, e, p, (t) => this.put(t, s, w, h, k, c));
    if (plain) return;
    // a light of the accent colour where the two meet
    g.save();
    g.fillStyle = c.on;
    const accent = typeof g.fillStyle === 'string' && /^#[0-9a-f]{6}$/i.test(g.fillStyle) ? g.fillStyle : '#b44cf0';
    g.translate(edgePlace(e, p), h / 2);
    g.scale((h * (hero ? 1.9 : 2.8)) / 2, h / 2);
    const l = g.createRadialGradient(0, 0, 0, 0, 0, 1);
    l.addColorStop(0, `${accent}4d`); l.addColorStop(1, `${accent}00`);
    g.globalAlpha = Math.min(1, 2 * Math.sin(Math.PI * p));
    g.fillStyle = l;
    g.fillRect(-1, -1, 2, 2);
    g.restore();
  }
}

/** `id`: the track these bars belong to. `line`: a view that never has a waveform (the card and the small window). */
export const BarsWave = memo(function BarsWave({ flow, id, bars, progress, hero = false, line = false }: { flow: FlowSource; id: string; bars: number[]; progress: number; hero?: boolean; line?: boolean }) {
  const canvas = useRef<HTMLCanvasElement>(null), change = useRef<BarsChange | null>(null);
  const { preset } = useDesign(), { motion } = useFlowMotion();
  useLayoutEffect(() => {
    const c = new BarsChange(canvas.current!, flow);
    change.current = c;
    return () => { c.dispose(); change.current = null; };
  }, [flow]);
  useLayoutEffect(() => {
    change.current?.set({ id, bars, progress }, { hero, line, pixel: preset === 'cute', plain: isPlain(preset), motion });
  }, [flow, id, bars, progress, hero, line, preset, motion]);
  return <canvas ref={canvas} aria-hidden className="pointer-events-none absolute inset-0 size-full" />;
});

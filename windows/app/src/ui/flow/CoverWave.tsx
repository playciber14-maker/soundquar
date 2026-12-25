// The change of a cover drawn as a wave (Mac: Design/Flow/CoverWave.swift): the new picture comes over the old one from left to
// right, its edge in the character of the look. A canvas over the live cover, there only while a change goes on: at the end both
// show the same and it is taken away.
import { memo, useEffect, useLayoutEffect, useRef } from 'react';
import type { FlowSource, FlowWave } from '../../lib/flow';
import { artworkSized } from '../../lib/models';
import { behind, edgePlace, makeEdge, type Edge, type Look } from './edge';
import { dressed, picture, standIn, type Stand } from './pictures';
import { FLOW_PATIENCE, freshWave, runFlow, type FlowMotion, type Run } from './run';

/** `negative`: a filter that makes the picture a negative ("На рёбрах": the new cover comes so and develops behind the beam). */
export interface CoverLook { look: Look; motion: FlowMotion; calm: boolean; cells: number; negative: string }
interface Shown { src: string | null; stand: Stand; img: HTMLImageElement | null }
type Pic = HTMLCanvasElement;

const settle = (p: number) => 1 - Math.pow(1 - p, 4);
const SOFT: Record<Look, number> = { soft: 0.24, smoke: 0.34, pixel: 0.24, gloss: 0.24, glitch: 0.24, film: 0.1 };

/** One frame at 0...1 of the wave. `film`: the new cover as a negative, which develops behind the beam ("На рёбрах"). */
export function drawCover(g: CanvasRenderingContext2D, look: Look, calm: boolean, old: Pic, fresh: Pic, film: Pic | null, p: number) {
  const { width: w, height: h } = g.canvas, lit = Math.sin(Math.PI * p);
  const put = (t: CanvasRenderingContext2D, pic: Pic, zoom: number, dx: number) => t.drawImage(pic, (w - w * zoom) / 2 + dx, (h - h * zoom) / 2, w * zoom, h * zoom);
  g.globalAlpha = 1;
  // the old one drifts off and darkens
  put(g, old, 1 + 0.12 * p, -w * 0.05 * p);
  g.fillStyle = `rgba(0,0,0,${0.22 * p})`;
  g.fillRect(0, 0, w, h);
  // the new one comes to rest behind the edge
  const e = makeEdge(look === 'smoke' || look === 'pixel' || look === 'film' ? look : 'soft', w, h, SOFT[look]), k = settle(p);
  const come = (x: Edge, pic: Pic) => behind(g, x, p, (t) => put(t, pic, 1.12 - 0.12 * k, w * 0.05 * (1 - k)));
  if (film) { come(e, film); come(makeEdge('soft', w, h, 0.3), fresh); } else come(e, fresh);       // it develops half a cover behind the beam
  const x = edgePlace(e, p);
  const beam = (half: number, colour: string, top: number, tilt: number) => {
    const l = g.createLinearGradient(x - half, 0, x + half, tilt);
    l.addColorStop(0, `rgba(${colour},0)`); l.addColorStop(0.5, `rgba(${colour},${top * lit})`); l.addColorStop(1, `rgba(${colour},0)`);
    g.fillStyle = l;
    g.fillRect(0, 0, w, h);
  };
  if (look === 'gloss') beam(w * 0.16, '255,255,255', 0.75, h * 0.25);
  if (look === 'film') beam(w * 0.12, '235,250,255', 0.9, 0);
  if (look === 'glitch' && !calm) {
    const n = h > 120 ? 20 : 8, beat = Math.floor(p * 30);
    for (let i = 0; i < n; i++) {
      if (Math.abs(Math.sin(i * 12.9 + beat * 3.7)) <= 0.62) continue;
      const y = Math.round((i * h) / n), H = Math.round(((i + 1) * h) / n) - y, L = w * (0.1 + 0.16 * Math.abs(Math.sin(i * 5.1)));
      const s = Math.sin(i * 12.9), green = s > 0, at = x - L * 0.6, bar = Math.max(1, w * 0.008);
      g.save();
      g.beginPath(); g.rect(at, y, L, H); g.clip();
      g.globalAlpha = 0.95;
      put(g, green ? fresh : old, 1.05, s * w * 0.07);
      g.fillStyle = green ? 'rgba(57,255,106,.3)' : 'rgba(176,38,255,.4)'; g.fillRect(at, y, L, H);
      g.fillStyle = green ? '#39ff6a' : '#b026ff'; g.fillRect(at + L - bar, y, bar, H);
      g.restore();
    }
  }
}

/** What happens over one cover. */
class CoverChange {
  look: CoverLook = { look: 'soft', motion: 'wave', calm: false, cells: 0, negative: '' };
  private shown: Shown | null = null;
  private drawn: number;
  private run: Run | null = null;
  private patience: ReturnType<typeof setTimeout> | undefined;
  private leaving: Animation | null = null;
  private turn = 0;                              // an answer for a cover that is not shown any more is dropped

  constructor(private canvas: HTMLCanvasElement, private flow: FlowSource) {
    this.drawn = flow.getFlow().wave?.id ?? 0;
  }

  setLook(l: CoverLook) {
    this.look = l;
    if (l.motion === 'none') this.clear();
  }

  /** The live cover shows this now (called before it is painted). */
  show(src: string | null, stand: Stand) {
    const was = this.shown;
    if (was && was.src === src && (src !== null || was.stand.from === stand.from)) return;
    const next: Shown = { src, stand, img: null }, turn = ++this.turn;
    this.shown = next;
    const load = src ? picture(src).then((img) => { next.img = img; return img; }) : Promise.resolve(null);
    if (!was) return;
    const w = freshWave(this.flow, this.drawn);
    const size = this.size();
    if (!w || this.look.motion === 'none' || !size) { this.clear(); return; }
    this.drawn = w.id;
    // what is seen now stays in sight, whatever the cover under it does, until the new picture is here
    const old = this.holding() ? this.copy() : this.dress(was, size);
    this.stop();
    this.paint(size, (g) => g.drawImage(old, 0, 0, size.w, size.h));
    this.patience = setTimeout(() => { if (turn === this.turn) this.giveUp(); }, FLOW_PATIENCE);
    void load.then(() => { if (turn === this.turn && this.holding()) this.start(w, old, next); });
  }

  /** The picture of the track that comes next is got ready. */
  prepare(src: string | null) { if (src) void picture(src); }

  dispose() { this.turn++; this.clear(); }

  private size(): { w: number; h: number; k: number } | null {
    const c = this.canvas, W = c.parentElement?.clientWidth ?? 0, H = c.parentElement?.clientHeight ?? 0;
    if (W < 2 || H < 2) return null;
    const k = Math.min(window.devicePixelRatio || 1, 600 / W);        // the pictures themselves have no more than 500
    return { w: Math.round(W * k), h: Math.round(H * k), k };
  }
  private holding() { return this.canvas.style.display === 'block'; }
  private copy(): Pic {
    const c = document.createElement('canvas');
    c.width = this.canvas.width; c.height = this.canvas.height;
    c.getContext('2d')?.drawImage(this.canvas, 0, 0);
    return c;
  }
  private paint(s: { w: number; h: number }, make: (g: CanvasRenderingContext2D) => void) {
    const c = this.canvas;
    if (c.width !== s.w || c.height !== s.h) { c.width = s.w; c.height = s.h; }
    const g = c.getContext('2d');
    if (!g) return;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.globalAlpha = 1;
    g.globalCompositeOperation = 'source-over';
    g.clearRect(0, 0, s.w, s.h);
    make(g);
    c.style.display = 'block';
  }
  private dress(x: Shown, s: { w: number; h: number; k: number }): Pic {
    if (!x.img) return standIn(x.stand, s.w, s.h, s.k);
    const live = this.canvas.parentElement?.querySelector('img');
    return dressed(x.img, s.w, s.h, live ? getComputedStyle(live).filter : '', this.look.cells);
  }

  private start(w: FlowWave, old: Pic, next: Shown) {
    clearTimeout(this.patience);
    const s = this.size();
    if (!s) { this.clear(); return; }
    const fresh = this.dress(next, s), { look, calm, motion, negative } = this.look;
    const film = negative && next.img ? dressed(next.img, s.w, s.h, negative) : null;
    const g = this.canvas.getContext('2d');
    if (!g) { this.clear(); return; }
    this.run = runFlow({
      flow: this.flow, wave: w, motion,
      draw: (p) => {
        g.globalAlpha = 1;
        g.clearRect(0, 0, s.w, s.h);
        if (motion === 'fade') { g.drawImage(old, 0, 0, s.w, s.h); g.globalAlpha = p; g.drawImage(fresh, 0, 0); } else drawCover(g, look, calm, old, fresh, film, p);
      },
      done: () => { this.run = null; this.clear(); },
    });
  }

  /** The picture did not come in time: the live cover shows itself. */
  private giveUp() {
    if (this.run || !this.holding()) return;
    this.turn++;
    const a = this.canvas.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 250 });
    this.leaving = a;
    a.onfinish = () => { if (this.leaving === a) this.clear(); };
  }
  private stop() {
    clearTimeout(this.patience);
    this.run?.stop(); this.run = null;
    this.leaving?.cancel(); this.leaving = null;
  }
  private clear() {
    this.stop();
    this.canvas.style.display = 'none';
    this.canvas.width = this.canvas.height = 0;
  }
}

export const CoverWave = memo(function CoverWave({ flow, src, size, stand, look, motion, calm, cells, negative }: { flow: FlowSource; src: string | null; size: string; stand: Stand } & CoverLook) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const change = useRef<CoverChange | null>(null);
  useLayoutEffect(() => {
    const c = new CoverChange(canvas.current!, flow);
    change.current = c;
    return () => { c.dispose(); change.current = null; };
  }, [flow]);
  useLayoutEffect(() => { change.current?.setLook({ look, motion, calm, cells, negative }); }, [flow, look, motion, calm, cells, negative]);
  useLayoutEffect(() => { change.current?.show(src, stand); }, [flow, src, stand]);
  useEffect(() => {
    const ready = () => change.current?.prepare(artworkSized(flow.getFlow().coming?.artwork || null, size));
    ready();
    return flow.subscribeFlow(ready);
  }, [flow, size]);
  return <canvas ref={canvas} aria-hidden className="sq-flow pointer-events-none absolute inset-0 size-full" style={{ display: 'none' }} />;
});

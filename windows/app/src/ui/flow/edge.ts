// The edge of the wave in the character of the look (Mac: FlowEdge, CoverWave.Look). Sizes are in canvas pixels.
import type { PresetId } from '../../lib/design';

export type Look = 'soft' | 'smoke' | 'pixel' | 'gloss' | 'glitch' | 'film';
type Kind = 'soft' | 'smoke' | 'pixel' | 'film';
export function lookOf(preset: PresetId): Look {
  switch (preset) {
    case 'gothic': return 'smoke';
    case 'cute': return 'pixel';
    case 'y2k': return 'gloss';
    case 'glitch': return 'glitch';
    case 'ribs': return 'film';
    default: return 'soft';
  }
}

export interface Edge {
  kind: Kind;
  w: number; h: number;
  /** Half the width of the soft part, and the air on both sides: the edge starts and ends out of sight. */
  half: number; pad: number;
  mask: HTMLCanvasElement;
}
/** Where the middle of the edge is at 0...1 of the wave. */
export const edgePlace = (e: Pick<Edge, 'w' | 'pad'>, p: number) => -e.pad + (e.w + e.pad * 2) * p;

/** How much of the old picture is covered at `x` of the mask, 0...1, for a soft edge around `at`: 1 up to it, 0 behind it. */
export function edgeAlpha(x: number, at: number, half: number): number {
  const t = (x - (at - half)) / (half * 2);
  return t <= 0 ? 1 : t >= 1 ? 0 : t < 0.5 ? 1 - 0.9 * t : 0.55 * (1 - (t - 0.5) * 2);
}
const wander = (f: number, half: number, kind: Kind) =>
  (Math.sin(f * 5) * 0.5 + Math.sin(f * 11 + 1) * 0.22) * half * (kind === 'smoke' ? 1.1 : kind === 'soft' ? 0.55 : 0);

const made = new Map<string, Edge>();
/** `soft`: half the soft part as a share of the width. */
export function makeEdge(kind: Kind, w: number, h: number, soft: number): Edge {
  const key = `${kind} ${w} ${h} ${soft}`, old = made.get(key);
  if (old) return old;
  const half = Math.max(1, Math.round(w * soft)), pad = Math.round(half * (kind === 'smoke' ? 1.85 : 1.45));
  const c = document.createElement('canvas');
  c.width = w + pad * 2; c.height = h;
  const g = c.getContext('2d')!;
  if (kind === 'pixel') {
    const n = Math.max(4, Math.min(12, Math.round(h / 8))), q = h / n;
    for (let j = 0; j < n; j++) for (let i = 0; i < Math.ceil(c.width / q); i++) {
      if ((w + pad - (i + 0.5) * q) / half + ((i * 7 + j * 13) % 9) / 9 - 0.5 > 0) g.fillRect(i * q, j * q, q + 0.5, q + 0.5);
    }
  } else {
    const step = Math.max(1, Math.round(h / 90));
    for (let y = 0; y < h; y += step) {
      const at = w + pad + wander(y / h, half, kind), l = g.createLinearGradient(at - half, 0, at + half, 0);
      for (const [t, a] of [[0, 1], [0.5, 0.55], [1, 0]]) l.addColorStop(t, `rgba(0,0,0,${a})`);
      g.fillStyle = l;
      g.fillRect(0, y, c.width, step);
    }
  }
  if (made.size > 24) made.clear();
  const e: Edge = { kind, w, h, half, pad, mask: c };
  made.set(key, e);
  return e;
}
const maskX = (e: Edge, p: number) => -e.w - e.pad * 2 + (e.w + e.pad * 2) * p;

const sheets = new Map<string, CanvasRenderingContext2D>();
function sheet(w: number, h: number): CanvasRenderingContext2D {
  const key = `${w} ${h}`;
  let g = sheets.get(key);
  if (!g) {
    if (sheets.size > 8) sheets.clear();
    const c = document.createElement('canvas');
    c.width = w; c.height = h;
    g = c.getContext('2d')!;
    sheets.set(key, g);
  }
  return g;
}
/** Draws `paint` onto `g`, but only where the wave has already been. */
export function behind(g: CanvasRenderingContext2D, e: Edge, p: number, paint: (t: CanvasRenderingContext2D) => void) {
  const t = sheet(e.w, e.h);
  t.globalCompositeOperation = 'source-over';
  t.clearRect(0, 0, e.w, e.h);
  paint(t);
  t.globalCompositeOperation = 'destination-in';
  t.drawImage(e.mask, maskX(e, p), 0);
  t.globalCompositeOperation = 'source-over';
  g.drawImage(t.canvas, 0, 0);
}
/** Takes away what the wave has already covered. */
export function wipe(g: CanvasRenderingContext2D, e: Edge, p: number) {
  g.globalCompositeOperation = 'destination-out';
  g.drawImage(e.mask, maskX(e, p), 0);
  g.globalCompositeOperation = 'source-over';
}

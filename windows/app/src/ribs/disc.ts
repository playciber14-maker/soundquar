// Records cut out of an X-ray film (Mac: FilmRecord in Design/Ribs/RibsThings.swift): a cover printed as a negative, a ghost of a
// bone in it, grooves, a hole. Baked once into a canvas, a few milliseconds of every frame at most, and kept while there is room.
import { artworkSized } from '../lib/models';
import { RIBS } from './film';
import { ensureFilmFilters } from './ornaments';
import { seeded } from './pencil';
import { develop, type Name } from './still';

export type Kind = 'small' | 'card' | 'big';
interface Cut { side: number; pad: number; groove: number; points: number }
/** `side`: most pixels of the record; `pad`: room around it for the shadow, a share of its side; `points`: its usual size. */
export const CUTS: Record<Kind, Cut> = {
  small: { side: 96, pad: 0.18, groove: 0.036, points: 42 },
  card: { side: 400, pad: 0.09, groove: 0.017, points: 191 },
  big: { side: 672, pad: 0, groove: 0.0085, points: 336 },                    // the big one turns: its shadow is a picture of its own
};
export const kindOf = (size: number): Kind => (size <= 60 ? 'small' : size <= 230 ? 'card' : 'big');
/** Pixels to bake for a record shown at `size` points: in steps, so that a window being resized bakes nothing anew. */
export const pixelsOf = (size: number, dpr: number): number => { const k = CUTS[kindOf(size)]; return Math.min(k.side, Math.ceil((size * dpr) / 48) * 48); };
/** The smallest size of the site's pictures that is sharp enough. */
export const coverSize = (px: number): string => (px <= 130 ? 't120x120' : px <= 220 ? 't200x200' : px <= 330 ? 't300x300' : 't500x500');

export const hash = (s: string): number => { let h = 0x811c9dc5; for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193) >>> 0; return h; };

/** The outline cut with scissors: short straight snips, never quite round. In a circle of radius 1. */
export function outline(seed: number): [number, number][] {
  const rnd = seeded(seed), n = 20 + Math.floor(rnd() * 6);
  return Array.from({ length: n }, (_, i): [number, number] => {
    const a = ((i + (rnd() - 0.5) * 0.35) / n) * 2 * Math.PI, q = 1 - rnd() * 0.018;
    return [q * Math.cos(a), q * Math.sin(a)];
  });
}

const css = (h: number, a = 1) => `rgba(${h >> 16},${(h >> 8) & 255},${h & 255},${a})`;
/** Draws the picture over the whole box, cut to its shape. */
export function fill(x: CanvasRenderingContext2D, i: CanvasImageSource & { width: number; height: number }, bx: number, by: number, bw: number, bh: number) {
  const w = i instanceof HTMLImageElement ? i.naturalWidth || bw : i.width, h = i instanceof HTMLImageElement ? i.naturalHeight || bh : i.height, k = Math.max(bw / w, bh / h);
  x.drawImage(i, bx + (bw - w * k) / 2, by + (bh - h * k) / 2, w * k, h * k);
}

function cut(cover: HTMLImageElement | null, bone: HTMLCanvasElement | null, kind: Kind, side: number, seed: number, lit: boolean): HTMLCanvasElement {
  const k = CUTS[kind], pad = Math.round(side * k.pad), px = side / k.points, c = document.createElement('canvas');
  c.width = c.height = side + pad * 2;
  const x = c.getContext('2d')!, m = pad + side / 2, hole = Math.max(2.2 * px, side * 0.022), p = new Path2D();
  outline(seed).forEach(([u, v], i) => { if (i) p.lineTo(m + (u * side) / 2, m + (v * side) / 2); else p.moveTo(m + (u * side) / 2, m + (v * side) / 2); });
  p.closePath(); p.moveTo(m + hole, m); p.arc(m, m, hole, 0, 2 * Math.PI);
  x.imageSmoothingQuality = 'high';
  x.save();
  if (pad > 0) { x.shadowOffsetY = 4 * px; x.shadowBlur = 7 * px; x.shadowColor = css(RIBS.ink, 0.3); }
  x.fillStyle = css(RIBS.film); x.fill(p, 'evenodd');
  x.restore();
  x.clip(p, 'evenodd');
  if (cover) {
    if (!lit) { ensureFilmFilters(); x.filter = 'url(#sq-neg)'; }
    fill(x, cover, pad, pad, side, side);
    x.filter = 'none';
  }
  if (!lit && bone) { x.globalCompositeOperation = 'screen'; x.globalAlpha = cover ? 0.7 : 1; x.drawImage(bone, pad, pad, side, side); x.globalCompositeOperation = 'source-over'; x.globalAlpha = 1; }
  x.lineWidth = 0.7 * px;
  for (let q = side * 0.485, i = 0; q > side * 0.2; q -= side * k.groove, i++) {
    x.strokeStyle = css(lit ? 0xffffff : 0xddf0f6, [0.1, 0.2, 0.13, 0.24, 0.09][i % 5]);
    x.beginPath(); x.arc(m, m, q, 0, 2 * Math.PI); x.stroke();
  }
  return c;
}

// ---- covers, a few milliseconds of every frame ----
const jobs: (() => void)[] = [];
let turning = false;
function turn() {
  const from = performance.now();
  while (jobs.length && performance.now() - from < 5) jobs.shift()!();
  if (jobs.length) requestAnimationFrame(turn); else turning = false;
}
/** Does `work` when there is time for it in a frame. */
export function inTurn<T>(work: () => T): Promise<T> {
  return new Promise((ok, no) => {
    jobs.push(() => { try { ok(work()); } catch (e) { no(e as Error); } });
    if (!turning) { turning = true; requestAnimationFrame(turn); }
  });
}
const pictures = new Map<string, Promise<HTMLImageElement | null>>();
/** A cover, decoded; null when it cannot be loaded. The latest few are remembered: a record is baked twice, blue and in colour. */
export function picture(url: string): Promise<HTMLImageElement | null> {
  let p = pictures.get(url);
  if (!p) {
    const i = new Image();
    i.decoding = 'async'; i.src = url;
    p = i.decode().then(() => i, () => { pictures.delete(url); return null; });
  } else pictures.delete(url);
  pictures.set(url, p);
  if (pictures.size > 60) pictures.delete(pictures.keys().next().value!);
  return p;
}

/** Baked pictures by their use: the oldest go when they take more than `room` bytes. */
export class Shelf {
  private map = new Map<string, HTMLCanvasElement>(); private bytes = 0;
  constructor(private room: number) {}
  get(k: string): HTMLCanvasElement | undefined { const c = this.map.get(k); if (c) { this.map.delete(k); this.map.set(k, c); } return c; }
  put(k: string, c: HTMLCanvasElement) {
    if (this.map.has(k)) return;
    this.map.set(k, c); this.bytes += c.width * c.height * 4;
    for (const [o, x] of this.map) { if (this.bytes <= this.room || o === k) break; this.map.delete(o); this.bytes -= x.width * x.height * 4; }
  }
  get size() { return this.map.size; }
}
const shelf = new Shelf(64 << 20), baking = new Map<string, Promise<HTMLCanvasElement | null>>();

export interface Baked { key: string; bake: () => Promise<HTMLCanvasElement | null> }
export const ready = (b: Baked) => shelf.get(b.key);
export function baked(b: Baked): Promise<HTMLCanvasElement | null> {
  const c = shelf.get(b.key);
  if (c) return Promise.resolve(c);
  let p = baking.get(b.key);
  if (!p) { p = b.bake().catch(() => null).then((x) => { baking.delete(b.key); if (x) shelf.put(b.key, x); return x; }); baking.set(b.key, p); }
  return p;
}

/** A track's record. Without a cover, or when it does not load: bare film with one of six bones. */
export function record(url: string | null, seed: number, kind: Kind, side: number, lit: boolean): Baked {
  const src = url && artworkSized(url, coverSize(side)), s = src ? hash(src) : Math.abs(seed) % 6, bone = `b${s % 6}` as Name;
  const bare = async (n: number) => { const b = await develop([`b${n}` as Name]); return inTurn(() => cut(null, b, kind, side, n, false)); };
  if (!src) return { key: `bare ${s} ${kind} ${side}`, bake: () => bare(s) };
  return {
    key: `${lit ? 'lit' : 'film'} ${kind} ${side} ${src}`,
    bake: async () => {
      const [i, b] = await Promise.all([picture(src), lit ? null : develop([bone])]);
      return i ? inTurn(() => cut(i, b, kind, side, s, lit)) : lit ? null : bare(Math.abs(seed) % 6);
    },
  };
}
/** The cover as a flat piece of film `side` pixels wide, or in its own colours. */
export function print(url: string, side: number, lit: boolean): Baked {
  const src = artworkSized(url, coverSize(side))!;
  return {
    key: `${lit ? 'colour' : 'print'} ${side} ${src}`,
    bake: async () => {
      const i = await picture(src);
      return i && inTurn(() => {
        const c = document.createElement('canvas'); c.width = c.height = side;
        const x = c.getContext('2d')!;
        x.imageSmoothingQuality = 'high';
        if (!lit) { ensureFilmFilters(); x.filter = 'url(#sq-neg)'; }
        fill(x, i, 0, 0, side, side);
        return c;
      });
    },
  };
}

// The still X-rays of the pages (Mac: Design/Ribs/RibsFilm.swift). The files in public/ribs hold one grey channel: how much light
// the bone stops. Here they get their grain and the colour of the film, once, into a canvas that is kept.
import places from './pages.json';
import { AMBER, FILM, GREEN, RED, tone, type Stop } from './film';
import { seeded } from './pencil';

/** The light behind a film: the usual blue one or a coloured lamp. */
export type Tint = 'film' | 'red' | 'amber' | 'green';
/** `film`: the whole film with its grain. `light`: only what is brighter than bare film, laid over another film like a second
 *  exposure. `cut`: the bone alone, cut out with scissors, for the bare table. */
export type Look = 'film' | 'light' | 'cut';
export type Name = keyof typeof places;
/** 0 is bare film, 255 is dense bone. `scale`: pixels for one point of the film. */
export interface Grey { w: number; h: number; scale: number; px: Uint8Array }
export interface Box { x: number; y: number; w: number; h: number }

const CURVES: Record<Tint, readonly Stop[]> = { film: FILM, red: RED, amber: AMBER, green: GREEN };
/** The garland's order. */
export const bulb = (i: number): Tint => (['red', 'amber', 'green'] as const)[((i % 3) + 3) % 3];
export const place = (n: Name): Box => { const [x, y, w, h] = places[n]; return { x, y, w, h }; };
const BARE = 5;                                                              // bare film is not quite black
const tables = new Map<Tint, Uint8Array>();
function table(t: Tint): Uint8Array {
  let a = tables.get(t);
  if (!a) { a = new Uint8Array(768); for (let i = 0; i < 256; i++) tone(CURVES[t], i / 255).forEach((v, k) => { a![i * 3 + k] = Math.round(v); }); tables.set(t, a); }
  return a;
}

// ---- grey pictures ----
const greys = new Map<Name, Promise<Grey | null>>(), read = new Map<Name, Grey>();
export function grey(name: Name): Promise<Grey | null> {
  let g = greys.get(name);
  if (!g) {
    g = (async () => {
      const blob = await (await fetch(`/ribs/${name}.png`)).blob();
      const i = await createImageBitmap(blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' });
      const c = document.createElement('canvas'); c.width = i.width; c.height = i.height;
      const x = c.getContext('2d', { willReadFrequently: true })!;
      x.drawImage(i, 0, 0);
      const d = x.getImageData(0, 0, i.width, i.height).data, px = new Uint8Array(i.width * i.height);
      for (let k = 0; k < px.length; k++) px[k] = d[k * 4];
      const out: Grey = { w: i.width, h: i.height, scale: i.width / place(name).w, px };
      i.close(); read.set(name, out);
      return out;
    })().catch(() => { greys.delete(name); return null; });
    greys.set(name, g);
  }
  return g;
}

/** Several exposures on one film: the first picture is the film, the rest lie on it where they were cut from. */
export function lay(first: { grey: Grey; at: Box }, rest: { grey: Grey; at: Box }[]): Grey {
  const out: Grey = { ...first.grey, px: first.grey.px.slice() };
  for (const { grey: g, at } of rest) {
    const dx = Math.round((at.x - first.at.x) * out.scale), dy = Math.round((at.y - first.at.y) * out.scale);
    for (let y = Math.max(0, -dy); y < g.h && y + dy < out.h; y++) {
      for (let x = Math.max(0, -dx); x < g.w && x + dx < out.w; x++) {
        const k = (y + dy) * out.w + x + dx;
        out.px[k] = 255 - Math.floor(((255 - out.px[k]) * (255 - g.px[y * g.w + x])) / 255);
      }
    }
  }
  return out;
}
export async function stack(names: readonly Name[]): Promise<Grey | null> {
  const g = await Promise.all(names.map(grey));
  if (g.length === 0 || g.some((x) => !x)) return null;
  const all = names.map((n, i) => ({ grey: g[i]!, at: place(n) }));
  return all.length === 1 ? all[0].grey : lay(all[0], all.slice(1));
}

/** The colours of all 256 greys: straight (not multiplied) RGBA. */
export function palette(tint: Tint, look: Look): Uint8Array {
  const t = table(tint), bg = [0, 1, 2].map((k) => table('film')[BARE * 3 + k]), out = new Uint8Array(1024);
  for (let v = 0; v < 256; v++) {
    const q = Math.min(255, v + BARE), c = [0, 1, 2].map((k) => t[q * 3 + k]);
    let a = 1, rgb = c;
    if (look === 'light') {
      a = Math.min(1, Math.max(0, ...c.map((x, k) => (x - bg[k]) / (255 - bg[k]))));
      rgb = c.map((x, k) => (a > 0 ? Math.min(255, Math.max(0, (x - bg[k] * (1 - a)) / a)) : 0));
    } else if (look === 'cut') a = Math.min(1, Math.max(0, (v - 58) / 30));
    for (let k = 0; k < 3; k++) out[v * 4 + k] = Math.round(rgb[k]);
    out[v * 4 + 3] = Math.round(a * 255);
  }
  return out;
}
const sheet = (w: number, h: number) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };
export function colour(g: Grey, tint: Tint, look: Look, seed = 3): HTMLCanvasElement {
  const c = sheet(g.w, g.h), x = c.getContext('2d')!, d = x.createImageData(g.w, g.h), lut = palette(tint, look), rnd = seeded(seed), o = d.data;
  let bits = 0, left = 0;
  for (let i = 0; i < g.px.length; i++) {
    let v = g.px[i];
    if (look === 'film') {                                                   // the grain
      if (left === 0) { bits = (rnd() * 0x40000000) | 0; left = 10; }
      v = Math.min(255, Math.max(0, v + (bits & 7) - 3)); bits >>= 3; left--;
    }
    o[i * 4] = lut[v * 4]; o[i * 4 + 1] = lut[v * 4 + 1]; o[i * 4 + 2] = lut[v * 4 + 2]; o[i * 4 + 3] = lut[v * 4 + 3];
  }
  x.putImageData(d, 0, 0);
  return c;
}

// ---- made once and kept ----
const made = new Map<string, HTMLCanvasElement>(), making = new Map<string, Promise<HTMLCanvasElement | null>>();
export const have = (key: string) => made.get(key);
export function kept(key: string, make: () => Promise<HTMLCanvasElement | null>): Promise<HTMLCanvasElement | null> {
  const ready = made.get(key);
  if (ready) return Promise.resolve(ready);
  let p = making.get(key);
  if (!p) {
    p = make().catch(() => null).then((c) => { making.delete(key); if (c) made.set(key, c); return c; });
    making.set(key, p);
  }
  return p;
}
export const keyOf = (n: readonly Name[], t: Tint = 'film', l: Look = 'film') => `${n.join('+')} ${t} ${l}`;
export const develop = (names: readonly Name[], tint: Tint = 'film', look: Look = 'film') =>
  kept(keyOf(names, tint, look), async () => { const g = await stack(names); return g ? colour(g, tint, look) : null; });

/** The same picture as an address, for backgrounds and pictures shown many times. */
const urls = new Map<string, Promise<string | null>>(), urlReady = new Map<string, string>();
export const haveUrl = (key: string) => urlReady.get(key);
export function urlOf(key: string, make: () => Promise<HTMLCanvasElement | null>): Promise<string | null> {
  let u = urls.get(key);
  if (!u) {
    u = make().then((c) => (c ? new Promise<Blob | null>((r) => c.toBlob(r)) : null)).then((b) => { if (!b) { urls.delete(key); return null; } const s = URL.createObjectURL(b); urlReady.set(key, s); return s; }, () => { urls.delete(key); return null; });
    urls.set(key, u);
  }
  return u;
}

// ---- lit places ----
/** What a map says about every point of a film (0: nothing), as fine as the film itself; `part`: only this piece (0...1). */
async function lit(names: readonly Name[], map: Name, tint: Tint, part: Box, on: (v: number) => boolean): Promise<HTMLCanvasElement | null> {
  const [g, m] = await Promise.all([stack(names), grey(map)]);
  if (!g || !m) return null;
  const t = table(tint), x0 = Math.floor(part.x * g.w), y0 = Math.floor(part.y * g.h), W = Math.min(g.w - x0, Math.round(part.w * g.w)), H = Math.min(g.h - y0, Math.round(part.h * g.h));
  if (W <= 0 || H <= 0) return null;
  const c = sheet(W, H), x = c.getContext('2d')!, d = x.createImageData(W, H), o = d.data;
  for (let yy = 0; yy < H; yy++) {
    const y = yy + y0, my = Math.min(m.h - 1, Math.floor((y * m.h) / g.h));
    for (let xx = 0; xx < W; xx++) {
      const v = g.px[y * g.w + xx + x0];
      if (v <= 14 || !on(m.px[my * m.w + Math.min(m.w - 1, Math.floor(((xx + x0) * m.w) / g.w))])) continue;
      const q = Math.min(255, v + BARE) * 3, k = (yy * W + xx) * 4;
      o[k] = t[q]; o[k + 1] = t[q + 1]; o[k + 2] = t[q + 2]; o[k + 3] = Math.round(Math.min(1, (v - 14) / 22) * 255);
    }
  }
  x.putImageData(d, 0, 0);
  return c;
}
/** The boxes around the marked places of a map, 0...1 of the film's sides. `of` turns a mark into a number of a place. */
export function boxes(m: Grey, count: number, of: (v: number) => number): Box[] {
  const b = Array.from({ length: count }, () => [Infinity, Infinity, -1, -1]);
  for (let y = 0; y < m.h; y++) for (let x = 0; x < m.w; x++) {
    const v = m.px[y * m.w + x], i = v > 0 ? of(v) : -1;
    if (i < 0 || i >= count) continue;
    const q = b[i]; q[0] = Math.min(q[0], x); q[1] = Math.min(q[1], y); q[2] = Math.max(q[2], x); q[3] = Math.max(q[3], y);
  }
  return b.map((q) => (q[2] < 0 ? { x: 0, y: 0, w: 0, h: 0 } : { x: q[0] / m.w, y: q[1] / m.h, w: (q[2] - q[0] + 1) / m.w, h: (q[3] - q[1] + 1) / m.h }));
}
const fingerOf = (v: number) => Math.floor((v - 1) / 50), boneOf = (v: number) => v - 1;
export const handBoxes = async () => { const m = await grey('hand-map'); return m ? boxes(m, 5, fingerOf) : []; };
export const skeletonBoxes = async () => { const m = await grey('skeleton-map'); return m ? boxes(m, 12, boneOf) : []; };

/** How far a finger is lit from its root, 0...50. */
export const fingerEnd = (share: number) => Math.floor(Math.min(50, Math.max(0, (0.32 + 0.68 * share) * 50)));
/** A finger of the hand (thumb 0 ... little one 4), lit up to `share` of its length; only its own box. */
export async function finger(i: number, share: number, tint: Tint, film: readonly Name[]): Promise<HTMLCanvasElement | null> {
  const b = (await handBoxes())[i], end = fingerEnd(share);
  return b ? kept(`finger ${i} ${end} ${tint} ${film.join('+')}`, () => lit(film, 'hand-map', tint, b, (v) => v > 0 && fingerOf(v) === i && (v - 1) % 50 < end)) : null;
}
/** A bone of the skeleton under a red lamp: only its own box. */
export async function skeletonBone(i: number, film: readonly Name[]): Promise<HTMLCanvasElement | null> {
  const b = (await skeletonBoxes())[i];
  return b && b.w > 0 ? kept(`bone ${i} ${film.join('+')}`, () => lit(film, 'skeleton-map', 'red', b, (v) => v === i + 1)) : null;
}
/** What lies at a point of a film (0...1 of its sides): null on bare film or while the map is not here. */
function mark(map: Name, x: number, y: number): number | null {
  const m = read.get(map);
  if (!m) { void grey(map); return null; }
  if (x < 0 || y < 0 || x >= 1 || y >= 1) return null;
  return m.px[Math.floor(y * m.h) * m.w + Math.floor(x * m.w)] || null;
}
export const fingerAt = (x: number, y: number) => { const v = mark('hand-map', x, y); return v === null ? null : fingerOf(v); };
export const boneAt = (x: number, y: number) => { const v = mark('skeleton-map', x, y); return v === null || v > 12 ? null : boneOf(v); };

/** The long film of History: soft tissue along the spine at `x` (0...1), the same all the way down: one repeating tile. */
export const spineTile = (width: number, x: number) => kept(`spine tile ${width} ${x}`, async () => {
  const h = 256, px = new Uint8Array(width * h);
  for (let i = 0; i < width; i++) {
    const q = ((i / width - x) * 300) / 64, v = Math.floor(255 * (1 - Math.exp(-0.166 * Math.sqrt(Math.max(0, 1 - q * q)))));
    for (let y = 0; y < h; y++) px[y * width + i] = v;
  }
  return colour({ w: width, h, scale: 1, px }, 'film', 'film');
});

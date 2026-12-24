// The red grease pencil (Mac: Design/Ribs/RibsPencil.swift): an uneven width, a little wobble, always the same for the same seed.
export type Pt = readonly [number, number];

/** A repeatable stream of numbers 0...1. */
export function seeded(seed: number): () => number {
  let s = (Math.imul(seed | 0, 0x9e3779b1) ^ 0x6d2b79f5) >>> 0;
  return () => { s = (s + 0x6d2b79f5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
const n2 = (v: number) => (Math.round(v * 100) / 100).toString();

/** A closed curve through the middles of the sides. */
export function smooth(p: readonly Pt[]): string {
  if (p.length < 3) return '';
  const mid = (a: Pt, b: Pt): Pt => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
  const s = mid(p[p.length - 1], p[0]);
  let d = `M${n2(s[0])} ${n2(s[1])}`;
  for (let i = 0; i < p.length; i++) { const m = mid(p[i], p[(i + 1) % p.length]); d += `Q${n2(p[i][0])} ${n2(p[i][1])} ${n2(m[0])} ${n2(m[1])}`; }
  return d + 'Z';
}

/** A stroke along the points, thinner at its ends. */
export function wax(p: readonly Pt[], width: number, seed = 5): string {
  const n = p.length, rnd = seeded(seed);
  if (n < 3) return '';
  const up: Pt[] = [], down: Pt[] = [];
  for (let i = 0; i < n; i++) {
    const a = p[Math.max(0, i - 1)], b = p[Math.min(n - 1, i + 1)], l = Math.max(0.001, Math.hypot(b[0] - a[0], b[1] - a[1]));
    const nx = -(b[1] - a[1]) / l, ny = (b[0] - a[0]) / l, k = (width * (0.72 + rnd() * 0.5) * (i === 0 || i === n - 1 ? 0.45 : 1)) / 2, j = (rnd() - 0.5) * 0.8;
    up.push([p[i][0] + nx * k + j, p[i][1] + ny * k + j]); down.push([p[i][0] - nx * k + j, p[i][1] - ny * k + j]);
  }
  return smooth([...up, ...down.reverse()]);
}

/** A slightly bent line; `bend` is how far its middle leaves the straight one. */
export function curve(a: Pt, b: Pt, bend = 0, width = 2.2, seed = 5): string {
  const nx = -(b[1] - a[1]), ny = b[0] - a[0], l = Math.max(1, Math.hypot(nx, ny));
  return wax(Array.from({ length: 9 }, (_, i): Pt => { const t = i / 8, q = 4 * t * (1 - t) * bend; return [a[0] + (b[0] - a[0]) * t + (nx / l) * q, a[1] + (b[1] - a[1]) * t + (ny / l) * q]; }), width, seed);
}

/** A straight line that wobbles, for underlining. */
export function line(a: Pt, b: Pt, width = 5, wobble = 2, seed = 5): string {
  const len = Math.max(1, Math.hypot(b[0] - a[0], b[1] - a[1])), n = Math.max(4, Math.floor(len / 26)), nx = -(b[1] - a[1]) / len, ny = (b[0] - a[0]) / len;
  return wax(Array.from({ length: n + 1 }, (_, i): Pt => { const t = i / n, o = Math.sin(i * 0.9 + (seed % 7)) * wobble; return [a[0] + (b[0] - a[0]) * t + nx * o, a[1] + (b[1] - a[1]) * t + ny * o]; }), width, seed);
}

/** The middle line of a ring drawn around a box: its ends pass each other, as by hand. */
export function ringPoints(w: number, h: number): Pt[] {
  return Array.from({ length: 31 }, (_, i): Pt => { const a = -2.5 + (i / 30) * 6.9; return [w / 2 + (w / 2 + i * 0.09) * Math.cos(a), h / 2 + (h / 2 - i * 0.05) * Math.sin(a) + Math.sin(a * 2) * 0.8]; });
}
export const ring = (w: number, h: number, width = 2.6, seed = 11): string => wax(ringPoints(w, h), width, seed);

export const tick = (s = 1): string => wax([[1, 9], [1 + 2 * s, 9 + 3 * s], [1 + 4.5 * s, 9 + 7 * s], [1 + 8 * s, 9 + s], [1 + 14 * s, 9 - 7 * s]], 2.8 * s, 3);

/** Pencil strokes for the days left, the fifth across the four before it; three groups to a row. */
export function tally(count: number): string {
  let d = '';
  for (let i = 0; i < count; i++) {
    const g = Math.floor(i / 5), k = i % 5, x = (g % 3) * 68, y = Math.floor(g / 3) * 44, j = ((i * 7 + 3) % 5) - 2;
    d += k < 4 ? line([x + 12 + k * 13, y + 2 + j * 0.7], [x + 10 + k * 13, y + 32 - j * 0.6], 3.4, 0.5, i + 2) : line([x + 2, y + 26], [x + 60, y + 8], 3.4, 0.5, i + 2);
  }
  return d;
}

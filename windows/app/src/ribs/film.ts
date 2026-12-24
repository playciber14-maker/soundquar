// "На рёбрах": X-ray film on a light table (Mac: Design/RibsOrnaments.swift). The colours and the tone of the film.
import type { Tokens } from '../lib/design';

/** Named after what they are on the light table. */
export const RIBS = {
  lamp: 0xedf5f6,        // the lit table
  rail: 0xc6d0d4,        // aluminium rails: menu, top bar, player
  railEdge: 0x94a5ac,
  well: 0xdfe7ea,        // the search field in the rail
  film: 0x0c1c2c,
  bone: 0x628ca4,
  pencil: 0xcf2a1e,      // red grease pencil
  ink: 0x10202e,
  kraft: 0xcdbb95,       // the archive's paper envelopes
  kraftEdge: 0xb7a277,
  green: 0x1f9a63,
  amber: 0xf0a21c,
  litTitle: 0xff9a86,    // the playing track on dark film
  onFilm: 0xdcebf1,
  onFilmSoft: 0xa9c4d1,
} as const;
/** The garland's other two lamps next to the pencil's red. */
export const AMBER_LAMP = RIBS.amber, GREEN_LAMP = RIBS.green;

export const RIBS_TOKENS: Tokens = {
  title: 'На рёбрах', light: true,
  sidebarTop: RIBS.rail, sidebarBottom: RIBS.rail, contentTop: RIBS.lamp, contentBottom: RIBS.lamp, surface: 0xdce6ea, divider: RIBS.railEdge,
  textPrimary: RIBS.ink, textSecondary: 0x2f4450, textMuted: 0x4c606c, accent: RIBS.pencil, accent2: 0xb3231a, onAccent: 0xffffff, ornament: RIBS.ink,
  corner: 3, fonts: { title: 'Marck Script', display: 'Fira Sans Condensed', body: 'Fira Sans Condensed', label: 'Fira Sans Condensed', bodyScale: 1.1, displayScale: 1.08 },
  siteCSS: 'ribs', blurb: 'рентген на световом столе, позвоночник вместо волны', siteBlurb: 'светлые, обложки негативом, под курсором в цвете',
};

// ---- the tone curve of blue film, from bare film to dense bone (the same stops as on the Mac) -------------
export type Stop = readonly [at: number, r: number, g: number, b: number];
export const FILM: readonly Stop[] = [[0, 8, 17, 30], [0.12, 14, 30, 48], [0.35, 38, 70, 96], [0.6, 98, 140, 164], [0.82, 176, 207, 220], [1, 228, 241, 244]];
/** A lit lamp behind the film: red, amber, green (the played vertebrae). */
export const RED: readonly Stop[] = [[0, 8, 17, 30], [0.13, 15, 31, 48], [0.35, 142, 28, 20], [0.6, 216, 52, 38], [0.82, 247, 138, 118], [1, 255, 220, 206]];
export const AMBER: readonly Stop[] = [[0, 8, 17, 30], [0.13, 15, 31, 48], [0.35, 138, 82, 12], [0.6, 226, 148, 22], [0.82, 250, 202, 104], [1, 255, 240, 200]];
export const GREEN: readonly Stop[] = [[0, 8, 17, 30], [0.13, 15, 31, 48], [0.35, 14, 96, 62], [0.6, 34, 158, 102], [0.82, 126, 214, 166], [1, 214, 246, 226]];

/** 0...255 components of a curve at `v` (0...1). */
export function tone(stops: readonly Stop[], v: number): [number, number, number] {
  const t = Math.min(1, Math.max(0, v));
  let k = 1;
  while (k < stops.length - 1 && t > stops[k][0]) k++;
  const a = stops[k - 1], b = stops[k], u = (t - a[0]) / (b[0] - a[0]);
  return [a[1] + (b[1] - a[1]) * u, a[2] + (b[2] - a[2]) * u, a[3] + (b[3] - a[3]) * u];
}

/** RGBA rows of 256, one for every curve: a texture for the X-ray shaders. */
export function toneTable(curves: readonly (readonly Stop[])[]): Uint8Array {
  const out = new Uint8Array(curves.length * 1024);
  curves.forEach((c, row) => {
    for (let i = 0; i < 256; i++) { const [r, g, b] = tone(c, i / 255); out.set([Math.round(r), Math.round(g), Math.round(b), 255], row * 1024 + i * 4); }
  });
  return out;
}

/** How a cover becomes a negative on blue film: grey with a little more contrast, turned inside out, its middle tones sunk
 *  into the blue, clear of bare black and blown-out white. `x` is the brightness of the picture, 0...1. */
export const negativeTone = (x: number): [number, number, number] => {
  const inverted = Math.min(1, Math.max(0, 1 - ((x - 0.5) * 1.08 + 0.5)));
  return tone(FILM, inverted ** 1.25 * 0.78 + 0.06);
};
/** The three lookup tables of the SVG filter that does the same to a picture. */
export function negativeTables(n = 33): [string, string, string] {
  const rows = Array.from({ length: n }, (_, i) => negativeTone(i / (n - 1)));
  return [0, 1, 2].map((c) => rows.map((r) => (r[c] / 255).toFixed(3)).join(' ')) as [string, string, string];
}
/** Tables that recolour a drawing made in the blue tones of film into another lamp: found by its green part, which only grows. */
export function relightTables(to: readonly Stop[], n = 65): [string, string, string] {
  const at = (g: number) => { let lo = 0, hi = 1; for (let i = 0; i < 24; i++) { const m = (lo + hi) / 2; if (tone(FILM, m)[1] < g) lo = m; else hi = m; } return (lo + hi) / 2; };
  const rows = Array.from({ length: n }, (_, i) => tone(to, at((i / (n - 1)) * 255)));
  return [0, 1, 2].map((c) => rows.map((r) => (r[c] / 255).toFixed(3)).join(' ')) as [string, string, string];
}

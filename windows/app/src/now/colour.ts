// What the big screen takes from a cover: its strongest colour made readable, and the picture turned over at its right edge, out of
// which the played sound is cut (Mac: CoverLook in NowPlaying/TapeLayout.swift). Only numbers here: pixels come in and go out.
export type RGB = readonly [r: number, g: number, b: number];                 // 0...1
export const rgb = (hex: number): RGB => [((hex >> 16) & 255) / 255, ((hex >> 8) & 255) / 255, (hex & 255) / 255];
export const css = (c: RGB, alpha = 1) => `rgb(${c.map((v) => Math.round(v * 255)).join(' ')}${alpha < 1 ? ` / ${alpha.toFixed(3)}` : ''})`;
const line = (c: number) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const LINE = Float64Array.from({ length: 256 }, (_, i) => line(i / 255));
export const luminance = (c: RGB) => 0.2126 * line(c[0]) + 0.7152 * line(c[1]) + 0.0722 * line(c[2]);
const ratio = (a: number, b: number) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
export const contrast = (a: RGB, b: RGB) => ratio(luminance(a), luminance(b));
export const mix = (a: RGB, b: RGB, t: number): RGB => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t];
/** How different two colours look, roughly: 0 the same, 1.7 black and white. */
export const away = (a: RGB, b: RGB) => Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);

function hsl([r, g, b]: RGB): [number, number, number] {
  const M = Math.max(r, g, b), m = Math.min(r, g, b), d = M - m, l = (M + m) / 2;
  if (!(d > 0)) return [0, 0, l];
  const h = M === r ? ((g - b) / d + 6) % 6 : M === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return [h * 60, d / (1 - Math.abs(2 * l - 1)), l];
}
function fromHsl(h: number, s: number, l: number): RGB {
  const f = (n: number) => { const k = (n + h / 30) % 12; return l - s * Math.min(l, 1 - l) * Math.max(-1, Math.min(k - 3, 9 - k, 1)); };
  return [f(0), f(8), f(4)];
}

export const NEED = 4.6;
type Pixels = Uint8ClampedArray | number[];

/** The hue with the most colour in it; null for a grey picture. `d`: 48 × 48 pixels, RGBA. */
export function mainColour(d: Pixels): RGB | null {
  const bins = Array.from({ length: 24 }, () => [0, 0, 0, 0]);
  for (let k = 0; k + 3 < d.length; k += 4) {
    const p: RGB = [d[k] / 255, d[k + 1] / 255, d[k + 2] / 255], chroma = Math.max(...p) - Math.min(...p);
    if (chroma <= 0.09) continue;
    const w = chroma * chroma, b = bins[Math.floor(hsl(p)[0] / 15) % 24];
    b[0] += p[0] * w; b[1] += p[1] * w; b[2] += p[2] * w; b[3] += w;
  }
  const score = bins.map((b, i) => b[3] + 0.5 * (bins[(i + 1) % 24][3] + bins[(i + 23) % 24][3])), b = bins[score.indexOf(Math.max(...score))];
  return b[3] > 4 ? [b[0] / b[3], b[1] / b[3], b[2] / b[3]] : null;
}

/** The same hue, light or dark enough to be read on this ground. */
export function readable(c: RGB, ground: RGB): RGB {
  const [h, s0, l0] = hsl(c), up = luminance(ground) < 0.3, s = Math.max(s0, 0.35);
  let l = l0;
  for (let i = 0; i < 100; i++) {
    const q = fromHsl(h, s, l);
    if (contrast(q, ground) >= NEED) return q;
    l = Math.min(0.98, Math.max(0.02, l + (up ? 0.01 : -0.01)));
  }
  return up ? [1, 1, 1] : rgb(0x111111);
}
/** Letters on the accent colour. */
export const lettersOn = (accent: RGB): RGB => (contrast(accent, [1, 1, 1]) > contrast(accent, [0, 0, 0]) ? [1, 1, 1] : [0, 0, 0]);

/** The pixels of the turned-over picture, changed in place: where it melts into the ground, or looks like the sound to come (`bar`), its main colour comes through. */
export function tint(d: Pixels, ground: RGB, bar: RGB, accent: RGB) {
  const g = luminance(ground), [ar, ag, ab] = accent.map((v) => v * 255), [br, bg, bb] = bar.map((v) => v * 255);
  for (let k = 0; k + 3 < d.length; k += 4) {
    const L = 0.2126 * LINE[d[k]] + 0.7152 * LINE[d[k + 1]] + 0.0722 * LINE[d[k + 2]], far = Math.hypot(d[k] - br, d[k + 1] - bg, d[k + 2] - bb) / 255;
    const m = Math.min(1, Math.max(0, (2.7 - ratio(L, g)) / 1.1, (0.42 - far) / 0.16));
    if (m > 0) { d[k] = Math.floor(d[k] + (ar - d[k]) * m); d[k + 1] = Math.floor(d[k + 1] + (ag - d[k + 1]) * m); d[k + 2] = Math.floor(d[k + 2] + (ab - d[k + 2]) * m); }
  }
}
/** The sound to come: the only colour the plain looks do not have themselves. */
export const BAR = { black: rgb(0x4a4a4a), white: rgb(0xc2c2c2), gray: rgb(0x6e6e6e) } as const;

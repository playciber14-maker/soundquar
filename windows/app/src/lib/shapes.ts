// The drawings of the presets as SVG paths, ported from the Mac version (Design/Ornaments.swift,
// Y2KOrnaments.swift, PixelArt.swift). All of them are original drawings made of simple curves.

const f = (n: number) => (Math.round(n * 100) / 100).toString();

/** A small path builder with the calls the Mac drawings use (SwiftUI Path), producing an SVG `d` string. */
export class Path {
  d = '';
  move(x: number, y: number) { this.d += `M${f(x)} ${f(y)}`; return this; }
  line(x: number, y: number) { this.d += `L${f(x)} ${f(y)}`; return this; }
  quad(x: number, y: number, cx: number, cy: number) { this.d += `Q${f(cx)} ${f(cy)} ${f(x)} ${f(y)}`; return this; }
  curve(x: number, y: number, c1x: number, c1y: number, c2x: number, c2y: number) { this.d += `C${f(c1x)} ${f(c1y)} ${f(c2x)} ${f(c2y)} ${f(x)} ${f(y)}`; return this; }
  close() { this.d += 'Z'; return this; }
  lines(pts: [number, number][]) { pts.forEach(([x, y], i) => (i === 0 ? this.move(x, y) : this.line(x, y))); return this; }
  ellipse(x: number, y: number, w: number, h: number) {
    const rx = w / 2, ry = h / 2, cy = y + ry;
    this.d += `M${f(x)} ${f(cy)}A${f(rx)} ${f(ry)} 0 1 0 ${f(x + w)} ${f(cy)}A${f(rx)} ${f(ry)} 0 1 0 ${f(x)} ${f(cy)}Z`;
    return this;
  }
  rect(x: number, y: number, w: number, h: number) { this.d += `M${f(x)} ${f(y)}h${f(w)}v${f(h)}h${f(-w)}Z`; return this; }
  roundRect(x: number, y: number, w: number, h: number, r: number) {
    this.d += `M${f(x + r)} ${f(y)}h${f(w - 2 * r)}a${f(r)} ${f(r)} 0 0 1 ${f(r)} ${f(r)}v${f(h - 2 * r)}a${f(r)} ${f(r)} 0 0 1 ${f(-r)} ${f(r)}h${f(-(w - 2 * r))}a${f(r)} ${f(r)} 0 0 1 ${f(-r)} ${f(-r)}v${f(-(h - 2 * r))}a${f(r)} ${f(r)} 0 0 1 ${f(r)} ${f(-r)}Z`;
    return this;
  }
  /** An arc of a circle from angle a0 to a1 (radians, y down, increasing angle = clockwise on screen). */
  arc(cx: number, cy: number, r: number, a0: number, a1: number, moveTo = true) {
    const x0 = cx + Math.cos(a0) * r, y0 = cy + Math.sin(a0) * r, x1 = cx + Math.cos(a1) * r, y1 = cy + Math.sin(a1) * r;
    const large = Math.abs(a1 - a0) > Math.PI ? 1 : 0, sweep = a1 > a0 ? 1 : 0;
    this.d += `${moveTo ? 'M' : 'L'}${f(x0)} ${f(y0)}A${f(r)} ${f(r)} 0 ${large} ${sweep} ${f(x1)} ${f(y1)}`;
    return this;
  }
  add(other: Path) { this.d += other.d; return this; }
}

export type Pt = [number, number];

// ---- spikes (gothic) --------------------------------------------------------------------------------
type Spec = [Pt, Pt, Pt, number];

/** A tapered, curved spike along a quadratic curve from `a` (thick end) to `tip`, in unit space. */
export function spike(a: Pt, c: Pt, tip: Pt, width: number, w: number, h: number): Path {
  const n = 14, left: Pt[] = [], right: Pt[] = [];
  const wpx = width * Math.min(w, h);
  for (let i = 0; i <= n; i++) {
    const t = i / n, u = 1 - t;
    const px = u * u * a[0] + 2 * u * t * c[0] + t * t * tip[0], py = u * u * a[1] + 2 * u * t * c[1] + t * t * tip[1];
    const dx = 2 * u * (c[0] - a[0]) + 2 * t * (tip[0] - c[0]), dy = 2 * u * (c[1] - a[1]) + 2 * t * (tip[1] - c[1]);
    const len = Math.max(0.0001, Math.hypot(dx, dy));
    const nx = -dy / len, ny = dx / len;
    const half = (wpx / 2) * Math.pow(1 - t, 0.85);
    const qx = px * w, qy = py * h;
    left.push([qx + nx * half, qy + ny * half]);
    right.push([qx - nx * half, qy - ny * half]);
  }
  return new Path().lines([...left, ...right.reverse()]).close();
}
function spikes(specs: Spec[], mirror: (p: Pt) => Pt, w: number, h: number): Path {
  const p = new Path();
  for (const s of specs) { p.add(spike(s[0], s[1], s[2], s[3], w, h)); p.add(spike(mirror(s[0]), mirror(s[1]), mirror(s[2]), s[3], w, h)); }
  return p;
}

/** A symmetric spiky "sigil" flourish. */
export function sigil(w: number, h: number): string {
  const side: Spec[] = [
    [[0.48, 0.58], [0.16, 0.66], [0.03, 0.22], 0.085], [[0.47, 0.64], [0.25, 0.86], [0.06, 0.92], 0.06], [[0.24, 0.62], [0.2, 0.46], [0.3, 0.3], 0.035],
    [[0.13, 0.48], [0.04, 0.46], [0.0, 0.56], 0.03], [[0.3, 0.76], [0.3, 0.9], [0.38, 0.99], 0.03], [[0.4, 0.52], [0.38, 0.32], [0.44, 0.16], 0.03],
  ];
  const p = spikes(side, ([x, y]) => [1 - x, y], w, h);
  p.add(spike([0.5, 0.62], [0.49, 0.3], [0.5, 0.0], 0.1, w, h));
  p.add(spike([0.5, 0.58], [0.51, 0.8], [0.5, 1.0], 0.07, w, h));
  const cx = w * 0.5, cy = h * 0.6, d = Math.min(w, h) * 0.07;
  p.lines([[cx, cy - d], [cx + d, cy], [cx, cy + d], [cx - d, cy]]).close();
  return p.d;
}

/** Thorns growing out of the top-left corner (flip it for the other corners). */
export function cornerThorns(w: number, h: number): string {
  const half: Spec[] = [
    [[0, 0], [0.5, 0.03], [1.0, 0.14], 0.07], [[0.42, 0.05], [0.5, 0.14], [0.4, 0.3], 0.03],
    [[0.66, 0.09], [0.74, 0.02], [0.86, 0.01], 0.025], [[0.3, 0.28], [0.46, 0.22], [0.62, 0.27], 0.022],
  ];
  const p = spikes(half, ([x, y]) => [y, x], w, h);
  p.add(spike([0, 0], [0.34, 0.26], [0.6, 0.6], 0.08, w, h));
  return p.d;
}

const rot = (cx: number, cy: number, s: number, a: number) => (along: number, across: number): Pt =>
  [cx + Math.cos(a) * along * s - Math.sin(a) * across * s, cy + Math.sin(a) * along * s + Math.cos(a) * across * s];

/** An iron cross (cross pattée). */
export function ironCross(w: number, h: number): string {
  const cx = w / 2, cy = h / 2, s = Math.min(w, h) / 2, p = new Path();
  for (let k = 0; k < 4; k++) {
    const pt = rot(cx, cy, s, (k * Math.PI) / 2);
    p.move(...pt(0, -0.1)); p.quad(...pt(1, -0.42), ...pt(0.62, -0.12)); p.line(...pt(0.9, 0)); p.line(...pt(1, 0.42)); p.quad(...pt(0, 0.1), ...pt(0.62, 0.12)); p.close();
  }
  return p.d;
}

/** A cross fleury: each arm ends in three petals. */
export function fleuryCross(w: number, h: number): string {
  const cx = w / 2, cy = h / 2, s = Math.min(w, h) / 2, p = new Path();
  p.ellipse(cx - s * 0.16, cy - s * 0.16, s * 0.32, s * 0.32);
  for (let k = 0; k < 4; k++) {
    const pt = rot(cx, cy, s, (k * Math.PI) / 2);
    p.move(...pt(0.1, -0.07)).line(...pt(0.62, -0.07)).line(...pt(0.62, 0.07)).line(...pt(0.1, 0.07)).close();
    p.move(...pt(0.58, -0.1)).quad(...pt(1.0, 0), ...pt(0.86, -0.16)).quad(...pt(0.58, 0.1), ...pt(0.86, 0.16)).close();
    for (const g of [-1, 1]) {
      p.move(...pt(0.6, 0.05 * g)).quad(...pt(0.86, 0.36 * g), ...pt(0.62, 0.34 * g)).quad(...pt(0.74, 0.12 * g), ...pt(0.92, 0.18 * g)).close();
    }
  }
  return p.d;
}

/** A skull: round cranium, small jaw (eyes and nose are cut out with an even-odd fill). */
export function skull(x: number, y: number, w: number, h: number): string {
  const p = new Path();
  p.ellipse(x, y, w, h * 0.78);
  p.roundRect(x + w * 0.22, y + h * 0.6, w * 0.56, h * 0.4, w * 0.12);
  p.ellipse(x + w * 0.17, y + h * 0.33, w * 0.24, h * 0.24);
  p.ellipse(x + w - w * 0.41, y + h * 0.33, w * 0.24, h * 0.24);
  p.move(x + w / 2, y + h * 0.6).line(x + w / 2 - w * 0.06, y + h * 0.7).line(x + w / 2 + w * 0.06, y + h * 0.7).close();
  return p.d;
}
/** A skull with spikes radiating around it (fill-rule evenodd). */
export function spikySkull(w: number, h: number): string {
  const cx = w / 2, cy = h / 2, s = Math.min(w, h) / 2, p = new Path();
  for (let i = 0; i < 16; i++) {
    const a = (i / 16) * 2 * Math.PI + 0.1, len = i % 2 === 0 ? 1 : 0.82, base = s * 0.5, half = 0.07;
    p.move(cx + Math.cos(a - half) * base, cy + Math.sin(a - half) * base).line(cx + Math.cos(a) * s * len, cy + Math.sin(a) * s * len).line(cx + Math.cos(a + half) * base, cy + Math.sin(a + half) * base).close();
  }
  p.d += skull(cx - s * 0.52, cy - s * 0.6, s * 1.04, s * 1.15);
  return p.d;
}

// ---- Y2K ------------------------------------------------------------------------------------------
/** A four-pointed sparkle with thin concave sides. */
export function sparkle(w: number, h: number, pinch = 0.18): string {
  const cx = w / 2, cy = h / 2, rx = w / 2, ry = h / 2, k = pinch;
  return new Path().move(cx, 0).quad(w, cy, cx + rx * k, cy - ry * k).quad(cx, h, cx + rx * k, cy + ry * k).quad(0, cy, cx - rx * k, cy + ry * k).quad(cx, 0, cx - rx * k, cy - ry * k).close().d;
}
/** A butterfly seen from above. */
export function butterfly(w: number, h: number): string {
  const cx = w / 2, p = new Path();
  p.ellipse(w * 0.02, h * 0.02, w * 0.46, h * 0.56).ellipse(cx + w * 0.02, h * 0.02, w * 0.46, h * 0.56);
  p.ellipse(w * 0.12, h * 0.48, w * 0.34, h * 0.44).ellipse(cx + w * 0.04, h * 0.48, w * 0.34, h * 0.44);
  p.roundRect(cx - w * 0.035, h * 0.12, w * 0.07, h * 0.8, w * 0.035);
  return p.d;
}

// ---- Glitchcore -----------------------------------------------------------------------------------
/** Hooked spikes for the corners. */
export function tribalCorner(w: number, h: number): string {
  const P = (x: number, y: number): Pt => [x * w, y * h], p = new Path();
  const c = (end: Pt, a: Pt, b: Pt) => p.curve(end[0], end[1], a[0], a[1], b[0], b[1]);
  p.move(...P(0, 0.02));
  c(P(0.95, 0.06), P(0.35, 0.0), P(0.7, 0.0)); c(P(0.5, 0.12), P(0.75, 0.1), P(0.6, 0.1)); c(P(0.62, 0.3), P(0.44, 0.16), P(0.5, 0.26));
  c(P(0.3, 0.2), P(0.45, 0.3), P(0.36, 0.26)); c(P(0.06, 0.5), P(0.18, 0.28), P(0.1, 0.38)); c(P(0.3, 0.62), P(0.1, 0.56), P(0.2, 0.62));
  c(P(0.12, 0.5), P(0.26, 0.6), P(0.16, 0.5)); c(P(0.06, 0.95), P(0.1, 0.6), P(0.1, 0.75)); c(P(0.02, 0), P(0, 0.7), P(0, 0.35)); p.close();
  p.move(...P(0.18, 0.18)); c(P(0.4, 0.42), P(0.26, 0.2), P(0.36, 0.3)); c(P(0.18, 0.18), P(0.28, 0.38), P(0.2, 0.28)); p.close();
  return p.d;
}

/** The biohazard sign: lobes (fill) and their holes (cut out with a mask), plus the broken ring. */
export function biohazard(size: number) {
  const s = size, cx = s / 2, cy = s / 2 + s * 0.04, lobes = new Path(), holes = new Path(), ring = new Path();
  for (let k = 0; k < 3; k++) {
    const a = ((k * 120 - 90) * Math.PI) / 180;
    const ox = cx + Math.cos(a) * s * 0.2, oy = cy + Math.sin(a) * s * 0.2;
    lobes.ellipse(ox - s * 0.24, oy - s * 0.24, s * 0.48, s * 0.48);
    const hx = cx + Math.cos(a) * s * 0.27, hy = cy + Math.sin(a) * s * 0.27;
    holes.ellipse(hx - s * 0.16, hy - s * 0.16, s * 0.32, s * 0.32);
    const a0 = ((k * 120 - 90 + 30) * Math.PI) / 180, a1 = ((k * 120 - 90 + 90) * Math.PI) / 180;
    ring.arc(cx, cy, s * 0.3, a0, a1);
  }
  holes.ellipse(cx - s * 0.07, cy - s * 0.07, s * 0.14, s * 0.14);
  const gap = new Path().ellipse(cx - s * 0.33, cy - s * 0.33, s * 0.66, s * 0.66);
  return { lobes: lobes.d, holes: holes.d, ring: ring.d, gap: gap.d, gapWidth: s * 0.05, ringWidth: s * 0.045 };
}

/** The hood of the Glitchcore mark (an original drawing). */
export function hood(s: number): string {
  return new Path().move(s * 0.5, s * 0.04).curve(s * 0.96, s * 0.96, s * 0.9, s * 0.06, s * 0.98, s * 0.5).line(s * 0.04, s * 0.96).curve(s * 0.5, s * 0.04, s * 0.02, s * 0.5, s * 0.1, s * 0.06).close().d;
}

// ---- pixel sprites (creepy cute) ---------------------------------------------------------------------
// One character per pixel: `.` empty, k black outline, w white, p pink, l light pink, r blood red, g grey, s light grey, d dark grey.
export type SpriteId = 'heart' | 'stitchedHeart' | 'eyeHeart' | 'bunny' | 'bow' | 'xFace' | 'drop' | 'bandage' | 'skull';
export const SPRITES: Record<SpriteId, string[]> = {
  heart: ['.kk.kk.', 'kplkppk', 'kpppppk', '.kpppk.', '..kpk..', '...k...'],
  stitchedHeart: ['.kk.kk.', 'kplkppk', 'kpkkkpk', '.kpkpk.', '..kkk..', '...k...'],
  eyeHeart: [
    'k.................k......', 'kgk.....kkk.kkk.......kgk', 'kssgk..kpllkpppk....kgssk', '.kssggkkplpppppkkggkssgk.', '..kssgkkpwwkkkwwpkkgssk..', '...kkkkkpwkkwkkwpkkkkk...',
    '.......kppwwwwwppk.......', '........kpppppppk........', '.........kpppppk.........', '..........kpppk..........', '...........kpk...........', '............k............',
  ],
  bunny: ['.kk......kk...', 'kwwk....kwwk..', 'kwlk....kwlk..', 'kwlkkkkkkwlk..', 'kwkwkwwwwwwwk.', 'kwkwkwwwkkwwk.', 'kwwkwwwwkkwwk.', 'kwkwkwkwwwwlk.', 'kwwlwwkwkwwwk.', '.kwwwwwwwwwk..', '..kkkkkkkkk...'],
  bow: ['kk.....kk', 'kdkk.kkdk', 'kddkkkddk', 'kdkk.kkdk', 'kk.....kk'],
  xFace: ['.kkkkkkkkk.', 'kwwwwwwwwwk', 'kwkwkwkwkwk', 'kwwkwwwkwwk', 'kwkwkwkwkwk', 'kwlwwwwwlwk', 'kwwwkkkwwwk', '.kkkkkkkkk.'],
  drop: ['..r..', '..r..', '.rrr.', '.rrr.', 'rrrrr', 'rrwrr', '.rrr.'],
  bandage: ['..kkk..', '..klk..', 'kkklkkk', 'klllllk', 'kkklkkk', '..klk..', '..kkk..'],
  skull: ['.kkkkk.', 'kwwwwwk', 'kwkwkwk', 'kwwwwwk', '.kwkwk.', '.kwwwk.', '..kkk..'],
};
export const SPRITE_COLORS: Record<string, string> = { k: '#1c1418', w: '#ffffff', p: '#ff4f9a', l: '#ffb3d1', r: '#c4002f', g: '#9a9a9a', s: '#d8d8d8', d: '#555555' };

/** A sprite as runs of same-coloured pixels: [colour, x, y, width] (fewer SVG rects than one per pixel). */
export function spriteRuns(id: SpriteId): { c: string; x: number; y: number; w: number }[] {
  const out: { c: string; x: number; y: number; w: number }[] = [];
  SPRITES[id].forEach((row, y) => {
    let x = 0;
    while (x < row.length) {
      const ch = row[x], col = SPRITE_COLORS[ch];
      if (!col) { x++; continue; }
      let e = x + 1;
      while (e < row.length && row[e] === ch) e++;
      out.push({ c: col, x, y, w: e - x });
      x = e;
    }
  });
  return out;
}

/** The outline of a rectangle with stepped (pixel) corners, as CSS clip-path polygon points. */
export function pixelPolygon(step: number): string {
  const s = step, S = 2 * step;
  return `polygon(${S}px 0, calc(100% - ${S}px) 0, calc(100% - ${S}px) ${s}px, calc(100% - ${s}px) ${s}px, calc(100% - ${s}px) ${S}px, 100% ${S}px, 100% calc(100% - ${S}px), calc(100% - ${s}px) calc(100% - ${S}px), calc(100% - ${s}px) calc(100% - ${s}px), calc(100% - ${S}px) calc(100% - ${s}px), calc(100% - ${S}px) 100%, ${S}px 100%, ${S}px calc(100% - ${s}px), ${s}px calc(100% - ${s}px), ${s}px calc(100% - ${S}px), 0 calc(100% - ${S}px), 0 ${S}px, ${s}px ${S}px, ${s}px ${s}px, ${S}px ${s}px)`;
}

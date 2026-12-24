// The skeletons (Mac: Design/XRay/XRaySkeleton.swift): which parts of the atlas are drawn, and where, for a pose. A gesture is
// a function of the seconds since it began; at 0 and after its end every bone is exactly where the still film has it.
// Units are the mockup's points.

export type V2 = [number, number];
/** x, y, w, h in the atlas; offset and pivot in points. */
export type AtlasPart = readonly number[];
export type Atlas = Readonly<Record<string, AtlasPart>>;

export const clamp = (v: number, a = 0, b = 1) => Math.max(a, Math.min(b, v));
export const lerp = (a: number, b: number, t: number) => a + (b - a) * t;
export const smoothstep = (a: number, b: number, x: number) => { const t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); };
/** Share of the way covered in `dt` when following a target with time constant `k`. */
export const ease = (k: number, dt: number) => 1 - Math.exp(-dt / k);
export const rad = (d: number) => (d * Math.PI) / 180;
const out = (t: number) => 1 - (1 - clamp(t)) ** 4;
const inOut = (t: number) => { const u = clamp(t); return u < 0.5 ? 8 * u ** 4 : 1 - (-2 * u + 2) ** 4 / 2; };
const TAU = Math.PI * 2;
const turn = (v: V2, o: V2, a: number): V2 => { const x = v[0] - o[0], y = v[1] - o[1]; return [o[0] + Math.cos(a) * x - Math.sin(a) * y, o[1] + Math.sin(a) * x + Math.cos(a) * y]; };

/** One bone for the GPU: rect(4), matrix(4), place(2), offset(2), pivot(2), density and heart(2). */
export const PART_FLOATS = 16;

/** Collects the bones of one picture. */
export class Pose {
  data: number[] = [];
  zoom = 1;
  shift: V2 = [0, 0];
  /** Names that are not in the atlas. */
  readonly missing: string[] = [];
  constructor(readonly atlas: Atlas) {}

  piv(n: string): V2 { const p = this.atlas[n]; return p ? [p[6], p[7]] : [0, 0]; }

  /** Puts part `n` with its pivot at (x, y), turned by `rot`, scaled by (sx, sy) along the axis `ax`. Returns its matrix. */
  part(n: string, x: number, y: number, rot = 0, o: { sx?: number; sy?: number; ax?: number; mul?: number; heart?: number; m?: number[] } = {}): number[] {
    const r = this.atlas[n];
    if (!r) { this.missing.push(n); return [1, 0, 0, 1]; }
    let m = o.m;
    if (!m) {                                                 // R(rot) · R(ax) · scale(sx, sy) · R(-ax)
      const sx = o.sx ?? 1, sy = o.sy ?? 1, ax = o.ax ?? 0, C = Math.cos(rot), S = Math.sin(rot), ca = Math.cos(ax), sa = Math.sin(ax);
      const e = ca * ca * sx + sa * sa * sy, f = ca * sa * (sx - sy), h = sa * sa * sx + ca * ca * sy;
      m = [C * e - S * f, C * f - S * h, S * e + C * f, S * f + C * h];
    }
    this.data.push(r[0], r[1], r[2], r[3], m[0], m[1], m[2], m[3], x, y, r[4], r[5], r[6], r[7], o.mul ?? 1, o.heart ?? 0);
    return m;
  }
  still(n: string) { const p = this.piv(n); this.part(n, p[0], p[1]); }

  /** A finger: every bone hangs on the one before; a bent bone is drawn shorter and denser, as a real film shows it. */
  chain(names: string[], deg: number[], lean: number) {
    const f = names.map((n) => this.piv(n));
    let M: number[] | null = null, P = f[0];
    names.forEach((n, i) => {
      const nx = f[i + 1] ?? [f[i][0] * 2 - f[i - 1][0], f[i][1] * 2 - f[i - 1][1]];
      const ax = Math.atan2(nx[1] - f[i][1], nx[0] - f[i][0]);
      if (M) { const dx = f[i][0] - f[i - 1][0], dy = f[i][1] - f[i - 1][1]; P = [P[0] + M[0] * dx + M[1] * dy, P[1] + M[2] * dx + M[3] * dy]; }
      const c = Math.cos(rad(deg[i]));
      M = this.part(n, P[0], P[1], lean * (1 + i * 0.35), { sx: c, ax, mul: Math.min(1 / c, 1.9) });
    });
  }
}

// ---- the films that hang over the table ----
export type Scene = 'hand' | 'skate' | 'skull' | 'teeth' | 'knee';
export const SCENES: Scene[] = ['hand', 'skate', 'skull', 'teeth', 'knee'];
export interface SceneInfo { w: number; h: number; gain: (ny: boolean) => number; /** seconds of its gesture */ dur: number; /** how crooked it hangs, degrees */ tilt: number; /** the push its toy gets */ push: number }
export const SCENE: Record<Scene, SceneInfo> = {
  hand: { w: 188, h: 246, gain: () => 0.21, dur: 2.5, tilt: 3.2, push: 1.5 },
  skate: { w: 160, h: 232, gain: () => 0.125, dur: 2.5, tilt: -1.6, push: 0 },
  skull: { w: 178, h: 232, gain: (ny) => (ny ? 0.105 : 0.13), dur: 1.9, tilt: 1.4, push: 1.6 },
  teeth: { w: 256, h: 160, gain: () => 0.17, dur: 1.7, tilt: -2.2, push: 0.6 },
  knee: { w: 160, h: 232, gain: () => 0.125, dur: 1.8, tilt: 1.8, push: 1.6 },
};
/** What hangs there in and out of the New Year season (without the skate: a foot in a shoe has no reason in July). */
export const sceneSet = (newYear: boolean): Scene[] => (newYear ? ['hand', 'skate', 'skull', 'teeth', 'knee'] : ['hand', 'knee', 'skull', 'teeth']);

const bump = (p: number, a: number, up: number, hold: number, down: number) =>
  p < a ? 0 : p < a + up ? inOut((p - a) / up) : p < a + up + hold ? 1 : 1 - inOut((p - a - up - hold) / down);

/** The bones `p` seconds into the gesture; `pend` is the swing of the toy. */
export function scenePose(scene: Scene, atlas: Atlas, p: number, pend: number, newYear: boolean): Pose {
  const o = new Pose(atlas);
  switch (scene) {
    case 'hand': {                                            // the fingers close and open
      o.still('palm');
      for (let j = 0; j < 4; j++) {
        const g = bump(p, 0.05 + j * 0.085, 0.42, 0.62, 0.5);
        o.chain([`f${j}a`, `f${j}b`, `f${j}c`], [34 * g, 57 * g, 70 * g], rad([9, 3, -3, -9][j]) * g);
      }
      const g = bump(p, 0.3, 0.45, 0.45, 0.5);
      o.chain(['ta', 'tb'], [18 * g, 34 * g], rad(15) * g);
      if (newYear) { const b = o.piv('handBall'); o.part('handBall', b[0], b[1], pend); }
      break;
    }
    case 'skate': {                                           // a push on the ice
      const e = bump(p, 0, 0.35, 1.3, 0.7), a = rad(3) * Math.sin((p * TAU) / 1.25) * e, b = rad(-7.5) * Math.sin((p * TAU) / 1.25 - 1) * e, hip: V2 = [96, -120];
      const s = turn(o.piv('shin'), hip, a), f = turn(o.piv('foot'), hip, a);
      o.part('shin', s[0], s[1], a); o.part('foot', f[0], f[1], a + b);
      break;
    }
    case 'skull': {                                           // laughs with its jaw
      const q = p - 0.12, open = q <= 0 || q > 1.35 ? 0 : Math.abs(Math.sin((q * Math.PI) / 0.45)) ** 0.8;
      const t = rad(3.2) * Math.sin((p * TAU) / 0.9) * bump(p, 0, 0.25, 1.1, 0.5), n = o.piv('neck');
      if (!newYear) { o.zoom = 1.2913; o.shift = [-25.3, -111.5]; }        // no antlers: the skull fills the film
      const at = (v: V2): V2 => { const r = turn(v, n, t); return [r[0], r[1] - open * 1.6]; };
      o.still('neck');
      const c = at(o.piv('cran')), j = at(o.piv('jaw'));
      o.part('cran', c[0], c[1], t);
      o.part('jaw', j[0] - Math.sin(t) * open * 9.5, j[1] + open * 9.5, t, { sy: 1 - open * 0.03 });
      if (newYear) { const h = at(o.piv('horns')); o.part('horns', h[0], h[1], t + pend * 0.5); }
      break;
    }
    case 'teeth': {                                           // two bites
      const one = (u: number) => (u < 0 || u > 0.6 ? 0 : u < 0.3 ? inOut(u / 0.3) : u < 0.4 ? lerp(1, -0.62, out((u - 0.3) / 0.1)) : lerp(-0.62, 0, inOut((u - 0.4) / 0.2)));
      const b = one(p - 0.05) + one(p - 0.7), j = o.piv('jawLow');
      o.still('jawUp');
      o.part('jawLow', j[0], j[1] + b * 9.5, rad(0.7) * b);
      if (newYear) { const c = o.piv('cane'); o.part('cane', c[0], c[1] + Math.min(0, b) * 2, pend * 0.16); }
      break;
    }
    case 'knee': {                                            // the hammer test
      const k = p < 0.12 ? 0 : Math.exp(-(p - 0.12) * 2.3) * Math.sin(((p - 0.12) * TAU) / 0.62) * smoothstep(1.8, 1.3, p);
      const pt = o.piv('patella'), t = o.piv('tibia');
      o.still('femur');
      o.part('patella', pt[0], pt[1] - Math.abs(k) * 6);
      o.part('tibia', t[0], t[1], rad(-7) * k);
      if (newYear) { const b = turn(o.piv('kneeBell'), t, rad(-7) * k); o.part('kneeBell', b[0], b[1], pend * 0.6); }
      break;
    }
  }
  return o;
}

// ---- the record: in season a fir tree of ribs with toys and a garland, otherwise a chest. 480×480 ----
const UNIT = 4.8;                                             // the tree is described in hundredths of the record
/** The right or left (`side` ±1) branch `i` as 17 points. */
function branch(i: number, side: number): V2[] {
  const y0 = 16 + i * 6.3, W = 7.5 + i * 3.65, dr = 5.5 + i * 1.25, q0 = Math.sin((Math.PI / 2) * 0.94);
  return Array.from({ length: 17 }, (_, q): V2 => {
    const t = q / 16, reach = 2.5 + ((W - 2.5) * Math.sin(((t * Math.PI) / 2) * 0.94)) / q0;
    return [50 + side * reach, y0 - (1.2 + i * 0.12) * Math.sin(t * Math.PI * 0.62) + dr * t ** 1.7 - 2.2 * smoothstep(0.76, 1, t)];
  });
}
const branches = Array.from({ length: 9 }, (_, i) => [branch(i, -1), branch(i, 1)]);
/** A point on a branch turned by `angle` (its breathing), in the record's points. */
export function onBranch(i: number, side: number, t: number, angle: number): V2 {
  const R = branches[i][side > 0 ? 1 : 0], a = t * 16, k = Math.min(15, Math.floor(a)), u = a - k;
  const p = turn([lerp(R[k][0], R[k + 1][0], u), lerp(R[k][1], R[k + 1][1], u)], R[0], -side * angle);
  return [p[0] * UNIT, p[1] * UNIT];
}
export interface Toy { i: number; s: number; t: number; r: number; name: string }
export const TOYS: Toy[] = ([[2, -1, 0.93, 2.3, 'ball'], [3, 1, 0.9, 2.5, 'bell'], [4, -1, 0.62, 2.5, 'ball'], [5, 1, 0.95, 2.8, 'ball'], [5, -1, 0.96, 2.7, 'bell'],
  [6, 1, 0.55, 2.9, 'ballB'], [7, -1, 0.66, 3.2, 'ballB'], [8, -1, 0.96, 3, 'ballB'], [8, 1, 0.9, 3, 'bell'], [8, 1, 0.42, 3, 'ballB']] as const).map(([i, s, t, r, name]) => ({ i, s, t, r, name }));
/** The garland: from one branch end to another, with this many lamps. */
export const SWAGS = [[1, -1, 1, 2, 1, 1, 2], [2, 1, 1, 4, -1, 1, 3], [4, -1, 1, 5, 1, 0.98, 4], [5, 1, 0.98, 7, -1, 1, 4], [7, -1, 1, 8, 1, 1, 5]] as const;

/** `ribs`: the angle of every branch, `swing`: of every toy, `beat` 0...1: the heart. */
export function recordPose(atlas: Atlas, ribs: number[], swing: number[], beat: number, newYear: boolean): Pose {
  const o = new Pose(atlas), p = o.piv('heart');
  o.still(newYear ? 'treeBase' : 'cageBase');
  o.part('heart', p[0], p[1], 0, { sx: 1 + beat * 0.085, sy: 1 + beat * 0.085, mul: 1 + beat * 0.3, heart: 1 });
  for (let i = 0; i < (newYear ? 9 : 10); i++) {
    const n = newYear ? `rib${i}` : `cage${i}`, r = o.piv(n), g = ribs[Math.min(i, 8)], c = Math.cos(g), s = Math.sin(g);
    o.part(n, r[0], r[1], -g);
    o.part(n, 480 - r[0], r[1], 0, { m: [-c, -s, -s, c] });
  }
  if (newYear) TOYS.forEach((q, k) => { const at = onBranch(q.i, q.s, q.t, ribs[q.i]), z = q.r / 3.2; o.part(q.name, at[0], at[1], swing[k], { sx: z, sy: z }); });
  return o;
}

// Everything that moves on the light table, without any drawing (Mac: Design/XRay/XRayModel.swift): the song's place, the
// spine, the breathing record, the garland, the films with their gestures. `step` moves it by a moment.
import { SCENE, SCENES, SWAGS, TOYS, clamp, ease, lerp, onBranch, rad, sceneSet, type Scene, type V2 } from './pose';

/** full: as in the mockup; calm: no gestures of their own, no wave along the spine; still: one picture. */
export type XRayMotion = 'full' | 'calm' | 'still';
const TAU = Math.PI * 2;

export interface Film {
  key: string; scene: Scene;
  x: number; tx: number; y: number; ty: number; wait: number;       // place and where it is going
  a: number; v: number;                                             // swing on its clip
  hot: number; press: number; op: number; sway: number;
  hover: boolean; gone: boolean; lx: number | null;
}
/** The state every film picture shares: its gesture, the swing of its toy. */
interface SceneState { g: number; pend: number; pv: number; cool: number; dirty: boolean }
const freshScene = (): SceneState => ({ g: -1, pend: 0, pv: 0, cool: 0, dirty: true });
export interface Lamp { swag: number; t: number; color: number; b: number; off: number; next: number; pos: V2 }

const zeros = (n: number) => new Array<number>(n).fill(0);
class Spine {
  n = 0;
  amp: number[] = []; lit: number[] = []; flash: number[] = []; y: number[] = []; vy: number[] = []; hov: number[] = [];
  on: boolean[] = []; want: boolean[] = []; at: number[] = [];
  /** Another number of vertebrae: every new one starts as the old one that stood at its place. */
  resize(m: number) {
    if (m === this.n) return;
    const N = this.n, pick = <T,>(a: T[], none: T) => Array.from({ length: m }, (_, i) => (N === 0 ? none : a[Math.min(N - 1, Math.floor((i * N) / m))]));
    this.amp = pick(this.amp, 0.02); this.lit = pick(this.lit, 0); this.on = pick(this.on, false); this.want = pick(this.want, false); this.at = pick(this.at, 0);
    this.flash = zeros(m); this.y = zeros(m); this.vy = zeros(m); this.hov = zeros(m); this.n = m;
  }
}

/** One vertebra is four seconds. A short track still gets a spine, a long mix never gets more than 72 pieces. */
export const vertebrae = (duration: number, limit = 72) => Math.min(Math.max(Math.min(limit, 24), duration > 0 ? Math.round(duration / 4) : 54), Math.max(8, limit));
/** Peaks of a finished track all sit near the top. Spread them, so that a verse and a drop look and sound different here. */
export function stretch(b: number[]): number[] {
  const top = Math.max(0, ...b);
  if (b.length <= 8 || !(top > 0)) return b;
  const low = Math.min([...b].sort((x, y) => x - y)[Math.floor(b.length / 10)] * 0.72, top * 0.7);
  return b.map((v) => Math.max(0.07, Math.max(0, (v - low) / (top - low)) ** 1.25));
}
/** Loudness per vertebra, the loudest one is 1. Unknown loudness gives an even, low spine. */
export function heights(bars: number[], n: number): number[] {
  if (bars.length < 2 || n <= 0) return new Array<number>(Math.max(0, n)).fill(0.3);
  const v = Array.from({ length: n }, (_, i) => {
    const lo = Math.floor((i / n) * bars.length), hi = Math.min(bars.length, Math.max(lo + 1, Math.ceil(((i + 1) / n) * bars.length)));
    let s = 0;
    for (let k = lo; k < hi; k++) s += bars[k];
    return s / Math.max(1, hi - lo);
  });
  const top = Math.max(...v);
  return top > 0 ? v.map((x) => x / top) : new Array<number>(n).fill(0.3);
}
/** Where the films hang, given their pictures (mockup units; the first one overlaps the record). */
export function filmPlaces(s: Scene[]): number[] {
  let x = 476;
  const free = s.map((f, i) => { const at = x; x += SCENE[f].w + [30, -8, 16, 16][Math.min(i, 3)]; return at; });
  if (s.length === 0) return free;
  // four wide pictures: all move together a little, so that the last one stays whole
  const over = Math.max(0, free[s.length - 1] + SCENE[s[s.length - 1]].w - 1256);
  return free.map((v, i) => v - (over * i) / Math.max(1, s.length - 1));
}

/** Another track comes (0.14.0): a beam runs along the spine. Behind it stands the new song, before it the end of the old one. */
export interface Sweep { bars: number[]; t: number; duration: number; began: number; heights: number[]; edge: number; passed: number }
export const sweepFraction = (s: Sweep) => (s.duration > 0 ? clamp((s.t + s.passed) / s.duration) : 0);

export class XRayModel {
  private _motion: XRayMotion = 'full';
  private _newYear = true;
  // the song
  t = 0; duration = 0; playing = false; liked = false;
  private bars: number[] = [];
  private target: number[] = [];
  private ampAt = -9;
  // the picture
  now = 0; e = 0; loud = 0.4; slow = 0.4; beat = 0; heart = 0; spin = 0;
  readonly ribs = zeros(9);
  readonly toys = zeros(TOYS.length);
  private toyV = zeros(TOYS.length); private toyX: (number | null)[] = TOYS.map(() => null); private toyPV = zeros(TOYS.length);
  readonly lamps: Lamp[] = [];
  cord: V2[][] = [];
  readonly spine = new Spine();
  films: Film[] = [];
  readonly scenes: Record<Scene, SceneState>;
  hoverVertebra = -1;
  sweep: Sweep | null = null;
  private _fixed: number | null = null;
  private phase = 0; private lampAt = 0.35; private chasing = false; private idle = 5.5; private turnAt = 0; private filmsAt = 0;

  constructor(readonly hasRecord: boolean, readonly hasSpine: boolean) {
    this.scenes = Object.fromEntries(SCENES.map((s) => [s, freshScene()])) as Record<Scene, SceneState>;
    SWAGS.forEach((w, q) => {
      for (let i = 0; i < w[6]; i++) { const k = this.lamps.length; this.lamps.push({ swag: q, t: (i + 1) / (w[6] + 1), color: k % 3, b: 0, off: 0, next: 1 + (((k * 7919) % 97) / 97) * 4, pos: [0, 0] }); }
    });
    this.placeCord();
  }

  get motion() { return this._motion; }
  set motion(m: XRayMotion) { if (m !== this._motion) { this._motion = m; this.settlePoses(); } }
  get newYear() { return this._newYear; }
  set newYear(v: boolean) { if (v !== this._newYear) { this._newYear = v; this.settlePoses(); this.setFilms(this.films.filter((f) => !f.gone).map((f) => f.key)); } }
  /** The small spines have as many vertebrae as look like vertebrae at their size; the big one has one for every 4 seconds. */
  set fixedVertebrae(n: number | null) { if (n !== this._fixed) { this._fixed = n; this.recount(); } }

  // ---- the song ----
  private recount() {
    if (!this.hasSpine) return;
    this.spine.resize(this._fixed ?? vertebrae(this.duration));
    this.target = heights(this.bars, this.spine.n);
    if (this.sweep) this.sweep.heights = heights(this.sweep.bars, this.spine.n);
    this.light(this.fraction, false);
  }
  /** The old song is kept as it is now; to be called before the new one is told. */
  beginSweep() {
    this.sweep = this._motion === 'still' || !(this.duration > 0) ? null
      : { bars: this.bars, t: this.t, duration: this.duration, began: this.now, heights: [...this.target], edge: 0, passed: 0 };
  }
  /** The beam is at `edge` (0...1), `passed` seconds after it began; at the end only the new song is left. */
  sweepTo(edge: number, passed: number) {
    const s = this.sweep, n = this.spine.n;
    if (!s) return;
    for (let j = 0; j < n; j++) { const x = (j + 0.5) / n; if (x > s.edge && x <= edge) this.spine.flash[j] = 1; }
    if (edge >= 1) this.sweep = null; else { s.edge = edge; s.passed = passed; }
    this.light(this.fraction, false);
  }
  /** The song this vertebra belongs to is still the old one. */
  private before(j: number): Sweep | null { const s = this.sweep; return s && (j + 0.5) / Math.max(1, this.spine.n) > s.edge ? s : null; }
  get fraction() { return this.duration > 0 ? clamp(this.t / this.duration) : 0; }
  setBars(raw: number[]) {
    const b = stretch(raw);
    if (b.length === this.bars.length && b.every((v, i) => v === this.bars[i])) return;
    this.bars = b; this.ampAt = this.now;
    if (this.hasSpine) this.target = heights(b, this.spine.n);
  }
  /** Another track: the lit vertebrae go out one after another from the right. */
  newTrack() { this.t = 0; this.ampAt = this.now; this.light(1, true); }
  setDuration(d: number) { if (Math.abs(d - this.duration) > 0.01) { this.duration = d; this.recount(); } }
  setPlaying(p: boolean) { if (p !== this.playing) { this.playing = p; this.lampAt = this.now; } }
  /** The player's report. A small difference is made up smoothly, a jump moves the place at once. */
  report(p: number) {
    const d = p - this.t;
    if (Math.abs(d) > 0.7) { const from = this.fraction; this.t = p; this.light(from, Math.abs(d) > 2); } else this.t += d * 0.2;
  }
  /** The person drags along the spine. */
  scrub(f: number) { const from = this.fraction; this.t = clamp(f) * Math.max(0, this.duration - 0.05); this.light(from, true); }
  /** A press on the spine: a wave runs along it. */
  strike(f: number, power: number) {
    if (this._motion !== 'full' || this.spine.n === 0) return;
    const j = Math.min(this.spine.n - 1, Math.floor(f * this.spine.n));
    for (let k = -2; k <= 2; k++) if (j + k >= 0 && j + k < this.spine.n) this.spine.vy[j + k] += power * Math.exp((-k * k) / 1.6);
  }
  /** Which vertebrae are on; after a jump they switch one by one, starting from where the song was. */
  private light(from: number, domino: boolean) {
    const s = this.spine, n = s.n, k = this.fraction * n;
    const old = this.sweep ? sweepFraction(this.sweep) * n : 0;
    for (let j = 0; j < n; j++) if (s.want[j] !== j < (this.before(j) ? old : k)) {
      s.want[j] = !s.want[j];
      s.at[j] = this.now + (domino && this._motion !== 'still' && !this.sweep ? Math.min(0.014, 0.3 / n) * Math.abs(j - from * n) : 0);
    }
  }
  private loudness() {
    const b = this.bars;
    if (b.length < 2 || !(this.duration > 0)) return 0.4;
    const x = clamp(this.t / this.duration) * (b.length - 1), i = Math.floor(x);
    return lerp(b[i], b[Math.min(b.length - 1, i + 1)], x - i);
  }

  // ---- films ----
  /** The next tracks, nearest first. Films that stay move over, new ones drop in, played ones fly up. */
  setFilms(keys: string[]) {
    const set = sceneSet(this._newYear);
    if (this.now - this.filmsAt < 1.5) this.films = [];              // the page is still finding out what comes next: hang them anew
    else if (this.films.length === 0) this.filmsAt = this.now;
    const used = this.films.filter((f) => !f.gone && keys.includes(f.key)).map((f) => f.scene), order: { key: string; scene: Scene }[] = [];
    for (const key of keys) {
      const old = this.films.find((f) => f.key === key && !f.gone && set.includes(f.scene));
      if (old) { order.push({ key, scene: old.scene }); continue; }
      // the picture after the last one, that no other film shows now
      const last = order[order.length - 1], start = last ? set.indexOf(last.scene) + 1 : 0;
      const scene = set.map((_, i) => set[(start + i) % set.length]).find((s) => !used.includes(s)) ?? set[start % set.length];
      used.push(scene); order.push({ key, scene });
    }
    const xs = filmPlaces(order.map((o) => o.scene)), first = this.films.length === 0;
    for (const f of this.films) if (!order.some((o) => o.key === f.key && o.scene === f.scene)) { f.gone = true; f.ty = -300; }
    order.forEach((o, n) => {
      const old = this.films.find((f) => f.key === o.key && f.scene === o.scene && !f.gone);
      if (old) { old.tx = xs[n]; return; }
      const still = this._motion === 'still';
      this.films.push({ ...o, x: xs[n], tx: xs[n], y: still ? 0 : -300, ty: 0, wait: still ? 0 : 0.12 + (first ? n + 1 : Math.max(0, n - order.length + 2)) * 0.06, a: 0, v: 0, hot: 0, press: 0, op: still ? 1 : 0, sway: -1, hover: false, gone: false, lx: null });
    });
  }
  hoverFilm(key: string | null) {
    for (const f of this.films) {
      const h = f.key === key && !f.gone;
      if (h === f.hover) continue;
      f.hover = h;
      if (h && this._motion !== 'still') { f.sway *= -1; f.v += f.sway * 1.1; this.gesture(f.scene); }
      if (!h) f.press = 0;
    }
  }
  pressFilm(key: string | null) { for (const f of this.films) f.press = f.key === key ? 1 : 0; }
  gesture(s: Scene) { const o = this.scenes[s]; if (o.g < 0) { o.g = 0; o.pv += SCENE[s].push; } }
  private settlePoses() { for (const s of SCENES) this.scenes[s] = freshScene(); for (const f of this.films) { f.a = 0; f.v = 0; } }

  // ---- time ----
  private placeCord() {
    this.cord = SWAGS.map((w, q) => {
      const a = onBranch(w[0], w[1], w[2], this.ribs[w[0]]), b = onBranch(w[3], w[4], w[5], this.ribs[w[3]]), h = 10 + q * 3.5;
      const sag = (t: number): V2 => [lerp(a[0], b[0], t), lerp(a[1], b[1], t) + h * 4 * t * (1 - t)];
      for (const l of this.lamps) if (l.swag === q) { const p = sag(l.t); l.pos = [p[0], p[1] + 5]; }
      return Array.from({ length: 17 }, (_, i) => sag(i / 16));
    });
  }

  /** `song`: the song goes on too (not while a still picture is being settled). */
  step(dt: number, song = true) {
    this.now += dt;
    if (this.playing && song) { this.t = this.duration > 0 ? Math.min(this.duration, this.t + dt) : this.t + dt; this.light(0, false); }
    const L = this.loudness();
    this.loud += (L - this.loud) * ease(0.25, dt); this.slow += (L - this.slow) * ease(2.2, dt);
    this.chasing = this.slow > 0.66 ? true : this.slow < 0.58 ? false : this.chasing;
    this.e += ((this.playing ? 1 : 0) - this.e) * ease(0.55, dt);
    if (this.hasRecord) this.stepRecord(dt);
    if (this.hasSpine) this.stepSpine(dt);
    if (this.films.length > 0) this.stepFilms(dt);
  }

  private stepRecord(dt: number) {
    const still = this._motion === 'still', e = this.e;
    this.spin += dt * e * 3.49;
    // breath: a wave runs down the branches, deeper when the music is louder
    this.phase += ((dt * TAU) / 4.4) * e;
    const depth = still ? 0 : rad(0.75 + 1.55 * this.slow) * e * (this._newYear ? 1 : 0.7);
    for (let i = 0; i < 9; i++) this.ribs[i] = depth * Math.sin(this.phase - i * 0.24) * (1 - 0.035 * i);
    // heart: two beats, then rest; a liked track keeps it beating
    const hp = this.t % 0.96, lub = Math.exp(-(((hp - 0.1) / 0.055) ** 2)) + 0.6 * Math.exp(-(((hp - 0.3) / 0.06) ** 2));
    this.beat += ((this.liked && !still ? lub * e : 0) - this.beat) * ease(0.03, dt);
    this.heart += ((this.liked ? 0.3 + 0.1 * e : 0) - this.heart) * ease(this.liked ? 0.12 : 0.3, dt);
    if (!this._newYear) return;
    TOYS.forEach((o, k) => {
      if (still) { this.toys[k] = 0; this.toyV[k] = 0; return; }
      const x = onBranch(o.i, o.s, o.t, this.ribs[o.i])[0], ax = (x - (this.toyX[k] ?? x)) / dt, w = TAU / (1.02 + o.r * 0.09 + (k % 3) * 0.05);
      this.toyX[k] = x;
      const pull = clamp(-(ax - this.toyPV[k]) * 0.006 * w, -0.4, 0.4);
      this.toyPV[k] = ax;
      this.toyV[k] += (-w * w * Math.sin(this.toys[k]) - 0.55 * this.toyV[k]) * dt + pull + Math.sin(this.now * w * 0.97 + o.i) * dt * 1.1 * e * (0.35 + this.loud);
      this.toys[k] = clamp(this.toys[k] + this.toyV[k] * dt, -0.5, 0.5);
    });
    // garland: twinkles in the quiet parts, runs through its colours in the loud ones
    const n = this.lamps.length, st = Math.floor(this.t / 0.96);
    this.lamps.forEach((l, k) => {
      const on = this.playing ? this.now > this.lampAt + 0.05 + k * 0.03 : this.now < this.lampAt + (n - 1 - k) * 0.02;
      let w = 0;
      if (on) {
        if (still) w = 0.8; else if (this.chasing) w = l.color === st % 3 ? 1 : 0.26; else {
          l.next -= dt;
          if (l.next < 0) { l.off = 0.28 + (((k * 37 + st * 13) % 50) / 50) * 0.55; l.next = 1.3 + (((k * 53 + st * 29) % 60) / 60) * 3.6; }
          l.off -= dt; w = l.off > 0 ? 0.1 : 0.84;
        }
      }
      l.b += (w - l.b) * ease(w > l.b ? 0.06 : still ? 0.4 : 0.2, dt);
    });
    this.placeCord();
  }

  private stepSpine(dt: number) {
    const s = this.spine, n = s.n, still = this._motion === 'still';
    if (n === 0 || this.target.length !== n) return;
    const kUp = still ? 1 : ease(0.075, dt), kOn = ease(0.045, dt), kOff = ease(0.14, dt), kHov = ease(0.05, dt), fade = Math.exp(-dt / 0.34);
    let moving = false;
    for (let j = 0; j < n; j++) {
      if (this.now > this.ampAt + (j * 0.24) / n) s.amp[j] += ((this.before(j)?.heights[j] ?? this.target[j]) - s.amp[j]) * kUp;
      if (this.now >= s.at[j]) s.on[j] = s.want[j];
      const on = s.on[j];
      if (on && s.lit[j] < 0.02 && !still && this.now > 1) s.flash[j] = 1;
      s.lit[j] += ((on ? 1 : 0) - s.lit[j]) * (still ? 1 : on ? kOn : kOff);
      if (s.lit[j] < 0.001) s.lit[j] = 0;
      s.flash[j] *= fade;
      s.hov[j] += ((j === this.hoverVertebra ? 1 : 0) - s.hov[j]) * kHov;
      moving ||= Math.abs(s.vy[j]) > 0.01 || Math.abs(s.y[j]) > 0.001;
    }
    if (!moving) return;
    const h = dt / 4;
    for (let q = 0; q < 4; q++) {
      for (let j = 0; j < n; j++) s.vy[j] += (2200 * ((s.y[j - 1] ?? 0) + (s.y[j + 1] ?? 0) - 2 * s.y[j]) - 150 * s.y[j] - 7 * s.vy[j]) * h;
      for (let j = 0; j < n; j++) s.y[j] += s.vy[j] * h;
    }
  }

  private stepFilms(dt: number) {
    const still = this._motion === 'still';
    for (const k of SCENES) {
      const s = this.scenes[k], was = s.g;
      if (s.g >= 0) { s.g += dt; if (s.g >= SCENE[k].dur) { s.g = -1; s.cool = this.now + 0.9; } }
      s.pv += (-46 * s.pend - 2.2 * s.pv) * dt;
      s.pend = still ? 0 : s.pend + s.pv * dt;
      if (k === 'skull' && s.g > 0 && s.g < 1.5) s.pv += Math.sin((s.g * TAU) / 0.45) * dt * 7;
      s.dirty ||= s.g >= 0 || was >= 0 || Math.abs(s.pend) + Math.abs(s.pv) > 0.0015;
    }
    for (const o of this.films) {
      if (o.wait > 0) { o.wait -= dt; continue; }
      o.x += (o.tx - o.x) * (still ? 1 : ease(0.105, dt));
      o.y += (o.ty + o.press * 3 - o.y) * (still ? 1 : ease(o.gone ? 0.085 : 0.1, dt));
      if (still) o.a = 0; else { o.v += (-23 * o.a - 1.9 * o.v) * dt + clamp((o.x - (o.lx ?? o.x)) * 0.012, -0.5, 0.5); o.a += o.v * dt; }
      o.lx = o.x;
      o.hot += ((o.hover ? 1 : 0) - o.hot) * ease(0.07, dt);
      o.op += ((o.gone ? 0 : 1) - o.op) * (still ? 1 : ease(o.gone ? 0.05 : 0.12, dt));
      if (o.hover && !still && this.scenes[o.scene].g < 0 && this.now > this.scenes[o.scene].cool) this.gesture(o.scene);
    }
    this.films = this.films.filter((f) => !(f.gone && f.y < -285));
    // now and then a film moves on its own
    if (!this.playing || this._motion !== 'full' || this.films.some((f) => f.hover)) return;
    this.idle -= dt;
    if (this.idle < 0) {
      const v = this.films.filter((f) => !f.gone);
      if (v.length > 0) { const f = v[this.turnAt++ % v.length]; this.gesture(f.scene); f.v += 0.35; }
      this.idle = 6.5;
    }
  }

  /** Brings everything to rest at once (a still picture, the first frame). */
  settle(seconds = 3) { for (let i = 0; i < Math.floor(seconds * 30); i++) this.step(1 / 30, false); }

  /** Eight numbers per vertebra: height, lit, dy, tilt; flash, lamp row, hover, brightness. */
  spineData(out: Float32Array) {
    const s = this.spine, k = Math.floor(this.fraction * s.n), still = this._motion === 'still', e = this.e;
    for (let j = 0; j < s.n; j++) {
      const run = still || !this._newYear ? 1 : 1 + e * (0.1 * Math.cos(TAU * (this.t / 2.88 - (j % 3) / 3)) - 0.07);
      const bright = (0.66 + 0.34 * e) * run * (k === j ? 0.92 + 0.3 * this.loud * e : 1);
      out.set([s.amp[j], s.lit[j], s.y[j], ((s.y[j + 1] ?? 0) - (s.y[j - 1] ?? 0)) * 0.012, s.flash[j], this._newYear ? j % 3 : 0, s.hov[j], bright], j * 8);
    }
  }

  /** Something moves quickly: a film, a gesture, a struck spine, lamps coming on. Breath, twinkling and the mark do not need 60 frames. */
  get quick(): boolean {
    if (this.sweep || this.now < 1.5 || this.now < this.ampAt + 0.8 || this.now < this.lampAt + 1.3) return true;
    if (this.hoverVertebra >= 0 || (this.hasRecord && this.spine.flash.some((v) => v > 0.25)) || this.spine.vy.some((v) => Math.abs(v) > 1.5)) return true;
    if (SCENES.some((k) => this.scenes[k].g >= 0 || Math.abs(this.scenes[k].pv) > 0.05)) return true;
    return this.films.some((f) => f.gone || f.wait > 0 || f.hover || Math.abs(f.x - f.tx) > 0.3 || Math.abs(f.y - f.ty) > 0.3 || Math.abs(f.v) > 0.03);
  }
}

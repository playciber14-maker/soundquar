// The equalizer (0.16.0): ten bands, the ready presets, the user's own ones, the curve. No player and no page inside, so it can
// be tested. The sound itself is made by native-engine/src/eq.rs; the Mac version has the same rules (Equalizer/*.swift), and
// scripts/eq-cases.json checks all three.
//
// Neighbouring bands reach into each other, so three sliders at +5 would add up to more than 5. `solve` finds band strengths with
// which the curve passes through every slider: a slider means what it shows.
import type { KeyValue } from './store';

/** Hz, an octave apart. */
export const BANDS = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
export const LABELS = ['31', '62', '125', '250', '500', '1к', '2к', '4к', '8к', '16к'];
/** A slider goes from -12 to +12 dB in steps of a half. */
export const MOST = 12, STEP = 0.5;

export interface Preset { key: string; name: string; gains: number[] }
export const READY: Preset[] = [
  { key: 'flat', name: 'Ровно', gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0] },
  { key: 'bass', name: 'Больше баса', gains: [5, 5, 4, 2, 0, 0, 0, 0, 0, 0] },
  { key: 'trap', name: 'Трэп', gains: [5, 5, 3, 0, -1, 0, 1, 2, 2, 2] },
  { key: 'electro', name: 'Электроника', gains: [4, 4, 2, 0, -1, 0, 1, 2, 3, 3] },
  { key: 'rock', name: 'Рок', gains: [3, 3, 2, 0, -1, 0, 1, 3, 3, 2] },
  { key: 'live', name: 'Живые инструменты', gains: [1, 2, 2, 1, 0, 1, 1, 2, 2, 1] },
  { key: 'voice', name: 'Голос', gains: [-5, -4, -2, 0, 2, 3, 3, 2, 0, -1] },
  { key: 'soft', name: 'Мягко', gains: [0, 1, 1, 1, 0, -1, -2, -3, -4, -5] },
  { key: 'quiet', name: 'Тихо играет', gains: [5, 4, 2, 0, 0, 0, 0, 1, 3, 4] },
];
const flat = (g: readonly number[]) => g.every((v) => v === 0);
const same = (a: readonly number[], b: readonly number[]) => a.length === b.length && a.every((v, i) => v === b[i]);

/** One filter of the second order (RBJ's cookbook), already divided by a0: b0 b1 b2 a1 a2. */
export type Section = readonly [number, number, number, number, number];

/** The filter of band `i` with strength `g` dB at a sample rate: shelves at both ends, peaks between them. */
export function section(i: number, g: number, rate = 44100): Section {
  const A = 10 ** (g / 40);
  if (i > 0 && i < BANDS.length - 1) {
    const w = (2 * Math.PI * BANDS[i]) / rate, a = Math.sin(w) / (2 * 1.41), c = Math.cos(w), n = 1 + a / A;
    return [(1 + a * A) / n, (-2 * c) / n, (1 - a * A) / n, (-2 * c) / n, (1 - a / A) / n];
  }
  const low = i === 0, w = (2 * Math.PI * BANDS[i] * (low ? 1.6 : 0.62)) / rate, c = Math.cos(w), s = Math.sqrt(A) * Math.sin(w) * Math.SQRT2, k = low ? 1 : -1;
  const n = A + 1 + k * (A - 1) * c + s;
  return [(A * (A + 1 - k * (A - 1) * c + s)) / n, (2 * k * A * (A - 1 - k * (A + 1) * c)) / n, (A * (A + 1 - k * (A - 1) * c - s)) / n,
    (-2 * k * (A - 1 + k * (A + 1) * c)) / n, (A + 1 + k * (A - 1) * c - s) / n];
}
/** How much one filter lifts frequency `f`, in dB. */
export function lift([b0, b1, b2, a1, a2]: Section, f: number, rate = 44100): number {
  const w = (2 * Math.PI * f) / rate, c1 = Math.cos(w), s1 = Math.sin(w), c2 = Math.cos(2 * w), s2 = Math.sin(2 * w);
  const size = (x: number, y: number, z: number) => (x + y * c1 + z * c2) ** 2 + (y * s1 + z * s2) ** 2;
  return 10 * Math.log10(size(b0, b1, b2) / size(1, a1, a2));
}
const sum = (all: Section[], f: number) => all.reduce((n, s) => n + lift(s, f), 0);

/** Band strengths with which the curve passes through `gains`. */
export function solve(gains: readonly number[]): number[] {
  const x = [...gains];
  if (flat(x)) return x;
  for (let k = 0; k < 24; k++) {
    const all = x.map((g, i) => section(i, g)), off = BANDS.map((f, i) => gains[i] - sum(all, f));
    for (let i = 0; i < x.length; i++) x[i] = Math.min(18, Math.max(-18, x[i] + 0.7 * off[i]));
  }
  return x;
}
/** The whole curve for these sliders, as a function of the frequency. */
export function curveOf(gains: readonly number[]): (hz: number) => number {
  if (flat(gains)) return () => 0;
  const all = solve(gains).map((g, i) => section(i, g));
  return (hz) => sum(all, hz);
}
/** 20 Hz ... 20 kHz, 24 places an octave: where the curve's top is looked for. */
const GRID = Array.from({ length: 241 }, (_, i) => 20 * 1000 ** (i / 240));
/** How much quieter everything becomes (dB, not below 0): songs are recorded at the very limit, so what is lifted above it would
 *  crackle. It is the height of the curve's highest place. */
export function quieter(gains: readonly number[]): number {
  if (flat(gains)) return 0;
  const at = curveOf(gains);
  return GRID.reduce((top, f) => Math.max(top, at(f)), 0);
}

/** A slider's value: inside its limits, on a step; nonsense is 0. */
export function tidy(g: unknown): number {
  if (typeof g !== 'number' || !Number.isFinite(g)) return 0;
  const n = Math.abs(g) / STEP, v = Math.min(MOST, Math.floor(n + 0.5) * STEP);          // a half goes away from zero, as in Swift and Rust
  return v === 0 ? 0 : g < 0 ? -v : v;
}
const tidyAll = (g: unknown): number[] | null => (Array.isArray(g) && g.length === BANDS.length ? g.map(tidy) : null);

// ---- names of the user's own presets ----
export const NAME_LENGTH = 30, OWN_MOST = 20;
const letters = (s: string) => (typeof Intl !== 'undefined' && 'Segmenter' in Intl ? Array.from(new Intl.Segmenter('ru', { granularity: 'grapheme' }).segment(s), (x) => x.segment) : Array.from(s));
/** The first `n` letters; an emoji or a letter with its accent is one letter. */
export const firstLetters = (s: string, n: number) => letters(s).slice(0, n).join('');
/** A name as it is kept: one line, no spaces at the ends, at most 30 letters, not one that is already there. */
export function presetName(raw: string, taken: readonly string[]): string {
  const base = firstLetters(raw.split(/[\s\p{Cc}\p{Cf}]+/u).filter(Boolean).join(' '), NAME_LENGTH).trim();
  const wanted = base || 'Мой набор', used = new Set([...taken, ...READY.map((p) => p.name)].map((s) => s.toLowerCase()));
  if (!used.has(wanted.toLowerCase())) return wanted;
  for (let n = 2; ; n++) {
    const tail = ` ${n}`, s = firstLetters(wanted, NAME_LENGTH - tail.length).trim() + tail;
    if (!used.has(s.toLowerCase())) return s;
  }
}

// ---- what is set ----
export interface Own { id: string; name: string; gains: number[] }
export interface EqualizerSettings {
  on: boolean;
  gains: number[];
  /** The key of a ready preset or the id of an own one; null: sliders moved by hand and not saved. */
  chosen: string | null;
  own: Own[];
}
export const freshSettings = (): EqualizerSettings => ({ on: false, gains: [...READY[0].gains], chosen: 'flat', own: [] });
export const chosenOwn = (s: EqualizerSettings) => s.own.find((o) => o.id === s.chosen);
/** An own preset is chosen, but the sliders were moved since. */
export const isChanged = (s: EqualizerSettings) => { const o = chosenOwn(s); return !!o && !same(o.gains, s.gains); };
/** There is something to save: not a ready preset and not an own one as it was saved. */
export const isUnsaved = (s: EqualizerSettings) => s.chosen === null || isChanged(s);
export const isFull = (s: EqualizerSettings) => s.own.length >= OWN_MOST;
/** What is set, in words. */
export function titleOf(s: EqualizerSettings): string {
  const o = chosenOwn(s);
  if (o) return isChanged(s) ? `${o.name}, изменён` : o.name;
  return READY.find((p) => p.key === s.chosen)?.name ?? 'Свой звук';
}

type Change = (s: EqualizerSettings) => EqualizerSettings;
/** What the user does. Touching the presets or the sliders turns the equalizer on: it would be strange not to hear them. */
export const eq = {
  turn: (on: boolean): Change => (s) => ({ ...s, on }),
  choose: (key: string): Change => (s) => {
    const g = READY.find((p) => p.key === key)?.gains ?? s.own.find((o) => o.id === key)?.gains;
    return g ? { ...s, gains: [...g], chosen: key, on: true } : s;
  },
  move: (band: number, to: number): Change => (s) => {
    if (!(band in s.gains)) return s;
    const v = tidy(to);
    if (s.gains[band] === v) return s.on ? s : { ...s, on: true };
    // a ready preset stays what it is
    return { ...s, on: true, gains: s.gains.map((g, i) => (i === band ? v : g)), chosen: chosenOwn(s) ? s.chosen : null };
  },
  /** Saves the sliders under a new name. */
  save: (raw: string, id: string = crypto.randomUUID()): Change => (s) =>
    isFull(s) || !id || s.own.some((o) => o.id === id) || READY.some((p) => p.key === id) ? s
      : { ...s, own: [...s.own, { id, name: presetName(raw, s.own.map((o) => o.name)), gains: [...s.gains] }], chosen: id },
  /** Saves the sliders into the chosen own preset. */
  overwrite: (): Change => (s) => (chosenOwn(s) ? { ...s, own: s.own.map((o) => (o.id === s.chosen ? { ...o, gains: [...s.gains] } : o)) } : s),
  rename: (id: string, raw: string): Change => (s) => ({ ...s, own: s.own.map((o) => (o.id === id ? { ...o, name: presetName(raw, s.own.filter((x) => x.id !== id).map((x) => x.name)) } : o)) }),
  /** The sliders stay where they are. */
  remove: (id: string): Change => (s) => ({ ...s, own: s.own.filter((o) => o.id !== id), chosen: s.chosen === id ? null : s.chosen }),
};

/** Whatever cannot be read is left out; the rest stays. */
export function parseSettings(text: string | null | undefined): EqualizerSettings {
  const s = freshSettings();
  let all: Record<string, unknown>;
  try { all = JSON.parse(text ?? '') as Record<string, unknown>; } catch { return s; }
  if (typeof all !== 'object' || all === null || Array.isArray(all)) return s;
  for (const o of Array.isArray(all.own) ? (all.own as Partial<Own>[]) : []) {
    if (isFull(s)) break;
    const g = tidyAll(o?.gains), id = o?.id;
    if (!g || typeof id !== 'string' || !id || typeof o.name !== 'string' || s.own.some((x) => x.id === id) || READY.some((p) => p.key === id)) continue;
    s.own.push({ id, name: presetName(o.name, s.own.map((x) => x.name)), gains: g });
  }
  const g = tidyAll(all.gains);
  if (!g) return s;
  s.on = all.on === true;
  s.gains = g;
  const ready = READY.find((p) => p.key === all.chosen);
  s.chosen = ready ? (same(ready.gains, g) ? ready.key : null) : s.own.find((o) => o.id === all.chosen)?.id ?? null;
  return s;
}

// ---- the model ----
const KEY = 'sq.equalizer';
export interface EqualizerView {
  settings: EqualizerSettings;
  /** How much quieter everything plays now, in dB (0 while it is off). */
  quieter: number;
  /** The playing track came in a way the equalizer cannot touch. */
  beyond: boolean;
  /** The panel is on the screen. */
  open: boolean;
}

/** The equalizer of the app: a change is heard at once; it is written to the disk when the hand lets go. */
export class EqualizerModel {
  private view: EqualizerView;
  private subs = new Set<() => void>();
  private saved: string;

  /** `sound` gets the sliders, or null while the equalizer is off. */
  constructor(private kv: KeyValue, private sound: (gains: number[] | null) => void) {
    let text: string | null = null;
    try { text = kv.get(KEY); } catch { /* storage may be unavailable */ }
    const settings = parseSettings(text);
    this.view = { settings, quieter: settings.on ? quieter(settings.gains) : 0, beyond: false, open: false };
    this.saved = JSON.stringify(settings);
    if (settings.on) sound(settings.gains);
  }
  subscribe = (f: () => void) => { this.subs.add(f); return () => { this.subs.delete(f); }; };
  getView = () => this.view;

  /** `done` is false while a slider is being dragged (nothing is written then). */
  change = (what: Change, done = true) => {
    const was = this.view.settings, s = what(was);
    if (s !== was) {
      const heard = (x: EqualizerSettings) => (x.on ? x.gains : null), a = heard(was), b = heard(s);
      if (a !== b && !(a && b && same(a, b))) this.sound(b);
      this.set({ settings: s, quieter: b ? quieter(b) : 0 });
    }
    if (!done) return;
    const text = JSON.stringify(s);
    if (text === this.saved) return;
    try { this.kv.set(KEY, text); this.saved = text; } catch { /* storage may be unavailable: it is heard, but not kept */ }
  };
  setBeyond = (beyond: boolean) => { if (beyond !== this.view.beyond) this.set({ beyond }); };
  toggle = () => this.set({ open: !this.view.open });
  close = () => { if (this.view.open) this.set({ open: false }); };
  show = () => { if (!this.view.open) this.set({ open: true }); };

  private set(p: Partial<EqualizerView>) { this.view = { ...this.view, ...p }; this.subs.forEach((f) => f()); }
}

/** The line under the sliders; '' when there is nothing to say. */
export function noteOf(v: EqualizerView): string {
  if (!v.settings.on) return 'Музыка играет как есть.';
  if (v.beyond) return 'Этот трек играет как есть: он приходит в виде, который эквалайзер не берёт.';
  return v.quieter < 0.5 ? '' : `Громкость снижена на ${Math.floor(v.quieter + 0.5)} дБ, чтобы не хрипело.`;
}
/** "+4,5", "−3", "0". */
export function gainText(g: number): string {
  if (g === 0) return '0';
  const a = Math.abs(g);
  return (g > 0 ? '+' : '−') + (Number.isInteger(a) ? String(a) : a.toFixed(1).replace('.', ','));
}
export const bandText = (i: number) => (BANDS[i] >= 1000 ? `${BANDS[i] / 1000} кГц` : `${Math.floor(BANDS[i])} Гц`);
export const settingsLine = (v: EqualizerView) => `${v.settings.on ? `Сейчас: ${titleOf(v.settings)}. ` : ''}Десять ползунков, готовые наборы и свои. Открывается кнопкой у громкости или по Ctrl+Shift+E.`;

// ---- the board: where things are and what the hand does ----
/** Room above and below the outermost place of a handle. */
const EDGE = 14;
/** Ten columns an octave apart, 0 dB in the middle. */
export class BoardPlan {
  readonly column: number;
  constructor(readonly w: number, readonly h: number) { this.column = w / BANDS.length; }
  x = (band: number) => (band + 0.5) * this.column;
  y = (db: number) => this.h / 2 - (db / MOST) * (this.h / 2 - EDGE);
  gain = (y: number) => ((this.h / 2 - y) / Math.max(1, this.h / 2 - EDGE)) * MOST;
  /** The sound's real curve for these sliders, from 22 Hz to 20 kHz. It goes through every handle. */
  curve(gains: readonly number[], step = 5): [number, number][] {
    const at = curveOf(gains), n = Math.max(2, Math.floor(this.w / step));
    return Array.from({ length: n + 1 }, (_, i) => {
      const x = (i / n) * this.w, hz = Math.min(20000, BANDS[0] * 2 ** (x / this.column - 0.5));
      return [x, Math.min(this.h - 2, Math.max(2, this.y(at(hz))))];
    });
  }
}
/** What a pressed mouse does to one slider: it goes with the hand; taken by its handle it does not jump. Near 0 it holds on to 0. */
export function takeHand(band: number, y: number, gain: number, plan: BoardPlan) {
  const away = plan.y(gain) - y, off = Math.abs(away) <= 11 ? away : 0;
  return { band, value: (at: number) => { const v = plan.gain(at + off); return Math.abs(v) < 0.4 ? 0 : Math.min(MOST, Math.max(-MOST, v)); } };
}
export type Hand = ReturnType<typeof takeHand>;

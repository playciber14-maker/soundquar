// The big "Сейчас играет" screen (0.15.0, the plain looks): the cover fills the corner of the window, its right edge is cut by the
// sound. Sound and words are one tape that moves up past a needle; every line lies exactly at its second. This file is only
// geometry and time, without a page (Mac: NowPlaying/TapeLayout.swift; the numbers are the same).
import type { LyricLine } from '../lib/lyrics';

const clamp = (v: number, a: number, b: number) => Math.min(b, Math.max(a, v));

/** Where everything stands in a window of this size. */
export interface Plan {
  width: number; height: number; narrow: boolean;
  /** Side of the cover in the top left corner. */
  cover: number;
  /** The height at which the sound of this very moment is. */
  needle: number;
  /** Size of the letters of the words. */
  font: number;
  textX: number; textWidth: number;
  waveWidth: number;
  /** How far the loudest sound reaches from the cover where nobody sings. */
  wide: number;
}
/** The same beside words. */
export const THIN = 84;
export const FADE_TOP = 90, FADE_BOTTOM = 120;
export const STEP = 6, THICK = 4;

export function planOf(width: number, height: number): Plan {
  const narrow = width < 1000, cover = Math.round(Math.max(120, Math.min(width * 0.5, height - 190))), textX = cover + (narrow ? 104 : 112), waveWidth = Math.max(1, width - cover);
  return { width, height, narrow, cover, needle: Math.round(cover * 0.56), font: Math.round(clamp(width * 0.0212, 21, 31)), textX, textWidth: Math.max(120, width - textX - (narrow ? 44 : 64)), waveWidth, wide: waveWidth * 0.76 };
}

// ---- time ---------------------------------------------------------------------------------------------------------------
/** The second of the track that sounds now. The player tells it a few times a second; between two reports the tape goes on by
 *  itself, and a report that is a little off is taken in slowly, so nothing trembles. All times in seconds. */
export class TapeClock {
  /** More than this is a jump (a seek), not a late report. */
  static readonly JUMP = 0.25;
  /** Without news for so long the sound hangs, and the tape stops. */
  static readonly PATIENCE = 0.9;
  /** Right after a seek or a new track it may still be loading: only so far ahead until the first news. */
  static readonly START = 0.35;
  playing = false;
  private position = 0; private at = 0; private lag = 0; private fresh = true;
  private held: { t: number; until: number } | null = null;

  value(now: number): number {
    if (this.held && now < this.held.until) return this.held.t;
    const d = Math.max(0, now - this.at);
    return this.position + (this.playing ? Math.min(d, this.fresh ? TapeClock.START : TapeClock.PATIENCE) : 0) - this.lag * Math.exp(-d / 0.35);
  }
  /** true: it was a jump. */
  report(p: number, playing: boolean, now: number): boolean {
    const h = this.held;
    if (h) {
      if (now < h.until && Math.abs(p - h.t) > 1.2) { this.playing = playing; return false; }             // a report from before the seek
      this.held = null;
      this.set(p, now, playing, 0, true);
      return Math.abs(p - h.t) > TapeClock.JUMP;
    }
    const off = p - this.value(now), jumped = Math.abs(off) > TapeClock.JUMP;
    this.set(p, now, playing, jumped ? 0 : off, jumped);
    return jumped;
  }
  /** The person chose this second: shown at once, the player follows. */
  hold(t: number, now: number) { this.held = { t, until: now + 1.5 }; }
  restart(p: number, playing: boolean, now: number) { this.held = null; this.set(p, now, playing, 0, true); }
  private set(p: number, at: number, playing: boolean, lag: number, fresh: boolean) { this.position = p; this.at = at; this.playing = playing; this.lag = lag; this.fresh = fresh; }
}

// ---- seconds and places on the tape --------------------------------------------------------------------------------------
/** Straight between two lines; where the lines come faster than they are tall, the tape is stretched there, so that they never lie
 *  on each other and still every one is at its second. */
export class TapeMap {
  static readonly PACE = 30;
  static readonly plain = new TapeMap([0], [0], TapeMap.PACE);
  /** `pace`: points a second before, after and where nothing else is asked for. */
  private constructor(readonly t: number[], readonly y: number[], readonly pace: number) {}

  /** `rows`: the second and the height of every line, in order. */
  static of(rows: { t: number; height: number }[], air = 10): TapeMap {
    const need: number[] = [];
    for (let i = 1; i < rows.length; i++) if (rows[i].t > rows[i - 1].t) need.push((rows[i - 1].height + air) / (rows[i].t - rows[i - 1].t));
    need.sort((a, b) => a - b);
    const pace = need.length ? clamp(need[Math.min(need.length - 1, Math.floor(need.length * 0.85))], 24, 56) : 24, t = [0], y = [0];
    rows.forEach((r, i) => {
      const from = t[t.length - 1];
      if (r.t <= from + 1e-6) return;
      const straight = (r.t - from) * pace;
      t.push(r.t); y.push(y[y.length - 1] + (i > 0 ? Math.max(straight, rows[i - 1].height + air) : straight));
    });
    return new TapeMap(t, y, pace);
  }
  /** Between the plain tape (0) and this one (1). */
  eased(u: number): TapeMap {
    if (u >= 1) return this;
    return new TapeMap(this.t, this.y.map((y, i) => this.t[i] * TapeMap.PACE + (y - this.t[i] * TapeMap.PACE) * u), TapeMap.PACE + (this.pace - TapeMap.PACE) * u);
  }
  yAt(s: number): number { return along(s, this.t, this.y, this.pace); }
  tAt(p: number): number { return along(p, this.y, this.t, 1 / this.pace); }
}
/** The last place of `a` that is not more than `v`, -1 before the first. */
function slot(v: number, a: number[]): number {
  let lo = 0, hi = a.length;
  while (lo < hi) { const m = (lo + hi) >> 1; if (a[m] <= v) lo = m + 1; else hi = m; }
  return lo - 1;
}
function along(v: number, from: number[], to: number[], slope: number): number {
  const i = slot(v, from);
  if (i < 0) return v * slope;
  if (i === from.length - 1) return to[i] + (v - from[i]) * slope;
  return to[i] + ((v - from[i]) / (from[i + 1] - from[i])) * (to[i + 1] - to[i]);
}

// ---- words set in the letters and the width of the window ----------------------------------------------------------------
export interface TapeLine { t: number; until?: number; rows: string[]; width: number; height: number; text: string }
export const ROW_HEIGHT = 1.34;
const MOST_ROWS = 12;
/** Pieces a row may end after: a word with its space, or one sign of a script without spaces (with the point that follows it). */
const PIECES = /[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\u30FC][\p{P}\u3000-\u3002]*|[^\s\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\u30FC]+\s*|\s+/gu;

/** Rows about as long as each other: the narrowest width that takes no more rows. `measure`: how wide a text is. */
export function rowsOf(text: string, width: number, measure: (s: string) => number): string[] {
  const pieces: { s: string; full: number; bare: number }[] = [];
  const put = (s: string) => pieces.push({ s, full: measure(s), bare: measure(s.trimEnd()) });
  for (const [p] of text.trim().matchAll(PIECES)) {
    if (measure(p.trimEnd()) <= width) { put(p); continue; }
    let part = '';                                                                    // longer than the row: cut where it fits
    for (const c of p) { if (part && measure(part + c) > width) { put(part); part = c; } else part += c; }
    if (part) put(part);
  }
  const cut = (w: number): string[] => {
    const out: string[] = [];
    let row = '', used = 0;
    for (const p of pieces) {
      if (row && used + p.bare > w) { out.push(row.trimEnd()); row = ''; used = 0; if (out.length === MOST_ROWS) return out; }
      row += p.s; used += p.full;
    }
    if (row) out.push(row.trimEnd());
    return out;
  };
  let best = cut(width);
  if (best.length > 1 && best.length < MOST_ROWS) {
    let lo = (width / best.length) * 0.8, hi = width;
    while (hi - lo > 4) { const m = (lo + hi) / 2, c = cut(m); if (c.length <= best.length) { hi = m; best = c; } else lo = m; }
  }
  return best;
}

const smooth = (u: number) => { const v = clamp(u, 0, 1); return v * v * (3 - 2 * v); };

export class TapeWords {
  readonly lines: TapeLine[];
  readonly map: TapeMap;
  /** Seconds where nobody sings for a while: there the sound takes the place of the words. */
  readonly gaps: { from: number; to: number }[] = [];
  /** The middle of the first row of a line is at its second. */
  readonly above: number;

  constructor(list: LyricLine[], readonly font: number, readonly width: number, duration: number, measure: (s: string) => number) {
    this.above = font * 0.67;
    this.lines = list.map((l) => {
      const rows = l.text.split('\n').flatMap((r) => rowsOf(r, width, measure)), w = Math.max(0, ...rows.map(measure));
      return { t: l.t, until: l.until, rows, width: Math.min(width, Math.ceil(w) + 2), height: Math.round(Math.max(1, rows.length) * font * ROW_HEIGHT), text: l.text };
    });
    this.map = TapeMap.of(this.lines);
    let from = -9;
    for (const l of this.lines) {
      const y = this.map.yAt(l.t), to = this.map.tAt(y - this.above - 14);
      if (to - Math.max(0, from) > 5.5) this.gaps.push({ from, to });
      from = this.map.tAt(y + l.height - this.above + 12);
    }
    if (duration - Math.max(0, from) > 5.5) this.gaps.push({ from, to: duration + 9 });
  }
  /** The line sung at a second, -1 before the first one. */
  lineAt(s: number): number {
    let lo = 0, hi = this.lines.length;
    while (lo < hi) { const m = (lo + hi) >> 1; if (this.lines[m].t <= s) lo = m + 1; else hi = m; }
    return lo - 1;
  }
  /** 0 beside words, 1 in the middle of a gap. */
  empty(s: number): number {
    for (const g of this.gaps) if (s > g.from && s < g.to) return smooth((s - g.from) / 1.7) * smooth((g.to - s) / 1.7);
    return 0;
  }
  /** Top of a line on the tape. */
  top(i: number, map: TapeMap): number { return map.yAt(this.lines[i].t) - this.above; }
}

/** Loudness at a second, 0...1. `samples` null: on its way, empty: there is no picture of the sound, then an even one. */
export function loudness(samples: number[] | null, duration: number, s: number): number {
  if (!samples || !(duration > 0) || s < 0 || s > duration) return 0;
  if (!samples.length) return 0.14;
  const x = (s / duration) * (samples.length - 1), i = Math.floor(x), j = Math.min(samples.length - 1, i + 1), k = x - i;
  return samples[i] * (1 - k) + samples[j] * k;
}

/** The way a change of track rolls: slow, fast, slow. */
export const rollEase = (u: number) => { const v = clamp(u, 0, 1); return v < 0.5 ? 8 * v ** 4 : 1 - (-2 * v + 2) ** 4 / 2; };

// ---- how often a picture is drawn -----------------------------------------------------------------------------------------
/** Pictures a second: 60 (a faster display shows every second or third of its own, evenly), 30 with the calm effects. A computer
 *  that cannot keep up draws fewer: 30, then 15, until the screen is opened anew. */
export class FramePace {
  private last = 0; private slow = 0; private seen = 0; private lost = 0;
  constructor(public calm = false) {}
  /** The least time between two pictures, ms. */
  get least(): number { return [this.calm ? 26 : 9.5, 26, 60][this.slow]; }
  get level(): number { return this.slow; }
  /** A frame of the display at `now` (ms): draw? */
  take(now: number): boolean {
    const d = now - this.last;
    if (this.last && d >= 0 && d < this.least) return false;
    this.last = now;
    if (d > 1000) { this.seen = this.lost = 0; return true; }                  // it stood still meanwhile
    // of the last pictures: how many came much too late?
    this.seen++;
    if (d > [this.calm ? 48 : 27, 48, 1e9][this.slow]) this.lost++;
    if (this.seen >= 90) { if (this.lost > 45 && this.slow < 2) this.slow++; this.seen = this.lost = 0; }
    return true;
  }
  /** Nothing moves: the next picture does not count as late. */
  rest() { this.last = 0; }
}

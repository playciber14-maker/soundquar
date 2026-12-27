// The cover, the sound and the words of the big screen, moved together by one clock (Mac: NowPlaying/TapeView.swift). One canvas
// is drawn anew for every picture; the covers and the line under them are the page's own boxes that only move. The buttons are
// React's (NowView.tsx).
import type { LyricLine } from '../lib/lyrics';
import { formatTime } from '../lib/player';
import { painted, standIn } from '../ui/flow/pictures';
import { css, mix, type RGB } from './colour';
import { FADE_BOTTOM, FADE_TOP, FramePace, ROW_HEIGHT, STEP, THICK, THIN, TapeClock, TapeMap, TapeWords, loudness, planOf, rollEase, type Plan } from './layout';
import type { NowSong, Paper } from './song';

type Tone = [r: number, g: number, b: number, a: number];
const tone = (c: RGB, a = 1): Tone => [c[0], c[1], c[2], a];
const clamp = (v: number, a: number, b: number) => Math.min(b, Math.max(a, v));

/** One track on the tape. */
class Face {
  words: TapeWords | null = null;
  /** 0: only sound, 1: every line is in its place. */
  zoom = 0;
  /** How much of the words is wanted, 0...1 (the queue may stand in their place). A track that leaves takes its words with it. */
  ink = 1;
  map = TapeMap.plain;
  /** A line as a picture in its present colour: drawn once, then only moved (letters drawn anew at every height would tremble). */
  letters = new Map<number, { c: HTMLCanvasElement; key: string }>();
  tones = new Map<number, Tone>();
  pattern: { of: HTMLCanvasElement; p: CanvasPattern } | null = null;
  constructor(readonly song: NowSong) {}
  /** The lines come when the sound has made room for them. */
  get seen() { return this.ink * Math.max(0, (this.zoom - 0.35) / 0.65); }
  settle() { this.map = this.words ? this.words.map.eased(this.zoom) : TapeMap.plain; }
  loud(s: number) { return loudness(this.song.samples, this.song.duration, s); }
  empty(s: number) { return this.words ? 1 - this.zoom * (1 - this.words.empty(s)) : 1; }
}
interface Change { old: Face; oldY: number; back: HTMLCanvasElement; dir: number; from: number; at: number; p: number }

export interface TapeHooks {
  /** The second in the numbers under the cover. */
  second(s: number): void;
  /** The person chose a second. */
  seek(s: number): void;
  /** Another line is sung (for screen readers). */
  sung(text: string): void;
  /** The lines of a track, when they are known. */
  words(song: NowSong): LyricLine[] | null;
}

export const ROLL = 0.72, PATIENCE = 0.6, OPEN = 0.46, CLOSE = 0.34;
const SETTLE = 'cubic-bezier(.22, .8, .2, 1)', LEAVE = 'cubic-bezier(.4, 0, .2, 1)';

export class TapeView {
  readonly el = document.createElement('div');
  private ground = document.createElement('div'); private art = document.createElement('div'); private canvas = document.createElement('canvas');
  private rail = document.createElement('div'); private fill = document.createElement('div'); private tip = document.createElement('div');
  private front = document.createElement('canvas');
  private g = this.canvas.getContext('2d');
  plan: Plan = planOf(1180, 748);
  face: Face | null = null;
  readonly clock = new TapeClock();
  /** Points the view is away from the sound: what is left of a jump, and a look ahead with the wheel. */
  slip = 0; peek = 0; private peekUntil = 0;
  /** How far the sound may reach out, 0...1. */
  private wide = 1; private beat = 0; private needle = 1;
  /** The place of the tape in the hand. */
  private drag: { y: number; from: number; moved: boolean; line: number } | null = null;
  private held: number | null = null; private scrub: number | null = null;
  private railHover = false; private hover = -1; private sungLine = -2;
  private change: Change | null = null;
  private waiting: { song: NowSong; dir: number; since: number; y: number } | null = null;
  private last = 0; private shownAt = 0; private second = -1;
  private raf = 0; private timer: ReturnType<typeof setTimeout> | undefined;
  private asleep = false; private aside_ = false; private wordsOn = false;
  /** "Выкл." and "Уменьшить движение": everything changes at once. */
  private still = false; private calm = false;
  private pace = new FramePace();
  private lines: LyricLine[] | null = null;
  private offSong: () => void = () => undefined; private offNext: () => void = () => undefined;
  private sizes: ResizeObserver | null = null; private shape = '';
  /** Pictures drawn so far (checks). */
  drawn = 0;

  constructor(private paper: Paper, private on: TapeHooks, private reported: () => { position: number; playing: boolean }, private time: () => number = () => performance.now() / 1000) {
    const box = (e: HTMLElement, more: Partial<CSSStyleDeclaration>) => { Object.assign(e.style, { position: 'absolute', left: '0', top: '0' }, more); return e; };
    box(this.el, { inset: '0', overflow: 'hidden', touchAction: 'none' });
    this.el.append(
      box(this.ground, { inset: '0' }),
      box(this.canvas, { transformOrigin: '0 50%', pointerEvents: 'none' }),
      box(this.art, { overflow: 'hidden', transformOrigin: '0 0', pointerEvents: 'none' }),
      box(this.rail, { pointerEvents: 'none' }), box(this.fill, { pointerEvents: 'none' }),
      box(this.tip, { pointerEvents: 'none', opacity: '0', width: '56px', height: '24px', lineHeight: '24px', borderRadius: '5px', textAlign: 'center', fontSize: '13px', fontVariantNumeric: 'tabular-nums' }),
    );
    box(this.front, { width: '100%', height: '100%' });
    this.art.append(this.front);
    this.el.dataset.tape = '';
    this.colours();
    if (typeof ResizeObserver === 'function') { this.sizes = new ResizeObserver(() => this.measure()); this.sizes.observe(this.el); }
    const e = this.el;
    e.addEventListener('pointerdown', (x) => { if (x.button === 0) { this.press(...this.at(x)); if (this.drag || this.scrub !== null) { x.preventDefault(); try { e.setPointerCapture(x.pointerId); } catch { /* a pretend pointer */ } } } });
    e.addEventListener('pointermove', (x) => { if (this.drag || this.scrub !== null) this.pull(...this.at(x)); else this.over(...this.at(x)); });
    e.addEventListener('pointerup', (x) => this.release(...this.at(x)));
    e.addEventListener('pointercancel', () => { this.drag = null; this.held = null; this.scrub = null; this.leave(); this.wake(); });
    e.addEventListener('pointerleave', () => { if (!this.drag && this.scrub === null) this.leave(); });
    e.addEventListener('wheel', (x) => { x.preventDefault(); if (this.zone(...this.at(x)) === 'tape') this.look(x.deltaMode === 1 ? x.deltaY * 32 : x.deltaMode === 2 ? x.deltaY * this.plan.height : x.deltaY); }, { passive: false });
  }
  dispose() { this.stopLoop(); this.sizes?.disconnect(); this.offSong(); this.offNext(); this.el.remove(); }

  // ---- how it looks ---------------------------------------------------------------------------------------------------
  private get accent(): RGB { return this.face?.song.look?.accent ?? this.paper.ink; }
  setPaper(p: Paper) { this.paper = p; if (this.face) { this.face.letters.clear(); this.face.tones.clear(); this.face.pattern = null; } this.colours(); this.wake(); }
  private colours() {
    const p = this.paper;
    this.ground.style.background = css(p.ground); this.art.style.background = css(p.surface);
    this.rail.style.background = 'var(--color-line)'; this.fill.style.background = css(this.accent);
    this.tip.style.background = css(p.ground); this.tip.style.color = css(p.ink);
  }
  setMotion(m: { still: boolean; calm: boolean }) {
    if (m.still === this.still && m.calm === this.calm) return;
    this.still = m.still; this.calm = m.calm; this.pace = new FramePace(m.calm);
    this.stopLoop(); this.wake();
  }
  /** Nobody can see it: the window is hidden, or the player card lies over it. Nothing is drawn then. */
  sleep(v: boolean) { if (v === this.asleep) return; this.asleep = v; if (v) this.stopLoop(); else { this.last = 0; this.slip = 0; this.wake(); } }
  /** What stands to the right of the sound besides it: the queue, the question about words, words without seconds. */
  set aside(v: boolean) { if (v !== this.aside_) { this.aside_ = v; this.wake(); } }
  get aside() { return this.aside_; }
  /** The lines are shown (the tab "Текст"). */
  set showsWords(v: boolean) { if (v !== this.wordsOn) { this.wordsOn = v; this.wake(); } }
  get showsWords() { return this.wordsOn; }

  // ---- the track ------------------------------------------------------------------------------------------------------
  /** `dir`: 1 the next one comes from below, -1 the one before from above, 0 at once. */
  show(song: NowSong, dir: number) {
    const now = this.time(), r = this.reported();
    if (!this.face || !dir || this.still || this.asleep) { this.put(song); this.wake(); return; }
    this.waiting = { song, dir, since: now, y: this.waiting?.y ?? this.viewY(now) };
    this.clock.restart(r.position, r.playing, now);
    this.free();
    this.offNext(); this.offNext = song.subscribe(() => this.wake());
    this.wake();
  }
  private free() { this.slip = this.peek = 0; this.drag = null; this.held = this.scrub = null; this.hover = -1; }
  /** Takes the place of what is shown without a movement. */
  private put(song: NowSong) {
    this.endChange(); this.waiting = null;
    const r = this.reported();
    this.clock.restart(r.position, r.playing, this.time());
    this.free();
    this.enter(song);
  }
  private enter(song: NowSong) {
    this.lines = null;
    this.face = new Face(song); this.face.ink = this.wordsOn ? 1 : 0;
    this.sungLine = -2;
    this.offNext(); this.offSong();
    let look = song.look;
    this.offSong = song.subscribe(() => { if (song.look !== look || song.failed) { look = song.look; this.cover(this.front, song); this.colours(); } this.wake(); });
    this.cover(this.front, song); this.colours();
    this.setWords(this.on.words(song), true);
  }
  /** The words came, or went. */
  wordsChanged() { if (this.face && !this.waiting) this.setWords(this.on.words(this.face.song), false); }
  /** The cover, or a note on the look's own colour, painted for the size it is shown at. */
  private cover(c: HTMLCanvasElement, song: NowSong) {
    const k = this.scale, n = Math.max(1, Math.round(this.plan.cover * k)), g = c.getContext('2d'), i = song.look?.image ?? song.quick;
    c.width = c.height = n;
    if (!g) return;
    if (i) { const w = i.naturalWidth || n, h = i.naturalHeight || n, z = n / Math.min(w, h); g.imageSmoothingQuality = 'high'; g.drawImage(i, (n - w * z) / 2, (n - h * z) / 2, w * z, h * z); }
    else { const s = css(this.paper.surface), z = this.plan.cover / 90; g.drawImage(standIn({ from: s, to: s, down: true, note: css(mix(this.paper.surface, this.paper.muted, 0.7)) }, n, n, k * z), 0, 0); }
  }
  /** The new track has its picture (or nobody waits any longer): the tape rolls. */
  private begin(w: NonNullable<TapeView['waiting']>) {
    const old = this.face;
    if (!old) { this.put(w.song); return; }
    this.waiting = null;
    const from = this.change ? (this.change.dir + this.change.from) * (1 - this.change.p) : 0;           // in the middle of a roll it goes on from there
    this.endChange();
    const back = this.front, next = document.createElement('canvas');
    next.style.cssText = back.style.cssText;
    this.front = next; this.art.append(next);
    this.change = { old, oldY: w.y, back, dir: w.dir, from, at: 0, p: 0 };
    this.needle = 0;
    this.enter(w.song);
  }
  private endChange() { if (!this.change) return; this.change.back.remove(); this.front.style.transform = ''; this.change = null; }

  /** The words of the track that is shown came, or went (null). `at once`: no room has to be made for them (they were known already). */
  private setWords(l: LyricLine[] | null, atOnce: boolean) {
    const f = this.face;
    if (!f || l === this.lines) return;
    this.lines = l; f.letters.clear(); f.tones.clear();
    f.words = l ? this.typeset(l, f.song.duration) : null;
    f.zoom = l && (atOnce || this.still) ? 1 : 0;
    f.settle(); this.sungLine = -2;
    this.wake();
  }
  private get lettering() { return `600 ${this.plan.font}px ${getComputedStyle(this.el).fontFamily || 'sans-serif'}`; }
  private typeset(l: LyricLine[], duration: number): TapeWords {
    const g = this.g, f = this.plan.font;
    if (g) { g.font = this.lettering; g.letterSpacing = `${(-0.01 * f).toFixed(2)}px`; }
    return new TapeWords(l, f, this.plan.textWidth, duration, (s) => (g ? g.measureText(s).width : [...s].length * f * 0.55));
  }

  // ---- time -----------------------------------------------------------------------------------------------------------
  report(p: number, playing: boolean) {
    const now = this.time(), before = this.viewY(now);
    if (this.clock.report(p, playing, now) && !this.waiting && this.held === null) this.slip = this.near(before - this.peek - (this.face?.map.yAt(this.clock.value(now)) ?? 0));
    this.wake();
  }
  /** The person chose a second (a line, a place on the tape or on the line under the cover, a key). */
  go(s: number) {
    const f = this.face;
    if (!f) return;
    const now = this.time(), before = this.viewY(now), t = clamp(s, 0, Math.max(0, f.song.duration - 0.2));
    this.clock.hold(t, now); this.held = null; this.peek = 0;
    this.slip = this.near(before - f.map.yAt(t));
    this.wake();
  }
  /** A long way back is not run through line by line. */
  private near(d: number) { return this.still || this.asleep ? 0 : clamp(d, -1.5 * this.plan.height, 1.5 * this.plan.height); }
  /** Which place of the tape is at the needle. */
  viewY(now: number): number {
    const f = this.face;
    if (!f) return 0;
    if (this.held !== null) return f.map.yAt(this.held);
    if (this.scrub !== null) return f.map.yAt(this.scrub * f.song.duration);
    return f.map.yAt(this.still ? this.shownAt : this.clock.value(now)) + this.slip + this.peek;
  }
  /** The second under the hand, or the one that sounds. */
  private moment(now: number): number { return this.held ?? (this.scrub !== null ? this.scrub * (this.face?.song.duration ?? 0) : this.clock.value(now)); }
  shown(now: number): number { return clamp(this.moment(now), 0, this.face?.song.duration ?? 0); }

  // ---- the loop -------------------------------------------------------------------------------------------------------
  private get scale() { return (typeof devicePixelRatio === 'number' && devicePixelRatio) || 1; }
  wake() {
    if (this.asleep || this.raf || this.timer !== undefined || !this.el.isConnected) return;
    if (this.still) this.timer = setTimeout(() => { this.timer = undefined; this.frame(); }, this.drawn && this.last ? 100 : 0);
    else this.raf = requestAnimationFrame((t) => { this.raf = 0; if (this.pace.take(t)) this.frame(); else this.wake(); });
  }
  private stopLoop() { if (this.raf) cancelAnimationFrame(this.raf); this.raf = 0; clearTimeout(this.timer); this.timer = undefined; this.last = 0; this.pace.rest(); }
  private frame() {
    if (this.asleep) return;
    const now = this.time(), moving = this.step(now);
    this.place(now); this.draw(now);
    this.drawn++;
    if (moving) this.wake(); else { this.last = 0; this.pace.rest(); }
  }

  /** One step of everything that moves. false: nothing will be different at the next one. */
  step(now: number): boolean {
    const dt = this.last > 0 ? clamp(now - this.last, 0, 0.1) : 1 / 60;
    this.last = now;
    if (!this.face) return false;
    const w = this.waiting;
    if (w && (w.song.look || w.song.failed || now - w.since > PATIENCE)) this.begin(w);
    const f = this.face, t = this.clock.value(now);
    let moving = this.clock.playing || !!this.waiting || !!this.drag || this.scrub !== null;
    const go = (v: number, to: number, tau: number) => { if (this.still || Math.abs(v - to) < 0.004) return to; moving = true; return v + (to - v) * (1 - Math.exp(-dt / tau)); };
    const c = this.change;
    if (c) {
      c.at += dt; moving = true;
      if (c.at >= ROLL || this.still) this.endChange(); else c.p = rollEase(c.at / ROLL);
    }
    if (this.aside_ || !f.words || f.zoom > 0.9) this.wide = go(this.wide, this.aside_ ? 0 : 1, 0.13);            // the words take the place first
    if (!this.waiting) f.ink = go(f.ink, this.wordsOn ? 1 : 0, 0.08);
    if (this.aside_ && this.change) this.change.old.ink = go(this.change.old.ink, 0, 0.08);
    this.needle = go(this.needle, this.change ? 0 : 1, 0.07);
    this.beat = go(this.beat, this.clock.playing && !this.calm && !this.still ? f.loud(t) : 0, 0.05);
    if (f.words && f.zoom < 1) { f.zoom = go(f.zoom, 1, 0.16); f.settle(); }                                      // the words have just come: what sounds now stays at the needle
    if (this.still) {
      // once a second, and at once when another line is sung
      const l = f.words?.lineAt(t) ?? -1;
      if (Math.abs(t - this.shownAt) >= 1 || l !== this.sungLine || !this.clock.playing) this.shownAt = t;
      this.slip = 0;
    } else {
      this.slip *= Math.exp(-dt / 0.09);
      if (Math.abs(this.slip) < 0.05) this.slip = 0; else moving = true;
    }
    if (this.peek !== 0) {
      moving = true;
      if (now > this.peekUntil && !this.drag) { this.peek *= Math.exp(-dt / 0.12); if (Math.abs(this.peek) < 0.5 || this.still) this.peek = 0; }
    }
    if (this.recolour(dt, now)) moving = true;
    const s = Math.floor(this.shown(now));
    if (s !== this.second) { this.second = s; this.on.second(s); }
    return moving;
  }

  /** Colours of the lines go over to what they should be. */
  private recolour(dt: number, now: number): boolean {
    if (this.waiting) return false;                                                // the old words stay as they were
    const f = this.face, w = f?.words;
    if (!f || !w) { this.sungLine = -1; return false; }
    const t = this.moment(now), k = w.lineAt(t);
    if (k !== this.sungLine) { this.sungLine = k; if (k >= 0) this.on.sung(w.lines[k].text); }
    const until = k >= 0 ? w.lines[k].until : undefined, over = until !== undefined && t > until;
    let moving = false;
    for (const i of this.visible(f, this.viewY(now), 0)) {
      const to = i === k && !over ? tone(this.accent) : i === this.hover ? tone(this.paper.ink) : tone(this.paper.muted, i <= k ? 0.74 : 1), was = f.tones.get(i) ?? to;
      const far = was.reduce((a, v, n) => a + (to[n] - v) ** 2, 0), q = 1 - Math.exp(-dt / 0.08);
      if (this.still || far < 0.0002) f.tones.set(i, to); else { f.tones.set(i, was.map((v, n) => v + (to[n] - v) * q) as Tone); moving = true; }
    }
    return moving;
  }

  // ---- drawing --------------------------------------------------------------------------------------------------------
  /** Lines that are in the window when the place `y` of the tape is at the needle, `off` points lower. */
  private visible(f: Face, y: number, off: number): number[] {
    const w = f.words, out: number[] = [];
    if (!w || !w.lines.length) return out;
    const from = y - this.plan.needle - off - 200, to = from + this.plan.height + 260;
    for (let i = Math.max(0, w.lineAt(f.map.tAt(from))); i < w.lines.length && w.top(i, f.map) < to; i++) out.push(i);
    return out;
  }
  /** How far a full sound goes at this second. */
  private reach(f: Face, s: number) { return THIN + (this.plan.wide - THIN) * f.empty(s) * this.wide; }

  private draw(now: number) {
    const g = this.g, f = this.face, p = this.plan;
    if (!g || !f) return;
    g.setTransform(this.scale, 0, 0, this.scale, 0, 0);
    g.clearRect(0, 0, p.waveWidth, p.height);
    const y = this.waiting?.y ?? this.viewY(now), c = this.change, far = p.height * 1.02;
    if (!c) { this.tape(g, f, y, 0); return; }
    // two tapes, each no longer than the window: they follow one another and never lie on each other
    for (const [of, at, off] of [[c.old, c.oldY, (c.from * (1 - c.p) - c.dir * c.p) * far], [f, y, (c.dir + c.from) * (1 - c.p) * far]] as const) {
      g.save(); g.beginPath(); g.rect(0, off, p.waveWidth, p.height); g.clip();
      this.tape(g, of, at, off);
      g.restore();
    }
  }
  private tape(g: CanvasRenderingContext2D, f: Face, y: number, off: number) {
    const p = this.plan, at = p.needle + off, end = f.map.yAt(f.song.duration), rolling = this.change !== null;
    if (off >= p.height || off <= -p.height) return;
    // the sound: under the needle's height it is to come, over it it is cut out of the turned-over cover
    const i0 = Math.max(0, Math.floor((y - at - 10) / STEP)), i1 = Math.min(Math.floor(Math.max(0, end) / STEP), Math.ceil((y - at + p.height + 10) / STEP));
    const played = this.fringe(g, f, off) ?? css(f === this.face ? this.accent : this.paper.ink), coming = css(this.paper.bar);
    let past = true; g.fillStyle = played;
    for (let i = i0; i <= i1; i++) {
      const place = i * STEP, top = place - y + at, s = f.map.tAt(place), near = Math.exp(-(((top - at) / 20) ** 2)), loud = f.loud(s);
      const l = Math.max(3, this.reach(f, s) * loud * (1 + near * 0.3 * this.beat));
      if (past && top + THICK > at) {
        if (top < at) g.fillRect(0, top, l, at - top);
        past = false; g.fillStyle = coming;
        const from = Math.max(top, at); g.fillRect(0, from, l, top + THICK - from);
      } else g.fillRect(0, top, l, THICK);
    }
    if (f === this.face && !rolling && this.needle > 0.01) {                       // the line from the cover to the words at this very moment
      g.globalAlpha = this.needle; g.fillStyle = css(this.paper.ink);
      g.fillRect(0, p.needle - 1, Math.round(this.reach(f, f.map.tAt(y)) + 14), 2);
      g.globalAlpha = 1;
    }
    const w = f.words, seen = f.seen;
    if (!w || seen <= 0.01) return;
    const list = this.visible(f, y, off), x = p.textX - p.cover, k = this.scale, row = p.font * ROW_HEIGHT;
    if (f.letters.size > list.length + 24) { const keep = new Set(list); for (const i of [...f.letters.keys()]) if (!keep.has(i)) f.letters.delete(i); }
    for (const i of list) {
      const line = w.lines[i], top = w.top(i, f.map) - y + at, a = f.tones.get(i) ?? tone(this.paper.muted), pic = this.letters(f, i, a);
      if (top > p.height || top + line.height < 0 || !pic.width) continue;
      // every row fades by itself at the top and the bottom of the window
      for (let r = 0; r < line.rows.length; r++) {
        const from = Math.round(r * row * k), h = Math.min(Math.round(row * k), pic.height - from), mid = top + (r + 0.5) * row;
        const fade = clamp(mid / FADE_TOP, 0, 1) * clamp((p.height - mid) / FADE_BOTTOM, 0, 1) * a[3] * seen;
        if (fade <= 0.004 || h <= 0) continue;
        g.globalAlpha = fade;
        g.drawImage(pic, 0, from, pic.width, h, x, top + from / k, pic.width / k, h / k);
      }
    }
    g.globalAlpha = 1;
  }
  /** The turned-over cover as a paint that stands where the cover's right edge is. */
  private fringe(g: CanvasRenderingContext2D, f: Face, off: number): CanvasPattern | null {
    const of = f.song.look?.fringe;
    if (!of) return null;
    if (f.pattern?.of !== of) { const p = g.createPattern(of, 'repeat'); f.pattern = p ? { of, p } : null; }
    const k = this.plan.cover / of.width;
    f.pattern?.p.setTransform(new DOMMatrix([k, 0, 0, k, 0, off]));
    return f.pattern?.p ?? null;
  }
  private letters(f: Face, i: number, a: Tone): HTMLCanvasElement {
    const key = css([a[0], a[1], a[2]]), old = f.letters.get(i);
    if (old?.key === key) return old.c;
    const line = f.words!.lines[i], k = this.scale, p = this.plan, row = p.font * ROW_HEIGHT;
    const paint = (g: CanvasRenderingContext2D) => {
      g.setTransform(k, 0, 0, k, 0, 0); g.font = this.lettering; g.letterSpacing = `${(-0.01 * p.font).toFixed(2)}px`; g.fillStyle = key; g.textBaseline = 'alphabetic';
      const m = g.measureText('Ag'), up = m.fontBoundingBoxAscent || p.font * 0.92, down = m.fontBoundingBoxDescent || p.font * 0.24;
      line.rows.forEach((r, n) => g.fillText(r, 0, n * row + (row - up - down) / 2 + up));
    };
    if (old) { const g = old.c.getContext('2d'); if (g) { g.setTransform(1, 0, 0, 1, 0, 0); g.clearRect(0, 0, old.c.width, old.c.height); paint(g); } old.key = key; return old.c; }
    const c = painted(Math.ceil(line.width * k), Math.ceil(line.height * k), paint);
    f.letters.set(i, { c, key });
    return c;
  }

  /** What is not part of the canvas: the covers and the line under them. */
  private place(now: number) {
    const p = this.plan, c = this.change;
    if (c) {
      c.back.style.transform = `translate3d(0, ${(p.cover * (c.from * (1 - c.p) - c.dir * c.p)).toFixed(2)}px, 0)`;
      this.front.style.transform = `translate3d(0, ${(p.cover * (c.dir + c.from) * (1 - c.p)).toFixed(2)}px, 0)`;
    }
    const f = clamp(this.shown(now) / Math.max(0.001, this.face?.song.duration ?? 1), 0, 1), h = this.railHover || this.scrub !== null ? 9 : 5, done = Math.round(p.cover * f * this.scale) / this.scale, shape = `${p.cover} ${h} ${done}`;
    if (shape === this.shape) return;                                              // a box that did not change costs nothing
    this.shape = shape;
    for (const [e, w] of [[this.rail, p.cover], [this.fill, done]] as const) { e.style.top = `${p.cover - (h - 5) / 2}px`; e.style.height = `${h}px`; e.style.width = `${w}px`; }
  }

  /** The window has another size (or the picture another sharpness). */
  measure() {
    const w = this.el.clientWidth, h = this.el.clientHeight, k = this.scale;
    if (w < 2 || h < 2) return;
    const was = this.plan, p = planOf(w, h), cw = Math.max(1, Math.round(p.waveWidth * k)), ch = Math.max(1, Math.round(p.height * k));
    if (p.width === was.width && p.height === was.height && this.canvas.width === cw && this.canvas.height === ch) return;
    this.endChange();
    this.plan = p;
    this.canvas.width = cw; this.canvas.height = ch;
    Object.assign(this.canvas.style, { left: `${p.cover}px`, width: `${p.waveWidth}px`, height: `${p.height}px` });
    this.art.style.width = this.art.style.height = `${p.cover}px`;
    const f = this.face;
    if (f) {
      f.letters.clear();
      if (f.words && this.lines) { f.words = this.typeset(this.lines, f.song.duration); f.settle(); }
      this.cover(this.front, f.song);
    }
    const now = this.time();
    if (f && !this.asleep) { this.step(now); this.place(now); this.draw(now); }                              // the picture keeps up with the edge of the window
    this.wake();
  }

  // ---- opening and closing ----------------------------------------------------------------------------------------------
  /** The small cover of the player bar (`from`, in this view) grows into the corner. */
  open(from: DOMRect | null) {
    if (this.still || !from || from.width < 1) return;
    const k = from.width / this.plan.cover, all = (e: Element, a: Keyframe[], ms: number, delay = 0) => e.animate(a, { duration: ms, delay, easing: SETTLE, fill: 'backwards' });
    all(this.art, [{ transform: `translate(${from.x}px, ${from.y}px) scale(${k})`, borderRadius: `${8 / k}px` }, { transform: 'none', borderRadius: '0' }], OPEN * 1000);
    all(this.ground, [{ opacity: 0 }, { opacity: 1 }], 220);
    all(this.canvas, [{ opacity: 0, transform: 'scaleX(.001)' }, { opacity: 1, transform: 'none' }], 420, 90);
    for (const e of [this.rail, this.fill]) all(e, [{ opacity: 0 }, { opacity: 1 }], 300, 260);
  }
  /** Back into the player bar. The view stays as it is at the end and is taken away then. */
  close(to: DOMRect | null) {
    const back = this.still || !to || to.width < 1 ? null : to;
    const all = (e: HTMLElement, a: Keyframe, ms: number, easing = 'linear') => {
      const s = getComputedStyle(e), from = { opacity: s.opacity, transform: s.transform, borderRadius: s.borderRadius };             // from where an opening was cut short
      e.getAnimations().forEach((x) => x.cancel());
      e.animate([Object.fromEntries(Object.keys(a).map((n) => [n, from[n as keyof typeof from]])), a], { duration: ms, easing, fill: 'forwards' });
    };
    for (const e of [this.canvas, this.rail, this.fill, this.tip]) all(e, { opacity: 0 }, 130);
    all(this.ground, { opacity: 0 }, back ? 300 : 180, LEAVE);
    if (!back) { all(this.art, { opacity: 0 }, 180); return; }
    const k = back.width / this.plan.cover;
    all(this.art, { transform: `translate(${back.x}px, ${back.y}px) scale(${k})`, borderRadius: `${8 / k}px` }, CLOSE * 1000, LEAVE);
  }

  // ---- the tape in the hand -----------------------------------------------------------------------------------------------
  private at(e: MouseEvent): [number, number] { const r = this.el.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; }
  private zone(x: number, y: number): 'rail' | 'tape' | 'none' { return x < this.plan.cover ? (Math.abs(y - this.plan.cover - 2) <= 9 ? 'rail' : 'none') : 'tape'; }
  /** The line under a point of the view, -1: none. */
  lineAt(x: number, y: number): number {
    const f = this.face, w = f?.words, p = this.plan;
    if (!f || !w || !this.wordsOn || this.change || this.waiting || x < p.textX - 6 || y <= 40 || y >= p.height - 40) return -1;
    const at = this.viewY(this.time()), place = at + y - p.needle;
    return this.visible(f, at, 0).find((i) => { const top = w.top(i, f.map); return place >= top && place <= top + w.lines[i].height && x <= p.textX + w.lines[i].width + 6; }) ?? -1;
  }
  press(x: number, y: number) {
    const f = this.face;
    if (!f || this.change || this.waiting || !(f.song.duration > 0)) return;
    const z = this.zone(x, y);
    if (z === 'rail') { this.scrub = clamp(x / this.plan.cover, 0, 1); this.showTip(x); }
    else if (z === 'tape') { this.drag = { y, from: this.viewY(this.time()), moved: false, line: this.lineAt(x, y) }; this.held = null; }
    this.wake();
  }
  pull(x: number, y: number) {
    const f = this.face, d = this.drag;
    if (!f) return;
    if (this.scrub !== null) { this.scrub = clamp(x / this.plan.cover, 0, 1); this.showTip(x); this.wake(); return; }
    if (!d || (!d.moved && Math.abs(y - d.y) < 4)) return;
    if (!d.moved) this.el.style.cursor = 'grabbing';
    d.moved = true;
    this.held = clamp(f.map.tAt(d.from - (y - d.y)), 0, Math.max(0, f.song.duration - 0.2));
    this.peek = this.slip = 0;
    this.wake();
  }
  release(x: number, y: number) {
    const f = this.face, d = this.drag;
    if (!f) return;
    if (this.scrub !== null) { const s = this.scrub; this.scrub = null; this.seek(s * f.song.duration); if (this.zone(x, y) !== 'rail') { this.railHover = false; this.hideTip(); } return; }
    if (!d) return;
    this.drag = null;
    if (d.moved && this.held !== null) { this.el.style.cursor = 'grab'; this.seek(this.held); return; }
    if (d.line >= 0 && f.words) { this.seek(f.words.lines[d.line].t); return; }
    this.seek(f.map.tAt(d.from + y - this.plan.needle));
  }
  private seek(t: number) { this.go(t); this.on.seek(this.clock.value(this.time())); }
  /** Looks ahead or back without moving the sound; comes back by itself. */
  look(d: number) {
    const f = this.face;
    if (!f || !d || this.drag || this.change) return;
    const y = f.map.yAt(this.clock.value(this.time()));
    this.peek = clamp(this.peek + d, -y, Math.max(0, f.map.yAt(f.song.duration) - y)); this.peekUntil = this.time() + 2.6;
    this.wake();
  }
  private over(x: number, y: number) {
    const z = this.zone(x, y), l = z === 'tape' ? this.lineAt(x, y) : -1;
    if (l !== this.hover) { this.hover = l; this.wake(); }
    this.el.style.cursor = z === 'none' ? '' : z === 'rail' || l >= 0 ? 'pointer' : 'grab';
    if ((z === 'rail') !== this.railHover) { this.railHover = z === 'rail'; this.wake(); if (!this.railHover) this.hideTip(); }
    if (z === 'rail') this.showTip(x);
  }
  private leave() { if (this.hover >= 0 || this.railHover) { this.hover = -1; this.railHover = false; this.hideTip(); this.wake(); } }
  private showTip(x: number) {
    const p = this.plan, f = clamp(x / p.cover, 0, 1);
    this.tip.textContent = formatTime(f * (this.face?.song.duration ?? 0));
    this.tip.style.transform = `translate(${clamp(f * p.cover - 28, 6, p.cover - 62).toFixed(1)}px, ${p.cover - 36}px)`;
    this.tip.style.opacity = '1';
  }
  private hideTip() { this.tip.style.opacity = '0'; }

  /** Checks. */
  get state() {
    const now = this.time();
    return { change: !!this.change, waiting: !!this.waiting, sung: this.sungLine, y: this.viewY(now), shown: this.shown(now), covers: this.art.childElementCount, awake: !!this.raf || this.timer !== undefined, drawn: this.drawn, slow: this.pace.level, zoom: this.face?.zoom ?? 0, key: this.face?.song.key ?? -1 };
  }
}

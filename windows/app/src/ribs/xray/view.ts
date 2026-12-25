// A piece of the light table on the page (Mac: XRayView.swift): draws its model while something moves and sleeps otherwise.
// Captions, clips, the red mark and the seek bar are ordinary elements that follow the same model.
import { flowProgress, type FlowSource } from '../../lib/flow';
import type { ClockState } from '../../lib/store';
import { displayPosition, formatTime } from '../../lib/player';
import { onWindowSeen, windowSeen } from '../../lib/seen';
import { hex } from '../../lib/design';
import { RIBS } from '../film';
import { line } from '../pencil';
import { covered, currentPainter, forget, hush, isSeen, load, onPainter, preparePainter, setSeen, wake } from './engine';
import { tableLayout, type TableLayout } from './layout';
import { XRayModel, heights, sweepFraction, type XRayMotion } from './model';
import { SCENE, clamp } from './pose';
import type { Stage } from './painter';

export type Kind = 'table' | 'strip' | 'record';
export interface Next { key: string; title: string; detail: string }
/** How deep the record is cut: louder places of the song leave brighter grooves. */
const grooves = (bars: number[]) => heights(bars, 96).map((v) => [0.04, 0.07, 0.11, 0.17][Math.min(3, Math.floor(v * 3.999))]);
export interface ClockSource extends Partial<FlowSource> { getClock(): ClockState; subscribeClock(cb: () => void): () => void }
/** What the page tells the view; every change wakes it. */
export interface ViewProps {
  clock: ClockSource; track: string; live: boolean; liked: boolean; duration: number; bars: number[];
  newYear: boolean; motion: XRayMotion; ground: number; next: Next[]; words: number;
  onSeek: (fraction: number) => void; onFilm: (key: string) => void;
}
const EMPTY: ViewProps = {
  clock: { getClock: () => ({ position: 0, at: 0, duration: 0, playing: false }), subscribeClock: () => () => undefined },
  track: '', live: true, liked: false, duration: 0, bars: [], newYear: false, motion: 'still', ground: RIBS.lamp, next: [], words: 0, onSeek: () => undefined, onFilm: () => undefined,
};
let watching = false;
function watchWindow() { if (watching) return; watching = true; setSeen(windowSeen()); onWindowSeen(() => setSeen(windowSeen())); }

const SVG = 'http://www.w3.org/2000/svg';
function drawing(w: number, h: number, d: string, color: number): SVGSVGElement {
  const s = document.createElementNS(SVG, 'svg'), p = document.createElementNS(SVG, 'path');
  s.setAttribute('viewBox', `0 0 ${w} ${h}`); s.setAttribute('aria-hidden', 'true'); p.setAttribute('d', d); p.setAttribute('fill', hex(color)); s.append(p);
  return s;
}
/** A star drawn with the grease pencil, 100 units wide: ten strokes around, three across. */
function star(bold: boolean): SVGSVGElement {
  const r = 40, c = 50, w = bold ? r * 0.26 : r * 0.184;
  const p = Array.from({ length: 10 }, (_, i): [number, number] => { const a = ((-90 + i * 36) * Math.PI) / 180, q = (i % 2 ? 0.46 : 1) * r * (1 + (((i * 7 + 3) % 5) - 2) * 0.02); return [c + q * Math.cos(a), c + q * Math.sin(a)]; });
  const l: [[number, number], [number, number], number][] = p.map((a, i) => [a, p[(i + 1) % 10], w]);
  if (!bold) for (const [a, b, x, y] of [[-0.42, 0.1, 0.12, -0.5], [-0.42, 0.44, 0.4, -0.24], [-0.02, 0.42, 0.44, 0.1]]) l.push([[c + a * r, c + b * r], [c + x * r, c + y * r], w * 0.8]);
  return drawing(100, 100, l.map(([a, b, z], i) => line(a, b, z, 0.6, i + 3)).join(''), RIBS.pencil);
}
const place = (e: HTMLElement | SVGElement, x: number, y: number) => { const t = `translate(${x.toFixed(1)}px,${y.toFixed(1)}px)`; if (e.style.transform !== t) e.style.transform = t; };
const size = (e: HTMLElement | SVGElement, w: number, h: number) => { const a = `${w.toFixed(1)}px`, b = `${h.toFixed(1)}px`; if (e.style.width !== a) e.style.width = a; if (e.style.height !== b) e.style.height = b; };
const show = (e: HTMLElement | SVGElement, o: number) => { const v = o >= 0.995 ? '1' : o.toFixed(2); if (e.style.opacity !== v) e.style.opacity = v; };
const write = (e: HTMLElement, s: string) => { if (e.textContent !== s) e.textContent = s; };

interface FilmMark { hit: HTMLButtonElement; title: HTMLElement; detail: HTMLElement; caption: HTMLElement; clip: HTMLElement }

export class XRayView {
  readonly model: XRayModel;
  private p: ViewProps = EMPTY;
  private readonly canvas = document.createElement('canvas');
  private readonly g: CanvasRenderingContext2D | null;
  private readonly over = document.createElement('div');
  private w = 0; private h = 0;
  private groove = new Float32Array(96).fill(0.08);
  private offs: (() => void)[] = []; private offClock: (() => void) | null = null;
  private last = 0; private awakeUntil = 0; private inView = true; private dead = false; private first = true;
  private dragging = false; private holdUntil = 0; private hint: number | null = null;
  private films = new Map<string, FilmMark>();
  private bar: HTMLElement | null = null; private mark: SVGSVGElement | null = null; private oldMark: SVGSVGElement | null = null; private topStar: SVGSVGElement | null = null;
  private time: HTMLElement | null = null; private full: HTMLElement | null = null; private hintText: HTMLElement | null = null;
  /** For checks: how many frames were drawn. */
  frames = 0;

  constructor(private readonly host: HTMLElement, readonly kind: Kind) {
    this.model = new XRayModel(kind !== 'strip', kind !== 'record');
    this.canvas.setAttribute('aria-hidden', 'true'); this.canvas.className = 'sq-xray-canvas'; this.over.className = 'sq-xray-over';
    host.append(this.canvas, this.over);
    this.g = this.canvas.getContext('2d', { alpha: false });
    if (kind !== 'record') this.makeBar();
    if (kind !== 'strip') { this.topStar = star(kind === 'record'); this.topStar.setAttribute('class', 'sq-xray-mark'); this.over.append(this.topStar); }
    const ro = new ResizeObserver(() => this.resize()); ro.observe(host);
    const io = new IntersectionObserver((e) => { this.inView = e[e.length - 1].isIntersecting; if (this.inView) this.poke(); }, { rootMargin: '40px' }); io.observe(host);
    this.offs.push(() => ro.disconnect(), () => io.disconnect(), onPainter(() => { this.tune(); this.poke(); }));
    watchWindow(); preparePainter(); this.resize();
  }
  destroy() { this.dead = true; hush(this); this.offs.forEach((f) => f()); this.offClock?.(); forget(this.model); this.canvas.remove(); this.over.remove(); }

  // ---- what is shown ----
  update(next: Partial<ViewProps>) {
    const old = this.p, p = { ...old, ...next }, m = this.model;
    this.p = p;
    if (p.motion !== old.motion || this.first) this.tune();
    m.newYear = p.newYear; m.liked = p.liked;
    if (p.clock !== old.clock) {
      this.offClock?.();
      this.waveId = p.clock.getFlow?.().wave?.id ?? 0;
      const a = p.clock.subscribeClock(() => this.takeClock(false)), b = p.clock.subscribeFlow?.(() => this.takeFlow());
      this.offClock = () => { a(); b?.(); };
    }
    if (p.track !== old.track) { if (old.track) m.newTrack(); this.holdUntil = 0; }
    if (p.bars !== old.bars) { m.setBars(p.bars); if (!m.sweep) this.groove = Float32Array.from(grooves(p.bars)); }
    if (p.next !== old.next) m.setFilms(p.next.map((n) => n.key));
    this.first = false;
    this.takeClock(p.live !== old.live || p.track !== old.track);
  }
  // Another track (0.14.0, lib/flow.ts): a beam goes over the picture as long as the two tracks are mixed; the bones change behind it.
  private waveId = 0; private swept = -1;
  /** Told before the clock and the page know the new track: the old one is still in the model. */
  private takeFlow() {
    const w = this.p.clock.getFlow?.().wave, m = this.model;
    if (w && w.id !== this.waveId) {
      this.waveId = w.id;
      this.endSweep();
      if (this.p.live && this.inView && isSeen() && !this.under() && currentPainter()) { this.follow(); m.beginSweep(); }
    }
    if (m.sweep) this.poke();
  }
  private stepSweep() {
    const s = this.model.sweep, f = this.p.clock.getFlow?.();
    if (!s || !f) return;
    const p = flowProgress(f, Date.now());
    if (p >= 1) { this.endSweep(); return; }
    this.model.sweepTo(p, p * (f.wave?.seconds ?? 0));
    // the new cut goes from the rim inwards
    const a = grooves(s.bars), b = grooves(this.p.bars), k = Math.floor(p * 96);
    for (let i = 0; i < 96; i++) this.groove[i] = i < k ? b[i] : a[i];
    this.swept = p;
  }
  private endSweep() {
    this.swept = -1;
    if (!this.model.sweep) return;
    this.model.sweepTo(1, 0);
    this.groove = Float32Array.from(grooves(this.p.bars));
  }
  private beam(g: CanvasRenderingContext2D, scale: number) {
    const p = this.swept, l = this.kind === 'table' ? this.plan() : null;
    if (p < 0) return;
    const from = l ? l.ox + 24 * l.u : 0, wide = l ? 1232 * l.u : this.w, half = (l ? 110 * l.u : this.kind === 'strip' ? this.h * 2.2 : this.w * 0.24) / 2, x = from + wide * p;
    const light = 0.9 * Math.min(1, 3 * Math.sin(Math.PI * p));
    g.save(); g.scale(scale, scale);
    const c = g.createLinearGradient(x - half, 0, x + half, 0);
    c.addColorStop(0, 'rgba(235,250,255,0)'); c.addColorStop(0.5, `rgba(235,250,255,${light})`); c.addColorStop(1, 'rgba(235,250,255,0)');
    g.fillStyle = c; g.fillRect(x - half, 0, half * 2, this.h);
    g.restore();
  }

  /** The wished motion, less on a computer that does not keep up. */
  private tune() { const painter = currentPainter(); this.model.motion = (painter && !painter.alive) || load.level >= 2 ? 'still' : this.p.motion; }
  private position() { const c = this.p.clock.getClock(); return displayPosition(c.position, c.at, Date.now(), c.playing, c.duration); }
  private takeClock(force: boolean) {
    const c = this.p.clock.getClock(), m = this.model, live = this.p.live;
    m.setDuration(live && c.duration > 0 ? c.duration : this.p.duration); m.setPlaying(live && c.playing);
    this.follow(force); this.poke();
  }
  /** The model's place comes from the player's report; after a seek the new place stays until the player confirms it. */
  private follow(force = false) {
    if (this.dragging) return;
    const p = this.p.live ? this.position() : 0;
    if (force || performance.now() > this.holdUntil || Math.abs(p - this.model.t) < 2) this.model.report(p);
  }

  private plan(): TableLayout { return tableLayout(Math.max(1, this.w), this.p.newYear, this.p.words); }
  private stage(): Stage {
    const s: Stage = { w: this.w, h: this.h, unit: 1, ox: 0, oy: 0, record: null, films: false, spine: null, ground: this.p.ground };
    if (this.kind === 'table') {
      const l = this.plan();
      s.unit = l.u; s.ox = l.ox; s.record = { x: 52, y: 30, scale: 1 }; s.films = true; s.spine = { x: 24, y: l.spineY / l.u, w: 1232, h: 88, gain: 0.17, grain: 7, radius: 5 };
    } else if (this.kind === 'strip') s.spine = { x: 0, y: 0, w: this.w, h: this.h, gain: 0.21, grain: 4, radius: 1 };
    else { const d = Math.min(this.w, this.h); s.record = { x: (this.w - d) / 2, y: (this.h - d) / 2, scale: d / 480 }; }
    return s;
  }

  // ---- the loop ----
  /** Something changed: draw for a few seconds more. */
  poke() {
    if (this.dead || !this.g || this.w < 2 || this.h < 2 || !currentPainter()) return;
    this.awakeUntil = performance.now() + 4200;
    if (!this.inView || !isSeen() || this.under()) return;
    wake(this, (now) => this.beat(now));
  }
  /** Under the open card, and drawn at least once. */
  private under() { return this.frames > 2 && covered(this.host); }
  private beat(now: number): number {
    if (!this.inView || this.under()) { this.last = 0; return 0; }
    const m = this.model, c = this.p.clock.getClock(), playing = this.p.live && c.playing;
    if (m.motion === 'still') {
      this.endSweep();
      if (this.p.live && !this.dragging) this.follow();
      m.settle(m.now < 1 ? 2 : 0.4); this.draw();
      return playing ? 1 : 0;
    }
    this.stepSweep();
    m.step(this.last > 0 ? clamp((now - this.last) / 1000, 0.001, 0.05) : 1 / 60);
    if (playing) this.follow();
    this.last = now;
    this.draw();
    if (now > this.awakeUntil && !playing) { this.last = 0; return 0; }
    return load.rate(m.quick || this.dragging ? 60 : this.kind === 'table' ? 30 : 20);
  }
  private resize() {
    const w = this.host.clientWidth, h = this.host.clientHeight;
    if (w === this.w && h === this.h) { this.poke(); return; }
    this.w = w; this.h = h;
    if (this.kind === 'strip' && h > 4) this.model.fixedVertebrae = Math.min(120, Math.max(12, Math.floor(w / (h * 0.44))));
    if (!this.first && currentPainter() && this.inView && w > 1) this.draw();              // no empty edge while the window is being resized
    this.poke();
  }
  private draw() {
    const painter = currentPainter(), g = this.g;
    if (!painter || !g || this.w < 2 || this.h < 2) return;
    const scale = Math.min(2, window.devicePixelRatio || 1), W = Math.round(this.w * scale), H = Math.round(this.h * scale);
    if (this.canvas.width !== W || this.canvas.height !== H) { this.canvas.width = W; this.canvas.height = H; }
    painter.paint(this.model, this.stage(), scale, this.groove, g);
    this.beam(g, scale);
    this.frames++;
    this.placeMarks();
  }

  // ---- captions, clips, the red mark ----
  private text(cls: string) { const e = document.createElement('span'); e.className = `sq-xray-text ${cls}`; e.setAttribute('aria-hidden', 'true'); this.over.append(e); return e; }
  private placeMarks() {
    const m = this.model;
    if (this.kind === 'record') {
      const d = Math.min(this.w, this.h), k = d / 480, r = Math.max(6.5, 25 * k) * 2.5;
      if (this.topStar) { show(this.topStar, m.newYear ? 1 : 0); size(this.topStar, r, r); place(this.topStar, this.w / 2 - r / 2, this.h / 2 - d / 2 + 36 * k - r / 2); }
      return;
    }
    const has = m.duration > 0, s = m.sweep, came = s ? clamp((m.now - s.began) / 0.5) : 1;      // the new mark comes on the left, the old one goes out where it stood
    if (this.kind === 'strip') {
      if (this.mark) { show(this.mark, has ? came : 0); size(this.mark, 6.2, this.h + 6); place(this.mark, this.w * m.fraction - 3.1, -3); }
      if (this.oldMark) { show(this.oldMark, s ? 1 - came : 0); if (s) { size(this.oldMark, 6.2, this.h + 6); place(this.oldMark, this.w * sweepFraction(s) - 3.1, -3); } }
      this.say(); return;
    }
    const l = this.plan(), u = l.u, X = (x: number) => l.ox + x * u;
    if (this.topStar) { const r = 62.5 * u; show(this.topStar, m.newYear ? 1 : 0); size(this.topStar, r, r); place(this.topStar, X(292) - r / 2, 66 * u - r / 2); }
    const ids = new Set<string>();
    m.films.forEach((f, n) => {
      const id = `${f.key}·${f.scene}`, z = SCENE[f.scene], e = this.films.get(id) ?? this.makeFilm(id, f.key), t = this.p.next.find((q) => q.key === f.key);
      ids.add(id);
      if (t) { write(e.title, t.title); write(e.detail, t.detail); const a = `Включить ${t.title}, ${t.detail}`; if (e.hit.getAttribute('aria-label') !== a) e.hit.setAttribute('aria-label', a); }
      place(e.clip, X(f.x) + ((z.w - 26) / 2) * u, -1 + Math.min(0, f.y * 0.12) * u); size(e.clip, 26 * u, 20 * u); show(e.clip, f.op);
      place(e.hit, X(f.x), 0); size(e.hit, z.w * u, (z.h - 12) * u); show(e.hit, f.op);
      e.hit.disabled = f.gone;
      // the first caption starts right of the record, the others under their film
      const left = f.x < 516 ? 542 : f.x + 12, after = m.films.slice(n + 1).find((q) => !q.gone)?.tx ?? 1262;
      const wide = Math.max(70, (Math.min(after, f.tx + z.w + (f.scene === 'teeth' ? 0 : 24)) - (f.tx < 516 ? 542 : f.tx + 12) - 6) * u);
      place(e.caption, X(left) - X(f.x), (z.h - 2 + (f.scene === 'teeth' ? 4 : 0)) * u);
      const w = `${wide.toFixed(0)}px`; if (e.caption.style.width !== w) e.caption.style.width = w;
      const a = `${Math.max(13.5, 17 * u)}px`, b = `${Math.max(12.5, 15 * u)}px`;
      if (e.title.style.fontSize !== a) e.title.style.fontSize = a; if (e.detail.style.fontSize !== b) e.detail.style.fontSize = b;
    });
    for (const [id, e] of this.films) if (!ids.has(id)) { e.hit.remove(); e.clip.remove(); this.films.delete(id); }
    // the mark: a stroke of grease pencil, the time beside it
    const at = X(24 + m.fraction * 1232), top = l.spineY, big = Math.max(21, 30 * u), little = Math.max(13.5, 16 * u), right = X(1256);
    if (this.bar) { place(this.bar, X(24), top); size(this.bar, 1232 * u, 88 * u); }
    if (this.mark) { show(this.mark, has ? came : 0); size(this.mark, 12 * u, 118 * u); place(this.mark, at - 6 * u, top - 14 * u); }
    if (this.oldMark) { show(this.oldMark, s ? 1 - came : 0); if (s) { size(this.oldMark, 12 * u, 118 * u); place(this.oldMark, X(24 + sweepFraction(s) * 1232) - 6 * u, top - 14 * u); } }
    if (this.time && this.full && this.hintText) {
      const now = formatTime(m.t), end = formatTime(m.duration);
      write(this.time, now); write(this.full, end); this.time.style.fontSize = `${big}px`; this.full.style.fontSize = this.hintText.style.fontSize = `${little}px`;
      const tw = now.length * big * 0.44 + 4, fw = end.length * little * 0.5 + 4, left = at + 12 * u + tw > right;
      show(this.time, has ? came : 0); this.time.style.textAlign = left ? 'right' : 'left'; size(this.time, 120, big * 1.25); place(this.time, left ? at - 120 - 8 * u : at + 12 * u, top - big * 1.25 + 2);
      show(this.full, has && at < right - fw - 60 * u ? 1 : 0); size(this.full, 80, little * 1.2); place(this.full, right - 80, top - little * 1.2 - 3);
      const h = this.hint, hx = h === null ? 0 : X(24 + h * 1232), ok = h !== null && has && !this.dragging && Math.abs(h - m.fraction) * 1232 > 78 && hx + 30 < right - 44 * u;
      show(this.hintText, ok ? 1 : 0);
      if (ok) { write(this.hintText, formatTime(h * m.duration)); size(this.hintText, 80, little * 1.2); place(this.hintText, hx - 40, top - little * 1.2 - 3); }
    }
    this.say();
  }
  private said = '';
  private say() {
    const m = this.model, now = formatTime(m.t), key = `${now}/${Math.round(m.duration)}`;
    if (!this.bar || key === this.said) return;
    this.said = key;
    this.bar.setAttribute('aria-valuemax', String(Math.round(m.duration))); this.bar.setAttribute('aria-valuenow', String(Math.round(m.t))); this.bar.setAttribute('aria-valuetext', `${now} из ${formatTime(m.duration)}`);
  }

  private makeFilm(id: string, key: string): FilmMark {
    const el = <K extends keyof HTMLElementTagNameMap>(tag: K, cls: string) => { const e = document.createElement(tag); e.className = cls; return e; };
    const hit = el('button', 'sq-xray-film'), clip = el('i', 'sq-xray-clip'), caption = el('span', 'sq-xray-caption'), title = el('b', ''), detail = el('span', '');
    hit.type = 'button'; caption.append(title, detail); hit.append(caption);
    const over = (on: boolean) => { this.model.hoverFilm(on ? key : null); this.poke(); };
    hit.addEventListener('pointerenter', () => over(true)); hit.addEventListener('pointerleave', () => over(false));
    hit.addEventListener('focus', () => { if (hit.matches(':focus-visible')) over(true); }); hit.addEventListener('blur', () => over(false));
    hit.addEventListener('pointerdown', () => { this.model.pressFilm(key); this.poke(); });
    for (const n of ['pointerup', 'pointercancel']) hit.addEventListener(n, () => { this.model.pressFilm(null); this.poke(); });
    hit.addEventListener('click', () => this.p.onFilm(key));
    // in the order the films hang, so that the keyboard walks along them
    this.over.insertBefore(hit, this.bar); this.over.append(clip);
    const f: FilmMark = { hit, title, detail, caption, clip };
    this.films.set(id, f);
    return f;
  }

  // ---- seeking ----
  private makeBar() {
    const b = document.createElement('div');
    this.bar = b; b.className = this.kind === 'table' ? 'sq-xray-bar' : 'sq-xray-bar sq-xray-strip'; b.tabIndex = 0;
    b.setAttribute('role', 'slider'); b.setAttribute('aria-label', 'Перемотка'); b.setAttribute('aria-valuemin', '0');
    this.over.append(b);
    const mark = () => { const m = drawing(24, 236, line([12, 0], [12, 236], 10, 1.4, 5), RIBS.pencil); m.setAttribute('class', 'sq-xray-mark'); m.setAttribute('preserveAspectRatio', 'none'); this.over.append(m); return m; };
    this.oldMark = mark(); show(this.oldMark, 0);
    this.mark = mark();
    if (this.kind === 'table') { this.time = this.text('sq-xray-time'); this.full = this.text('sq-xray-full'); this.hintText = this.text('sq-xray-hint'); }
    const at = (e: PointerEvent) => { const r = b.getBoundingClientRect(); return clamp((e.clientX - r.left) / Math.max(1, r.width)); };
    const usable = () => this.p.live && this.model.duration > 0, m = this.model;
    b.addEventListener('pointerdown', (e) => {
      if (!usable() || e.button !== 0) return;
      try { b.setPointerCapture(e.pointerId); } catch { /* no capture: the bar still works */ }
      const f = at(e); this.dragging = true; this.hint = null; m.scrub(f); m.strike(f, -420); this.poke();
    });
    b.addEventListener('pointermove', (e) => {
      const f = at(e);
      if (this.dragging) m.scrub(f); else this.hint = f;
      m.hoverVertebra = m.duration > 0 ? Math.min(m.spine.n - 1, Math.floor(f * m.spine.n)) : -1; this.poke();
    });
    b.addEventListener('pointerleave', () => { this.hint = null; m.hoverVertebra = -1; this.poke(); });
    const end = (send: boolean) => { if (!this.dragging) return; this.dragging = false; if (send) this.seek(m.fraction); else this.follow(true); this.poke(); };
    b.addEventListener('pointerup', () => end(true)); b.addEventListener('pointercancel', () => end(false));
    b.addEventListener('keydown', (e) => {
      if (!usable() || (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft')) return;
      m.scrub((m.t + (e.key === 'ArrowRight' ? 5 : -5)) / m.duration); this.seek(m.fraction); this.poke();
    });
  }
  private seek(f: number) { this.holdUntil = performance.now() + 2000; this.p.onSeek(f); }
}

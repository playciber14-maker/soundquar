// The things on the light table of "На рёбрах" (Mac: Design/Ribs/RibsThings.swift): a track is a record cut out of an X-ray film,
// a playlist a paper envelope with a record in it, an album two films on one clip, an artist a chest X-ray with the picture for a head.
import { useEffect, useId, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore, type CSSProperties, type ReactNode, type RefObject } from 'react';
import { clockTime } from '../lib/models';
import { hex } from '../lib/design';
import * as I from '../ui/icons';
import { CUTS, baked, kindOf, pixelsOf, print, ready, record, type Baked } from './disc';
import { RIBS } from './film';
import { canWrite, handStyle, useHandFont, widthOf } from './hand';
import { FilmClip } from './ornaments';
export { FilmClip };
import { curve, ring, ringPoints, seeded, wax, type Pt } from './pencil';
import { have, haveUrl, develop, keyOf, kept, urlOf, type Look, type Name, type Tint } from './still';

const EASE = 'cubic-bezier(.23,1,.32,1)';

// ---- the window ----
const dprNow = () => (typeof window === 'undefined' ? 1 : Math.max(1, window.devicePixelRatio || 1));
const onDpr = (f: () => void) => { window.addEventListener('resize', f); return () => window.removeEventListener('resize', f); };
/** Pixels in a point; it changes when the window goes to another screen. */
export const useDpr = () => useSyncExternalStore(onDpr, dprNow, () => 1);

/** The width of an element, known before the first paint. */
export function useWidth<T extends HTMLElement>(): [RefObject<T | null>, number] {
  const ref = useRef<T>(null), [w, setW] = useState(0);
  useLayoutEffect(() => {
    const el = ref.current!, ro = new ResizeObserver(() => setW(el.clientWidth));
    setW(el.clientWidth); ro.observe(el);
    return () => ro.disconnect();
  }, []);
  return [ref, w];
}
let scrolledAt = -1e9;
if (typeof document !== 'undefined') document.addEventListener('scroll', () => { scrolledAt = performance.now(); }, { capture: true, passive: true });
const scrolling = () => performance.now() - scrolledAt < 160;

// ---- pictures ----
/** A picture made once by `make` and kept; until it is here, `wait` (or nothing). `at`: its width on the page, for a sharp copy. */
export function Developed({ id, make, at, wait, className = '', style }: { id: string; make: () => Promise<HTMLCanvasElement | null>; at: number; wait?: string; className?: string; style?: CSSProperties }) {
  const ref = useRef<HTMLCanvasElement>(null), dpr = useDpr();
  useLayoutEffect(() => {
    const e = ref.current!;
    let alive = true;
    const put = (c: HTMLCanvasElement) => {
      const w = Math.max(1, Math.min(c.width, Math.round(at * dpr)));
      e.width = w; e.height = Math.max(1, Math.round((c.height * w) / c.width));
      const x = e.getContext('2d');
      if (x) { x.imageSmoothingQuality = 'high'; x.drawImage(c, 0, 0, e.width, e.height); }
    };
    const here = have(id);
    if (here) put(here); else void make().then((c) => { if (alive && c) put(c); });
    return () => { alive = false; };
  }, [id, at, dpr]);                                                          // eslint-disable-line react-hooks/exhaustive-deps
  return <canvas ref={ref} aria-hidden className={`pointer-events-none block size-full ${className}`} style={{ background: wait, ...style }} />;
}
/** An X-ray on the page; the film is dark until it is developed. */
export function FilmPicture({ names, tint = 'film', look = 'film', at, className, style }: { names: Name[]; tint?: Tint; look?: Look; at: number; className?: string; style?: CSSProperties }) {
  return <Developed id={keyOf(names, tint, look)} make={() => develop(names, tint, look)} at={at} wait={look === 'film' ? hex(RIBS.film) : undefined} className={className} style={style} />;
}
/** The address of a picture made once. */
export function useUrl(key: string, make: () => Promise<HTMLCanvasElement | null>): string | null {
  const [url, setUrl] = useState<string | null>(() => haveUrl(key) ?? null);
  useEffect(() => { let alive = true; const h = haveUrl(key); if (h) setUrl(h); else void urlOf(key, make).then((u) => { if (alive) setUrl(u); }); return () => { alive = false; }; }, [key]);     // eslint-disable-line react-hooks/exhaustive-deps
  return url;
}

/** A film hanging on the rail: its shadow on the table and the clips that hold it (`clips`: their middles). */
export const HangingFilm = ({ w, h, radius = 5, clips = [], className = '', style, children }: { w: number; h: number; radius?: number; clips?: number[]; className?: string; style?: CSSProperties; children: ReactNode }) => (
  <div className={`relative ${className}`} style={{ width: w, height: h, ...style }}>
    <div className="sq-film-shadow absolute inset-0 overflow-hidden" style={{ borderRadius: radius }}>{children}</div>
    {clips.map((x) => <FilmClip key={x} style={{ left: x - 13, top: -7 }} />)}
  </div>
);

// ---- baked covers ----
/** A baked picture. `slow`: it develops from top to bottom when it comes late, but never while the page scrolls. */
function Plate({ b, shown = true, slow = false, inset = 0, onDone }: { b: Baked; shown?: boolean; slow?: boolean; inset?: number; onDone?: (e: HTMLCanvasElement, done: boolean) => void }) {
  const ref = useRef<HTMLCanvasElement>(null);
  useLayoutEffect(() => {
    const e = ref.current!;
    let alive = true;
    const put = (c: HTMLCanvasElement, late: boolean) => {
      e.width = c.width; e.height = c.height;
      e.getContext('2d')?.drawImage(c, 0, 0);
      e.classList.toggle('sq-develop', late && slow && !scrolling());
      onDone?.(e, true);
    };
    const here = ready(b);
    if (here) put(here, false);
    else { onDone?.(e, false); e.width = 1; void baked(b).then((c) => { if (alive && c) put(c, true); }); }
    return () => { alive = false; };
  }, [b.key]);                                                                // eslint-disable-line react-hooks/exhaustive-deps
  return <canvas ref={ref} aria-hidden className="sq-plate" style={{ inset, width: `calc(100% - ${inset * 2}px)`, height: `calc(100% - ${inset * 2}px)`, opacity: shown ? 1 : 0 }} />;
}
/** Once asked for, the colours stay: the pointer comes back often. */
function useOnce(on: boolean, key: string): boolean {
  const [k, setK] = useState(on ? key : '');
  if (on && k !== key) setK(key);
  return on || k === key;
}
const bareDone = (e: HTMLCanvasElement, done: boolean) => { const p = e.parentElement; if (p) { if (done) delete p.dataset.bare; else p.dataset.bare = ''; } };

/** A track's record. The cover is a negative; `lit` (under the pointer, or while it plays) gives it its own colours. */
export function FilmDisc({ url, seed = 0, size, lit = false, style }: { url: string | null; seed?: number; size: number; lit?: boolean; style?: CSSProperties }) {
  const kind = kindOf(size), px = pixelsOf(size, useDpr()), inset = -size * CUTS[kind].pad;
  const film = useMemo(() => record(url, seed, kind, px, false), [url, seed, kind, px]), colour = useMemo(() => (url ? record(url, seed, kind, px, true) : null), [url, seed, kind, px]);
  const wants = useOnce(lit, url ?? '');
  return (
    <span aria-hidden className="sq-disc" style={{ width: size, height: size, ...style }}>
      <Plate b={film} slow={kind !== 'small'} inset={inset} onDone={bareDone} />
      {colour && wants && <Plate b={colour} shown={lit} inset={inset} />}
    </span>
  );
}
/** The cover as a flat piece of film; in its own colours under the pointer. */
export function FilmPrint({ url, size, lit = false, className = '', style }: { url: string | null; size: number; lit?: boolean; className?: string; style?: CSSProperties }) {
  const px = Math.min(500, Math.ceil((size * useDpr()) / 48) * 48), wants = useOnce(lit, url ?? '');
  const film = useMemo(() => (url ? print(url, px, false) : null), [url, px]), colour = useMemo(() => (url ? print(url, px, true) : null), [url, px]);
  return (
    <span aria-hidden className={`relative block overflow-hidden ${className}`} style={{ width: size, height: size, background: hex(RIBS.film), ...style }}>
      {film && <Plate b={film} />}
      {colour && wants && <Plate b={colour} shown={lit} />}
    </span>
  );
}
/** "▶" in the middle of a record under the pointer. */
export const PlayMark = ({ size = 46, style, className = '' }: { size?: number; style?: CSSProperties; className?: string }) => (
  <span aria-hidden className={`grid place-items-center rounded-full ${className}`} style={{ width: size, height: size, background: hex(RIBS.lamp), color: hex(RIBS.ink), ...style }}><I.Play size={size * 0.42} fill className="translate-x-[4%]" /></span>
);

// ---- paper ----
const PAPER = 270, PAD = 22;
/** The envelope's paper for a thing 270 points wide, its shadow in the picture; shown smaller or larger it stays the same paper. */
function paper(w: number, h: number, notch: [number, number, number], lines: number[], inset: number): HTMLCanvasElement {
  const k = 2, c = document.createElement('canvas');
  c.width = (w + PAD * 2) * k; c.height = (h + PAD * 2) * k;
  const x = c.getContext('2d', { willReadFrequently: true })!, [from, to, deep] = notch, d = (to - from) * 0.18, m = (from + to) / 2;
  x.scale(k, k); x.translate(PAD, PAD);
  const p = new Path2D();
  p.moveTo(0, 0); p.lineTo(from, 0); p.bezierCurveTo(from + d * 0.7, deep * 0.72, m - d * 1.2, deep, m, deep); p.bezierCurveTo(m + d * 1.2, deep, to - d * 0.7, deep * 0.72, to, 0);
  p.lineTo(w, 0); p.lineTo(w, h); p.lineTo(0, h); p.closePath();
  x.save();
  x.shadowOffsetY = 6 * k; x.shadowBlur = 10 * k; x.shadowColor = 'rgba(16,32,46,.26)';
  x.fillStyle = hex(RIBS.kraft); x.fill(p);
  x.restore();
  x.strokeStyle = hex(RIBS.kraftEdge); x.lineWidth = 1.5;
  x.beginPath(); x.moveTo(0.75, 0); x.lineTo(0.75, h - 0.75); x.lineTo(w - 0.75, h - 0.75); x.lineTo(w - 0.75, 0); x.stroke();
  x.strokeStyle = 'rgba(16,32,46,.42)'; x.lineWidth = 1;
  for (const y of lines) { x.beginPath(); x.moveTo(inset, y); x.lineTo(w - inset, y); x.stroke(); }
  // the fibre of the paper
  const i = x.getImageData(0, 0, c.width, c.height), o = i.data, rnd = seeded(77);
  for (let q = 0; q < o.length; q += 4) { if (o[q + 3] !== 255) continue; const n = Math.floor(rnd() * 9) - 4; o[q] += n; o[q + 1] += n; o[q + 2] += n; }
  x.putImageData(i, 0, 0);
  return c;
}
/** A sheet of the envelope's paper of any size (the playlist's page has a bigger one). */
export function usePaper(w: number, h: number, notch: [number, number, number], lines: number[], inset: number): string | null {
  const key = `paper ${w} ${h}`;
  return useUrl(key, () => kept(key, async () => paper(w, h, notch, lines, inset)));
}
export const envelopeHeight = (s: number) => s * 0.98;
/** A playlist: a paper envelope from the X-ray archive with its record. Under the pointer the record comes up a little. */
export function PaperEnvelope({ title, left, right, art, seed, size: s, locked = false, lit = false }: { title: string; left: string; right: string; art: string | null; seed: number; size: number; locked?: boolean; lit?: boolean }) {
  const h = Math.round(s * 0.74), H = envelopeHeight(s), d = s * 0.86, top = H - h, line = h * 0.62, inset = s * 0.07, k = s / PAPER, bh = Math.round(PAPER * 0.74);
  const sheet = usePaper(PAPER, bh, [PAPER * 0.36, PAPER * 0.64, PAPER * 0.1], [bh * 0.62, bh * 0.84], PAPER * 0.07);
  return (
    <span className="relative block" style={{ width: s, height: H }}>
      <FilmDisc url={art} seed={seed} size={d} lit={lit} style={{ position: 'absolute', left: (s - d) / 2 + s * 0.04, top: 0, transform: `translateY(${lit ? -s * 0.06 : 0}px)`, transition: `transform .24s ${EASE}` }} />
      {sheet ? <img alt="" aria-hidden draggable={false} src={sheet} className="pointer-events-none absolute max-w-none" style={{ left: -PAD * k, top: top - PAD * k, width: (PAPER + PAD * 2) * k, height: h + PAD * 2 * k }} />
        : <span aria-hidden className="absolute inset-x-0 bottom-0" style={{ height: h, background: hex(RIBS.kraft) }} />}
      <HandText text={title || 'Без названия'} size={s * 0.155} width={s - inset * 2} color="#b8190f" className="absolute" style={{ left: inset, bottom: H - (top + line + s * 0.012) }} />
      <span className="absolute flex items-end gap-1.5" style={{ left: inset, width: s - inset * 2, top: top + h * 0.84 - 19, height: 18, fontSize: Math.min(14.5, s * 0.07), lineHeight: '18px', color: hex(RIBS.ink) }}>
        <span className="min-w-0 flex-1 truncate">{left}</span>
        {locked && <Lock />}
        <span className="shrink-0 whitespace-nowrap">{right}</span>
      </span>
    </span>
  );
}
const Lock = () => <svg role="img" aria-label="Закрытый плейлист" width="10" height="18" viewBox="0 0 10 18" className="shrink-0"><path d="M2.6 8.500V6.600a2.400 2.400 0 0 1 4.800 0v1.900" fill="none" stroke="currentColor" strokeWidth="1.500" /><rect x="1" y="8.300" width="8" height="6.200" rx="1.200" fill="currentColor" /></svg>;

// ---- films ----
/** An album: its cover and another film behind it, on one clip. */
export function AlbumFilms({ art, seed, size, lit = false }: { art: string | null; seed: number; size: number; lit?: boolean }) {
  const side = seed % 2 === 0 ? 1 : -1;
  return (
    <span className="relative block" style={{ width: size, height: size }}>
      <span className="absolute inset-0" style={{ transform: `rotate(${side * (lit ? 7 : 4)}deg)`, transition: `transform .24s ${EASE}` }}><FilmPicture names={[`b${(Math.abs(seed) + 2) % 6}` as Name]} at={size} /></span>
      <FilmPrint url={art} size={size} lit={lit} className="sq-film-shadow !absolute rounded-[2px]" />
      <FilmClip style={{ left: size / 2 - 13, top: -8 }} />
    </span>
  );
}
export const chestHeight = (s: number) => s * 1.2;
/** An artist: a chest X-ray, their picture for a head. */
export function ChestFilm({ art, size: s, lit = false }: { art: string | null; size: number; lit?: boolean }) {
  return (
    <span aria-hidden className="sq-film-shadow relative block overflow-hidden rounded-[4px]" style={{ width: s, height: chestHeight(s), background: hex(RIBS.film) }}>
      <span className="absolute bottom-0 left-0" style={{ width: s, height: (s * 150) / 160 }}><FilmPicture names={['chest']} at={s} /></span>
      <span className="absolute inset-x-0 top-0" style={{ height: s * 0.34, background: 'linear-gradient(#08111e 72%, rgba(8,17,30,0))' }} />
      <span className="absolute block overflow-hidden rounded-full" style={{ left: s * 0.29, top: s * 0.11, width: s * 0.42, height: s * 0.42 }}><FilmPrint url={art} size={s * 0.46} lit={lit} style={{ margin: -s * 0.02 }} /></span>
    </span>
  );
}
/** A long bone in a strip of film: how much of something there is. Its ends keep their shape at any length. */
export function BoneStrip({ width, height = 24, tint = 'film', style }: { width: number | string; height?: number; tint?: Tint; style?: CSSProperties }) {
  const url = useUrl(`strip ${tint}`, () => develop(['strip'], tint));
  return <span aria-hidden className="block shrink-0 rounded-[3px]" style={{ width, height, background: hex(RIBS.film), overflow: 'hidden', ...style }}>
    {url && <span className="block size-full" style={{ border: '0 solid transparent', borderImageSource: `url(${url})`, borderImageSlice: '0 82 fill', borderImageWidth: `0 ${height * 1.05}px` }} />}
  </span>;
}
/** Nothing found: a fish skeleton. */
export const FishFilm = ({ width = 380 }: { width?: number }) => <HangingFilm w={width} h={(width * 120) / 260} style={{ transform: 'rotate(-1.5deg)' }}><FilmPicture names={['fish']} at={width} /></HangingFilm>;

// ---- pencil ----
/** Words in the pencil's hand; letters it does not have go into the plain face. Wider than `width`: smaller, then cut. */
export function HandText({ text, size, width, color, className = '', style }: { text: string; size: number; width?: number; color?: string; className?: string; style?: CSSProperties }) {
  const ok = useHandFont();
  const k = useMemo(() => { if (!width) return 1; const w = (widthOf(text, canWrite(text)) + 0.02 * text.length) * size * (canWrite(text) ? 1 : 0.8); return Math.min(1, Math.max(0.55, width / Math.max(1, w))); }, [text, size, width, ok]);     // eslint-disable-line react-hooks/exhaustive-deps
  return <span title={k <= 0.56 ? text : undefined} className={`block overflow-hidden text-ellipsis whitespace-nowrap ${className}`} style={{ ...handStyle(text, size * k), lineHeight: 1.26, color: color ?? 'var(--color-ink)', maxWidth: width === undefined ? undefined : width + size * 0.4, padding: `0 ${size * 0.2}px`, margin: `0 ${-size * 0.2}px`, ...style }}>{text}</span>;
}

const drawn = { id: '', at: -1e9 };
/** A ring around its parent, drawn with one movement of the hand when another track starts to play. */
export function DrawnRing({ px, py, width = 2.6, seed = 11, id = '' }: { px: number; py: number; width?: number; seed?: number; id?: string }) {
  const ref = useRef<SVGSVGElement>(null), mask = useId(), [box, setBox] = useState<Pt | null>(null);
  const [fresh] = useState(() => { const now = performance.now(), f = !!id && (drawn.id !== id || now - drawn.at < 400); if (id && drawn.id !== id) { drawn.id = id; drawn.at = now; } return f; });
  useLayoutEffect(() => {
    const p = ref.current!.parentElement!, measure = () => setBox((b) => { const w = p.offsetWidth + px * 2, h = p.offsetHeight + py * 2; return b && b[0] === w && b[1] === h ? b : [w, h]; });
    const ro = new ResizeObserver(measure);
    measure(); ro.observe(p);
    return () => ro.disconnect();
  }, [px, py]);
  return (
    <svg ref={ref} aria-hidden width={box?.[0] ?? 0} height={box?.[1] ?? 0} className="pointer-events-none absolute overflow-visible" style={{ left: -px, top: -py }}>
      {box && <>
        {fresh && <mask id={mask} maskUnits="userSpaceOnUse" x={-20} y={-20} width={box[0] + 40} height={box[1] + 40}><path className="sq-ring-hand" pathLength={1} d={`M${ringPoints(box[0], box[1]).map((p) => p.map((v) => v.toFixed(1)).join(' ')).join('L')}`} fill="none" stroke="#fff" strokeWidth={width * 3.4} /></mask>}
        <path d={ring(box[0], box[1], width, seed)} fill="var(--color-accent)" mask={fresh ? `url(#${mask})` : undefined} />
      </>}
    </svg>
  );
}
export interface Leader { from: Pt; to: Pt; bend?: number; red?: boolean }
/** Lines from places on a film to the words about them, all in one drawing. */
export const Leaders = ({ lines, className = '' }: { lines: Leader[]; className?: string }) => (
  <svg aria-hidden className={`pointer-events-none absolute inset-0 size-full overflow-visible ${className}`}>
    {lines.map((l, i) => <g key={i} fill={l.red === false ? '#2f4450' : hex(RIBS.pencil)}><path d={curve(l.from, l.to, l.bend ?? 8, 2.2, i + 3)} /><circle cx={l.from[0]} cy={l.from[1]} r="3" /></g>)}
  </svg>
);
export const PencilTick = () => <svg aria-hidden width="20" height="20" className="shrink-0"><path d={wax([[1, 9], [3.4, 12.6], [6.4, 17.4], [10.6, 10.2], [17.8, 0.6]], 3.4, 9)} fill="#1a7048" /></svg>;

// ---- words on the table ----
/** A heading in the plain face with a count. */
export const FilmTitle = ({ title, count, size = 22, hint }: { title: string; count?: number; size?: number; hint?: string }) => (
  <h2 title={hint} className="flex items-baseline gap-2.5 leading-tight text-ink" style={{ fontSize: size }}><span className="font-semibold">{title}</span>{count !== undefined && <span className="tabular-nums text-ink-3" style={{ fontSize: size * 0.77 }}>{count}</span>}</h2>
);
export const SmallPrint = ({ children, className = '' }: { children: ReactNode; className?: string }) => <p className={`text-[14.5px] leading-[1.3] text-ink-3 ${className}`}>{children}</p>;
export const Words = ({ children, className = '' }: { children: ReactNode; className?: string }) => <p className={`text-[16px] leading-[1.3] text-ink-2 ${className}`}>{children}</p>;
export const Waiting = ({ children }: { children: ReactNode }) => <p role="status" className="flex items-center gap-2 text-[16px] text-ink-2"><span aria-hidden className="sq-wait" />{children}</p>;

/** "Синхронизировано", "Обновляю…", "Показаны данные от …" next to a green tick. */
export function RibsSync({ refreshing, shownFrom, error, onRetry }: { refreshing: boolean; shownFrom: number | null; error: string | null; onRetry?: () => void }) {
  if (refreshing) return <Waiting>Обновляю…</Waiting>;
  if (shownFrom === null && !error) return <span className="flex items-center gap-2 text-[16px] whitespace-nowrap text-ink"><PencilTick />Синхронизировано</span>;
  return (
    <span className="flex min-w-0 items-center gap-2 text-[16px] text-[#7d5200]" title={error ? `Не удалось обновить: ${error}` : undefined}>
      <I.History size={16} className="shrink-0" /><span className="truncate">Показаны данные от {shownFrom ? clockTime(shownFrom) : '—'}</span>
      {error && onRetry && <button type="button" onClick={onRetry} className="shrink-0 underline">Повторить</button>}
    </span>
  );
}
/** A genre written next to its bone, with its share. */
export function GenreLabel({ name, share, size = 29, width }: { name: string; share?: number; size?: number; width?: number }) {
  const per = share === undefined ? 0 : size * 1.75;
  return <span className="flex items-baseline" style={{ gap: size * 0.31 }}><HandText text={name} size={size} width={width === undefined ? undefined : width - per} />{share !== undefined && <HandText text={`${share}%`} size={size} color="var(--color-accent)" className="shrink-0" />}</span>;
}
/** "‹ Библиотека": the way back. */
export const RibsBack = ({ title, onClick }: { title: string; onClick: () => void }) => (
  <button type="button" onClick={onClick} className="sq-icon flex h-[38px] items-center gap-2 px-3 text-[17px] font-semibold whitespace-nowrap text-ink"><I.Back size={16} />{title}</button>
);
/** Two lines under a thing on the table: what it is and whose. 39 points high. */
export const Caption = ({ title, detail, red = false, id, width }: { title: string; detail: string; red?: boolean; id?: string; width: number }) => (
  <span className="block" style={{ width }}>
    <span className="flex"><span className="relative block min-w-0">
      {red && <DrawnRing px={14} py={6} width={2.2} seed={21} id={id} />}
      <span className={`relative block truncate text-[16.5px] leading-[20px] font-semibold ${red ? 'text-accent' : 'text-ink'}`}>{title || 'Без названия'}</span>
    </span></span>
    <span className="mt-px block truncate text-[15px] leading-[18px] text-ink-2">{detail}</span>
  </span>
);

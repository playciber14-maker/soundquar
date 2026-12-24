// Rows and shelves that draw only what is in sight (Mac: RibsShelfGrid in Pages/Ribs/RibsPage.swift, a lazy grid there).
import { useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react';
import { visibleRange } from '../lib/queueView';

/** The page's frame: never wider than this, 36 points free on both sides. */
export const MOST = 1368;
export const frame = (W: number) => { const w = Math.min(W, MOST); return { w, inner: Math.max(0, w - 72), side: (W - w) / 2 }; };

/** How many things of about `size` fit side by side and how wide each gets. */
export function fit(width: number, size: number, gap: number, most: number): { n: number; size: number } {
  const n = Math.max(1, Math.floor((width + gap) / (size + gap)));
  return { n, size: Math.min(most, Math.floor((width - gap * (n - 1)) / n)) };
}

export function scrollerOf(e: HTMLElement): HTMLElement {
  for (let p = e.parentElement; p; p = p.parentElement) if (/auto|scroll/.test(getComputedStyle(p).overflowY)) return p;
  return document.documentElement;
}
/** How high the part of the page is that is not under the player. */
export function useRoom(ref: RefObject<HTMLElement | null>): number {
  const [h, set] = useState(0);
  useLayoutEffect(() => {
    const s = scrollerOf(ref.current!), look = () => set(s.clientHeight - (parseFloat(getComputedStyle(s).paddingBottom) || 0)), ro = new ResizeObserver(look), mo = new MutationObserver(look);
    look(); ro.observe(s); mo.observe(s, { attributes: true, attributeFilter: ['style'] });
    return () => { ro.disconnect(); mo.disconnect(); };
  }, [ref]);
  return h;
}
/** Pieces of different heights: `tops[i]` is where piece `i` starts, the last number where all of them end. Which are between `from` and `to`. */
export function spanOf(tops: readonly number[], from: number, to: number, over = 0): { start: number; end: number } {
  const n = tops.length - 1;
  const first = (y: number) => { let a = 0, b = n; while (a < b) { const m = (a + b) >> 1; if (tops[m + 1] > y) b = m; else a = m + 1; } return a; };
  if (n <= 0 || to <= from) return { start: 0, end: Math.min(Math.max(0, n), over) };
  return { start: Math.max(0, first(from) - over), end: Math.min(n, (to > tops[0] ? first(to - 0.01) + 1 : 0) + over) };
}
type Range = { start: number; end: number };
/** Follows the scrolling of the page the element is on: `find` tells what is in sight from `top` on, `height` points of it. */
function useSight(count: number, find: (top: number, height: number) => Range, deps: unknown[]): [RefObject<HTMLDivElement | null>, Range] {
  const ref = useRef<HTMLDivElement>(null), [r, set] = useState({ start: 0, end: Math.min(count, 12) });
  useLayoutEffect(() => {
    const e = ref.current;
    if (!e) return undefined;
    const s = scrollerOf(e);
    const look = () => {
      const top = s.getBoundingClientRect().top - e.getBoundingClientRect().top, v = find(top, s.clientHeight);
      set((o) => (o.start === v.start && o.end === v.end ? o : v));
    };
    look();
    const ro = new ResizeObserver(look);
    ro.observe(s); ro.observe(e); s.addEventListener('scroll', look, { passive: true });
    return () => { ro.disconnect(); s.removeEventListener('scroll', look); };
  }, deps);                                                                   // eslint-disable-line react-hooks/exhaustive-deps
  return [ref, { start: Math.min(r.start, count), end: Math.min(r.end, count) }];
}
/** Which of `count` rows of one height are in sight. */
export const useRows = (count: number, row: number, over = 3) => useSight(count, (top, h) => visibleRange(top, h + Math.min(0, top), row, count, over), [count, row, over]);
/** The same for pieces of different heights (`spanOf`). */
export const useSpan = (tops: readonly number[], over = 3) => useSight(tops.length - 1, (top, h) => spanOf(tops, top, top + h, over), [tops, over]);

/** A heavy part of a page that is made only when one gets near it; until then it keeps its place. */
export function Later({ height, children }: { height: number; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null), [near, setNear] = useState(false);
  useLayoutEffect(() => {
    if (near) return undefined;
    const e = ref.current!, s = scrollerOf(e);
    const io = new IntersectionObserver((x) => { if (x.some((i) => i.isIntersecting)) setNear(true); }, { root: s, rootMargin: '500px 0px' });
    io.observe(e);
    return () => io.disconnect();
  }, [near]);
  return <div ref={ref} style={{ minHeight: height }}>{near ? children : null}</div>;
}

/** A long list of rows of one height. */
export function Rows<T>({ items, row, keyOf, children, over = 6, className = '' }: { items: T[]; row: number; keyOf: (t: T, i: number) => string | number; children: (t: T, i: number) => ReactNode; over?: number; className?: string }) {
  const [ref, { start, end }] = useRows(items.length, row, over);
  return (
    <div ref={ref} className={`relative ${className}`} style={{ height: items.length * row }}>
      {items.slice(start, end).map((t, k) => <div key={keyOf(t, start + k)} className="absolute inset-x-0" style={{ top: (start + k) * row, height: row }}>{children(t, start + k)}</div>)}
    </div>
  );
}
/** Things of one size in rows, drawn as they scroll into sight. */
export function ShelfGrid<T>({ items, width, size = 186, gap = 30, most = 200, down = 26, height, keyOf, children }: { items: T[]; width: number; size?: number; gap?: number; most?: number; down?: number; height: (s: number) => number; keyOf: (t: T) => string | number; children: (t: T, s: number) => ReactNode }) {
  const f = fit(width, size, gap, most), h = height(f.size), row = Math.ceil(h + down), n = Math.ceil(items.length / f.n);
  const [ref, { start, end }] = useRows(n, row, 1);
  return (
    <div ref={ref} className="relative" style={{ width, height: Math.max(0, n * row - down) }}>
      {items.slice(start * f.n, end * f.n).map((t, k) => { const i = start * f.n + k, c = i % f.n; return <div key={keyOf(t)} className="absolute" style={{ left: c * (f.size + gap), top: Math.floor(i / f.n) * row, width: f.size }}>{children(t, f.size)}</div>; })}
    </div>
  );
}

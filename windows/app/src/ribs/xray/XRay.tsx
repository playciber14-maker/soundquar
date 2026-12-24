import { useEffect, useLayoutEffect, useMemo, useRef, type CSSProperties } from 'react';
import { useDesign } from '../../ui/design';
import { useReduceMotion } from '../../ui/LiveBackdrop';
import { XRayView, type ClockSource, type Kind, type Next } from './view';
import type { XRayMotion } from './model';
import { RIBS } from '../film';

const NONE: Next[] = [];
/** A living X-ray: Home's light table, the spine as a seek bar, or the record alone. It follows the clock by itself. */
export function XRay({ kind, clock, track, bars, live = true, liked = false, duration = 0, next = NONE, words = 0, ground = RIBS.lamp, onSeek, onFilm, className = '', style, label }: {
  kind: Kind; clock: ClockSource; track: string; bars: number[]; live?: boolean; liked?: boolean; duration?: number; next?: Next[]; words?: number; ground?: number;
  onSeek?: (fraction: number) => void; onFilm?: (key: string) => void; className?: string; style?: CSSProperties; label?: string;
}) {
  const { effects, newYear } = useDesign();
  const reduce = useReduceMotion();
  const motion: XRayMotion = effects === 'off' || reduce ? 'still' : effects === 'calm' ? 'calm' : 'full';
  const host = useRef<HTMLDivElement>(null), view = useRef<XRayView | null>(null);
  // the handlers may change on every redraw of the page: the view always calls the latest
  const calls = useRef({ onSeek, onFilm });
  calls.current = { onSeek, onFilm };
  const handlers = useMemo(() => ({ onSeek: (f: number) => calls.current.onSeek?.(f), onFilm: (k: string) => calls.current.onFilm?.(k) }), []);
  useLayoutEffect(() => { const v = new XRayView(host.current!, kind); view.current = v; return () => { v.destroy(); view.current = null; }; }, [kind]);
  useEffect(() => { view.current?.update({ clock, track, bars, live, liked, duration, next, words, ground, motion, newYear, ...handlers }); }, [kind, clock, track, bars, live, liked, duration, next, words, ground, motion, newYear, handlers]);
  return <div ref={host} className={`sq-xray ${className}`} style={style} {...(label ? { role: 'group', 'aria-label': label } : {})} />;
}

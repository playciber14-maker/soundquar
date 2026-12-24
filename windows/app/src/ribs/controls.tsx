// Controls of "На рёбрах" (Mac: Design/Ribs/RibsControls.swift): index-card dividers for tabs, a bone in a capsule of film for a
// switch, a long bone for a slider.
import { useLayoutEffect, useRef, useState, type KeyboardEvent, type PointerEvent, type ReactNode, type RefObject } from 'react';
import { hex } from '../lib/design';
import * as I from '../ui/icons';
import { RIBS } from './film';
import { handStyle, useHandFont } from './hand';
import { curve } from './pencil';
import { BoneStrip, FilmPicture } from './things';

const LINE = hex(RIBS.railEdge);
/** The slanted edge of a divider, 24 points wide; the right one is the same turned over. */
const Edge = ({ fill, right = false, width }: { fill: string; right?: boolean; width: number }) => (
  <svg aria-hidden width="24" height="43" className="block shrink-0" style={right ? { transform: 'scaleX(-1)' } : undefined}><path d="M0 43L16 3.700Q17 .75 21 .75H24.500V43Z" fill={fill} /><path d="M0 43L16 3.700Q17 .75 21 .75H24.500" fill="none" stroke={LINE} strokeWidth={width} /></svg>
);

/** Tabs as the dividers of a card index: the open one runs into the page below, the rest stand behind it. The tabs line up with
 *  the page's content (`inset`), the line runs from edge to edge. */
export function DividerTabs<T extends string>({ tabs, value, onChange, inset = 18, label, trailing }: { tabs: { id: T; title: string; count?: number }[]; value: T; onChange: (t: T) => void; inset?: number; label: string; trailing?: ReactNode }) {
  const row = useRef<HTMLDivElement>(null), [over, setOver] = useState<T | null>(null);
  const keys = (e: KeyboardEvent) => {
    const i = tabs.findIndex((t) => t.id === value), to = e.key === 'ArrowRight' ? i + 1 : e.key === 'ArrowLeft' ? i - 1 : e.key === 'Home' ? 0 : e.key === 'End' ? tabs.length - 1 : -1;
    if (to < 0 || to >= tabs.length) return;
    e.preventDefault(); e.stopPropagation(); onChange(tabs[to].id);
    row.current?.querySelectorAll<HTMLButtonElement>('[role=tab]')[to]?.focus();
  };
  return (
    <div className="relative h-[43px]">
      <span aria-hidden className="absolute inset-x-0 bottom-0 z-[50] h-[1.5px]" style={{ background: LINE }} />
      <div ref={row} role="tablist" aria-label={label} onKeyDown={keys} className="absolute bottom-0 flex" style={{ left: inset - 8 }}>
        {tabs.map((t, i) => {
          const on = t.id === value, fill = on ? hex(RIBS.lamp) : over === t.id ? '#d6dfe2' : hex(RIBS.rail);
          return (
            <button key={t.id} type="button" role="tab" aria-selected={on} tabIndex={on ? 0 : -1} onClick={() => onChange(t.id)} onPointerEnter={() => setOver(t.id)} onPointerLeave={() => setOver(null)}
              className={`sq-divider relative flex h-[43px] items-center text-[17px] whitespace-nowrap ${on || over === t.id ? 'text-ink' : 'text-ink-2'}`} style={{ zIndex: on ? 60 : 40 - i, marginLeft: i ? -22 : 0 }}>
              <span aria-hidden className="absolute inset-0 flex" style={{ bottom: on ? 0 : 1 }}><Edge fill={fill} width={on ? 1.5 : 1.2} /><span className="flex-1" style={{ background: fill, borderTop: `${on ? 1.5 : 1.2}px solid ${LINE}` }} /><Edge fill={fill} width={on ? 1.5 : 1.2} right /></span>
              <span className="relative flex items-baseline gap-[7px] px-[30px]"><span className="font-semibold">{t.title}</span>{t.count !== undefined && <span className="text-[15px] tabular-nums opacity-85">{t.count}</span>}</span>
            </button>
          );
        })}
      </div>
      {trailing && <div className="absolute bottom-0 z-[55] flex h-11 items-center" style={{ right: inset }}>{trailing}</div>}
    </div>
  );
}

/** On: the bone is lit red and its head is on the right. Off: blue, on the left. */
export function BoneSwitch({ on, onChange, label, disabled = false, describedBy }: { on: boolean; onChange: (v: boolean) => void; label: string; disabled?: boolean; describedBy?: string }) {
  return (
    <button type="button" role="switch" aria-checked={on} aria-label={label} aria-describedby={describedBy} disabled={disabled} onClick={() => onChange(!on)} className="sq-bone relative block h-8 w-[68px] shrink-0 overflow-hidden rounded-full disabled:opacity-45">
      <FilmPicture names={['off']} at={68} className="absolute inset-0" />
      <FilmPicture names={['on']} tint="red" at={68} className="absolute inset-0 transition-opacity duration-150" style={{ opacity: on ? 1 : 0 }} />
    </button>
  );
}

/** Where a pointer at `x` points of a bone `width` long stands between `min` and `max`, in whole steps. */
export function valueAt(x: number, width: number, min: number, max: number, step: number): number {
  const f = Math.min(1, Math.max(0, (x - 7) / (width - 14)));
  return Math.min(max, Math.max(min, Math.round((min + f * (max - min)) / step) * step));
}
/** A long bone in film with a pencil mark at the value. */
export function BoneSlider({ value, min, max, step = 1, width = 130, label, text, onChange }: { value: number; min: number; max: number; step?: number; width?: number; label: string; text?: string; onChange: (v: number) => void }) {
  const held = useRef(false), x = ((value - min) / (max - min)) * (width - 14) + 7;
  const to = (e: PointerEvent<HTMLElement>) => { const v = valueAt(e.clientX - e.currentTarget.getBoundingClientRect().left, width, min, max, step); if (v !== value) onChange(v); };
  const keys = (e: KeyboardEvent) => {
    const d = { ArrowLeft: -step, ArrowDown: -step, ArrowRight: step, ArrowUp: step, PageDown: -step * 5, PageUp: step * 5, Home: min - value, End: max - value }[e.key];
    if (d === undefined) return;
    e.preventDefault(); e.stopPropagation(); onChange(Math.min(max, Math.max(min, value + d)));
  };
  return (
    <div role="slider" tabIndex={0} aria-label={label} aria-valuemin={min} aria-valuemax={max} aria-valuenow={value} aria-valuetext={text} onKeyDown={keys}
      onPointerDown={(e) => { if (e.button !== 0) return; held.current = true; e.currentTarget.setPointerCapture(e.pointerId); to(e); }} onPointerMove={(e) => { if (held.current) to(e); }} onPointerUp={() => { held.current = false; }} onPointerCancel={() => { held.current = false; }}
      className="relative h-[38px] shrink-0 cursor-pointer touch-none" style={{ width }}>
      <BoneStrip width={width} height={18} style={{ position: 'absolute', top: 10 }} />
      <svg aria-hidden width="10" height="38" className="pointer-events-none absolute top-0 left-0 overflow-visible" style={{ transform: `translateX(${x - 5}px)` }}><path d={curve([5, 0], [5, 38], 1.5, 4, 4)} fill="var(--color-accent)" /></svg>
    </div>
  );
}

/** A search field in the table's glass. `big`: the words are written in red pencil. `keep` holds the caret while the field moves to
 *  another place of the page: the new one goes on from there. Letters still being composed (Japanese, accents) are told by `onCompose`. */
export function WellField({ value, onChange, label, prompt, big = false, count, keep, onSubmit, onCompose, className = '', style }: {
  value: string; onChange: (v: string) => void; label: string; prompt: string; big?: boolean; count?: number; keep?: RefObject<number | null>; onSubmit?: () => void; onCompose?: (on: boolean) => void; className?: string; style?: React.CSSProperties;
}) {
  const ref = useRef<HTMLInputElement>(null);
  useHandFont();
  useLayoutEffect(() => {
    const e = ref.current!;
    if (keep && keep.current !== null) { e.focus({ preventScroll: true }); e.setSelectionRange(keep.current, keep.current); keep.current = null; }
    return () => { if (keep && document.activeElement === e) keep.current = e.selectionStart ?? e.value.length; };
  }, [keep]);
  return (
    <div className={`sq-well flex items-center ${big ? 'h-16 gap-3.5 px-5' : 'h-12 gap-3 pr-2 pl-[18px]'} ${className}`} style={{ borderWidth: big ? 2 : 1, borderColor: big ? hex(RIBS.ink) : undefined, ...style }}>
      <I.Search size={big ? 21 : 18} className={`shrink-0 ${big ? 'text-accent' : 'text-ink-2'}`} />
      <input ref={ref} value={value} onChange={(e) => onChange(e.target.value)} spellCheck={false} aria-label={label} placeholder={prompt}
        onKeyDown={(e) => { if (e.key === 'Enter' && !e.nativeEvent.isComposing) onSubmit?.(); if (e.key === 'Escape' && value) { e.stopPropagation(); onChange(''); } }}
        onCompositionStart={() => onCompose?.(true)} onCompositionEnd={() => onCompose?.(false)}
        className={`h-full min-w-0 flex-1 bg-transparent outline-none placeholder:text-ink-3 ${big ? 'text-accent' : 'text-[16px] text-ink'}`} style={big ? handStyle(value || 'а', 34) : undefined} />
      {count !== undefined && value !== '' && <span className="text-[16px] tabular-nums text-ink-3">{count}</span>}
      {value !== '' && <button type="button" onClick={() => { onChange(''); ref.current?.focus(); }} aria-label="Очистить поиск" title="Очистить" className="sq-icon grid size-[34px] shrink-0 place-items-center text-ink"><I.Close size={big ? 17 : 15} /></button>}
    </div>
  );
}

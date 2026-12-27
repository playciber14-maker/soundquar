// The ten sliders of the equalizer (Mac: Equalizer/EqualizerBoard.swift). They stand on the sound's real curve, so the line always
// goes through the handles, also while it glides from one preset to another. A press anywhere in a column takes its slider there,
// a double click puts it to 0, the arrows move the chosen one.
import { memo, useEffect, useId, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent, type PointerEvent } from 'react';
import { animate } from 'motion';
import { motionMode } from '../lib/backdrop';
import { hex, isPlain, shapeOf, type PresetId } from '../lib/design';
import { BANDS, BoardPlan, LABELS, MOST, STEP, bandText, gainText, takeHand, type Hand } from '../lib/equalizer';
import { fleuryCross } from '../lib/shapes';
import { RIBS } from '../ribs/film';
import { wax, type Pt } from '../ribs/pencil';
import { develop, keyOf, type Tint } from '../ribs/still';
import { useUrl } from '../ribs/things';
import { useReduceMotion } from './LiveBackdrop';
import { useDesign } from './design';

/** The colours of the panel: on film in "На рёбрах", the theme's own elsewhere. */
export const inkOf = (preset: PresetId) => (preset === 'ribs'
  ? { text: hex(RIBS.onFilm), soft: hex(RIBS.onFilmSoft), faint: `color-mix(in srgb, ${hex(RIBS.onFilmSoft)} 60%, transparent)`, line: 'rgba(143, 178, 196, .2)' }
  : { text: 'var(--color-ink)', soft: 'var(--color-ink-2)', faint: 'var(--color-ink-3)', line: 'color-mix(in srgb, var(--color-fade) 14%, transparent)' });

const n1 = (v: number) => (Math.round(v * 10) / 10).toString();
const pathOf = (p: readonly Pt[]) => `M${p.map(([x, y]) => `${n1(x)} ${n1(y)}`).join('L')}`;

/** Ten numbers that glide to `to` like on a spring; at once while a hand holds a slider. */
function useGlide(to: number[], direct: boolean): number[] {
  const [shown, setShown] = useState(to), cur = useRef(to);
  useLayoutEffect(() => {
    const from = cur.current;
    const put = (g: number[]) => { cur.current = g; setShown(g); };
    if (direct) { put(to); return undefined; }
    if (from.every((v, i) => v === to[i])) return undefined;
    const a = animate(0, 1, { type: 'spring', stiffness: 224, damping: 21.5, onUpdate: (t) => put(from.map((v, i) => v + (to[i] - v) * t)), onComplete: () => put(to) });
    return () => a.stop();
  }, [to, direct]);
  return shown;
}

export function EqualizerBoard({ gains, on, move }: { gains: number[]; on: boolean; /** `value` null: as it is; `done`: the hand has let go */ move: (band: number, value: number | null, done: boolean) => void }) {
  const { preset, effects } = useDesign(), still = motionMode(effects, useReduceMotion(), false) === 'still', ink = inkOf(preset), film = preset === 'ribs';
  const box = useRef<HTMLDivElement>(null), [size, setSize] = useState<Pt>([0, 0]);
  useLayoutEffect(() => {
    const el = box.current!, look = () => setSize((s) => (s[0] === el.clientWidth && s[1] === el.clientHeight ? s : [el.clientWidth, el.clientHeight]));
    const ro = new ResizeObserver(look);
    look(); ro.observe(el);
    return () => ro.disconnect();
  }, []);
  const plan = useMemo(() => new BoardPlan(size[0], size[1]), [size]);
  const [held, setHeld] = useState<number | null>(null), [hover, setHover] = useState<number | null>(null), [keyed, setKeyed] = useState<number | null>(null);
  const hand = useRef<Hand | null>(null), send = useRef(move);
  send.current = move;
  // the panel can close under the hand: what was set is kept
  useEffect(() => () => { if (hand.current) send.current(hand.current.band, null, true); }, []);
  const shown = useGlide(gains, held !== null || still);

  const to = (e: PointerEvent, h: Hand) => move(h.band, h.value(e.clientY - box.current!.getBoundingClientRect().top), false);
  const press = (e: PointerEvent<HTMLElement>, i: number) => {
    if (e.button !== 0 || hand.current) return;
    try { e.currentTarget.setPointerCapture(e.pointerId); } catch { /* no capture: the slider still goes to the place */ }
    hand.current = takeHand(i, e.clientY - box.current!.getBoundingClientRect().top, gains[i], plan);
    setHeld(i); setKeyed(null); to(e, hand.current);
  };
  const release = () => { const h = hand.current; if (!h) return; hand.current = null; setHeld(null); move(h.band, null, true); };
  const keys = (e: KeyboardEvent<HTMLElement>, i: number) => {
    if (e.ctrlKey || e.altKey || e.metaKey) return;
    const by = { ArrowUp: STEP, ArrowDown: -STEP, PageUp: 3, PageDown: -3 }[e.key], side = { ArrowLeft: -1, ArrowRight: 1 }[e.key];
    if (by !== undefined) move(i, gains[i] + by, true);
    else if (side !== undefined) (e.currentTarget.parentElement!.children[Math.min(BANDS.length - 1, Math.max(0, i + side))] as HTMLElement).focus();
    else if (e.key === 'Home' || e.key === 'End') move(i, e.key === 'Home' ? MOST : -MOST, true);
    else if (e.key === 'Delete' || e.key === 'Backspace' || e.key === '0') move(i, 0, true);
    else return;
    setKeyed(side === undefined ? i : null);
    e.preventDefault(); e.stopPropagation();
  };
  const lit = (i: number) => held === i || (held === null && (hover === i || keyed === i));
  const small = film ? 'text-[15px]' : preset === 'cute' ? 'text-[11px]' : 'font-label text-[10.5px]';
  return (
    <div role="group" aria-label="Ползунки эквалайзера" className="flex min-h-0 flex-1 flex-col gap-0.5">
      <div aria-hidden className={`grid h-4 shrink-0 grid-cols-10 text-center leading-4 tabular-nums ${small}`}>
        {gains.map((g, i) => <span key={i} style={{ color: lit(i) ? ink.text : g === 0 ? ink.faint : ink.soft, fontWeight: lit(i) && film ? 600 : undefined }}>{gainText(g)}</span>)}
      </div>
      <div ref={box} className="relative min-h-0 flex-1" onPointerLeave={() => setHover(null)}>
        {size[0] > 0 && (
          <svg aria-hidden width={size[0]} height={size[1]} className="pointer-events-none absolute inset-0 overflow-visible">
            <Ground plan={plan} preset={preset} line={ink.line} />
            <g style={{ opacity: on ? 1 : 0.35, transition: 'opacity .15s' }}><Curve points={plan.curve(shown)} plan={plan} preset={preset} /></g>
            {shown.map((g, i) => (
              <g key={i} transform={`translate(${n1(plan.x(i))} ${n1(plan.y(g))})`} style={{ opacity: on ? 1 : 0.55, transition: 'opacity .15s' }}>
                <Handle preset={preset} gain={g} active={held === i} lit={lit(i)} />
                {keyed === i && held === null && <circle r={film ? 20 : 15} fill="none" stroke={ink.text} strokeOpacity={0.7} strokeWidth={1.5} strokeDasharray="3 3" />}
              </g>
            ))}
          </svg>
        )}
        <div className="absolute inset-0 grid grid-cols-10">
          {gains.map((g, i) => (
            <div key={i} role="slider" tabIndex={0} aria-orientation="vertical" aria-label={bandText(i)} aria-valuemin={-MOST} aria-valuemax={MOST} aria-valuenow={g} aria-valuetext={`${gainText(g)} дБ`}
              title={held === null ? `${bandText(i)}. Двойной щелчок ставит на 0` : undefined} className="cursor-pointer touch-none outline-none"
              onPointerEnter={() => setHover(i)} onPointerDown={(e) => press(e, i)} onPointerMove={(e) => { if (hand.current?.band === i) to(e, hand.current); }} onPointerUp={release} onPointerCancel={release} onLostPointerCapture={release}
              onDoubleClick={() => move(i, 0, true)} onKeyDown={(e) => keys(e, i)}
              onFocus={(e) => { if (e.currentTarget.matches(':focus-visible')) setKeyed(i); }} onBlur={() => setKeyed((k) => (k === i ? null : k))} />
          ))}
        </div>
      </div>
      <div aria-hidden className={`grid h-4 shrink-0 grid-cols-10 text-center leading-4 ${film ? 'text-[15px]' : preset === 'gothic' ? 'font-label text-[10.5px]' : 'text-[11px]'}`} style={{ color: ink.soft }}>
        {LABELS.map((l) => <span key={l}>{l}</span>)}
      </div>
    </div>
  );
}

/** The rails of the sliders and the line of 0 dB: they never move. */
const Ground = memo(function Ground({ plan, preset, line }: { plan: BoardPlan; preset: PresetId; line: string }) {
  const top = plan.y(MOST), low = plan.y(-MOST), zero = Math.round(plan.y(0)) + 0.5, look = shapeOf(preset);
  return (
    <>
      {BANDS.map((_, i) => {
        const x = Math.round(plan.x(i)) + 0.5;
        if (look === 'cute') return <path key={i} d={`M${x} ${top}V${low}`} stroke="var(--color-line)" strokeWidth={2} strokeDasharray="4 4" />;             // stitches
        if (look === 'y2k') return <rect key={i} x={x - 3.5} y={top - 4} width={7} height={low - top + 8} rx={3.5} fill="#dcebff" stroke="var(--color-line)" />;   // glass tubes
        if (look === 'gothic') return (                                                                                                                    // a ruler
          <g key={i}>
            <path d={`M${x} ${top}V${low}`} stroke={line} />
            <path d={[-12, -9, -6, -3, 0, 3, 6, 9, 12].map((d) => { const w = d % 6 === 0 ? 4 : 2; return `M${x - w} ${Math.round(plan.y(d)) + 0.5}h${w * 2}`; }).join('')} stroke="#575757" />
          </g>
        );
        return <path key={i} d={`M${x} ${top}V${low}`} stroke={line} strokeWidth={look === 'ribs' ? 1 : 2} strokeLinecap="round" />;
      })}
      <path d={`M0 ${zero}H${plan.w}`} stroke={line} strokeDasharray={look === 'ribs' ? undefined : look === 'gothic' ? '1 3' : '3 4'} />
    </>
  );
});

function Curve({ points: p, plan, preset }: { points: Pt[]; plan: BoardPlan; preset: PresetId }) {
  const id = useId(), look = shapeOf(preset), d = pathOf(p), under = `M0 ${n1(plan.y(0))}L${d.slice(1)}L${n1(plan.w)} ${n1(plan.y(0))}Z`;
  const own = { d, fill: 'none', strokeWidth: 2, strokeLinecap: 'round', strokeLinejoin: 'round' } as const;
  if (look === 'gothic') return <path {...own} stroke="#fff" strokeWidth={1} />;
  if (look === 'cute') return <path d={p.map(([x, y]) => `M${Math.round(x / 4) * 4} ${Math.round(y / 4) * 4 - 2}h5v4h-5z`).join('')} fill="var(--color-ornament)" shapeRendering="crispEdges" />;     // a line of pixels
  if (look === 'y2k') return <><path d={under} fill="var(--color-accent)" fillOpacity={0.14} /><path {...own} stroke="var(--color-ornament)" strokeWidth={2.5} /></>;
  if (look === 'glitch') return <><path {...own} transform="translate(-3 1)" stroke="var(--color-accent-2)" /><path {...own} stroke="var(--color-accent)" /></>;
  if (look === 'ribs') return <path d={wax(p.filter((_, i) => i % 3 === 0 || i === p.length - 1), 2.6, 17)} fill="#e2483a" />;                                                                         // drawn with the red pencil
  return (
    <>
      {!isPlain(preset) && <>
        <linearGradient id={id} x1="0" y1="0" x2="0" y2="1"><stop stopColor="var(--color-accent)" stopOpacity=".28" /><stop offset="1" stopColor="var(--color-accent)" stopOpacity=".06" /></linearGradient>
        <path d={under} fill={`url(#${id})`} />
      </>}
      <path {...own} stroke={isPlain(preset) ? 'var(--color-ink-2)' : 'var(--color-accent)'} />
    </>
  );
}

/** A rectangle with stepped corners around 0, 0. */
const pixels = (w: number, h: number, s: number) => {
  const x = w / 2, y = h / 2;
  return `M${-x + 2 * s} ${-y}H${x - 2 * s}V${-y + s}H${x - s}V${-y + 2 * s}H${x}V${y - 2 * s}H${x - s}V${y - s}H${x - 2 * s}V${y}H${-x + 2 * s}V${y - s}H${-x + s}V${y - 2 * s}H${-x}V${-y + 2 * s}H${-x + s}V${-y + s}H${-x + 2 * s}Z`;
};
const CROSS = { 16: fleuryCross(16, 16), 20: fleuryCross(20, 20) };

/** What the hand takes, in the theme's own way. */
function Handle({ preset, gain, active, lit }: { preset: PresetId; gain: number; active: boolean; lit: boolean }) {
  switch (shapeOf(preset)) {
    case 'gothic':                                             // a cross; under the hand it turns inside out
      return (
        <>
          <rect x={active ? -12 : -9} y={active ? -12 : -9} width={active ? 24 : 18} height={active ? 24 : 18} fill={active ? '#fff' : '#000'} />
          <path d={CROSS[active ? 16 : 20]} transform={active ? 'translate(-8 -8)' : 'translate(-10 -10)'} fill={active ? '#000' : '#fff'} />
          {lit && !active && <rect x={-11.5} y={-11.5} width={23} height={23} fill="none" stroke="#fff" />}
        </>
      );
    case 'cute': {                                             // a little face that looks where it was pulled
      const look = -Math.min(1, Math.max(-1, gain / 5)) * 2.5;
      return (
        <>
          <path d={pixels(26, 20, 3)} fill={active ? 'var(--color-accent)' : lit ? '#ff8dbf' : '#ffb3d1'} stroke="var(--color-ornament)" strokeWidth={2} />
          {[-8, 2].map((x) => <g key={x}><rect x={x} y={-4} width={6} height={8} fill="#fff" /><rect x={x + 1.5} y={-1.5 + look} width={3} height={3} fill="var(--color-ornament)" /></g>)}
        </>
      );
    }
    case 'y2k': return <Ball lit={lit} />;
    case 'glitch': return <><rect x={lit ? -14 : -12} y={lit ? -2.5 : -4.5} width={20} height={9} fill="var(--color-accent-2)" /><rect x={-10} y={-4.5} width={20} height={9} fill={active ? '#fff' : 'var(--color-accent)'} /></>;
    case 'ribs': return <Vertebra tint={active ? 'red' : lit ? 'amber' : 'film'} />;
    default: {
      const plain = isPlain(preset), r = lit ? 9 : 7.5;
      return <><circle cy={1.5} r={r + 1.5} fill="#000" fillOpacity={0.18} /><circle r={r} fill={plain ? 'var(--color-ink)' : '#fff'} stroke={plain ? undefined : 'var(--color-accent)'} strokeWidth={3} style={{ transition: 'r .12s ease-out' }} /></>;
    }
  }
}
function Ball({ lit }: { lit: boolean }) {
  const id = useId();
  return (
    <>
      <radialGradient id={id} cx=".35" cy=".25" r=".78"><stop stopColor="#a9ccff" /><stop offset="1" stopColor="var(--color-accent)" /></radialGradient>
      <linearGradient id={`${id}s`} x1="0" y1="0" x2="0" y2="1"><stop stopColor="#fff" stopOpacity=".95" /><stop offset="1" stopColor="#fff" stopOpacity=".1" /></linearGradient>
      <circle r={lit ? 11.5 : 10} fill={`url(#${id})`} stroke="var(--color-ornament)" strokeWidth={1.5} style={{ transition: 'r .12s ease-out' }} />
      <ellipse cy={-4} rx={6} ry={3.5} fill={`url(#${id}s)`} />
    </>
  );
}
/** The lamp behind the vertebra is lit by the hand. */
function Vertebra({ tint }: { tint: Tint }) {
  const url = useUrl(keyOf(['vert'], tint, 'light'), () => develop(['vert'], tint, 'light'));
  return url ? <image href={url} x={-24} y={-12.85} width={48} height={25.7} /> : <rect x={-14} y={-6} width={28} height={12} rx={5} fill="#a9c4d1" />;
}

import type { CSSProperties } from 'react';
import { RIBS, RED, negativeTables, relightTables } from './film';
import { line } from './pencil';
import { hex } from '../lib/design';

// Drawings of "На рёбрах" (Mac: Design/RibsOrnaments.swift): film clips, a rib-cage record, vertebrae, pencil lines.

/** Puts the film's filters into the page once: `sq-neg` prints a picture as a negative on blue film, `sq-red` lights a bone red. */
export function ensureFilmFilters(doc: Document = document) {
  if (doc.getElementById('sq-film-filters')) return;
  const fn = (t: [string, string, string]) => `<feComponentTransfer><feFuncR type="table" tableValues="${t[0]}"/><feFuncG type="table" tableValues="${t[1]}"/><feFuncB type="table" tableValues="${t[2]}"/></feComponentTransfer>`;
  const box = 'color-interpolation-filters="sRGB" x="0" y="0" width="1" height="1"';
  const grey = '.2126 .7152 .0722 0 0', green = '0 1 0 0 0';
  const div = doc.createElement('div');
  div.id = 'sq-film-filters'; div.setAttribute('aria-hidden', 'true'); div.style.cssText = 'position:absolute;width:0;height:0;overflow:hidden';
  div.innerHTML = `<svg width="0" height="0"><filter id="sq-neg" ${box}><feColorMatrix type="matrix" values="${grey} ${grey} ${grey} 0 0 0 1 0"/>${fn(negativeTables())}</filter>`
    + `<filter id="sq-red" ${box}><feColorMatrix type="matrix" values="${green} ${green} ${green} 0 0 0 1 0"/>${fn(relightTables(RED))}</filter></svg>`;
  doc.body.append(div);
}

/** The clip that holds a film on the rail. */
export const FilmClip = ({ style }: { style?: CSSProperties }) => (
  <span aria-hidden className="pointer-events-none absolute block h-5 w-[26px]" style={{ background: hex(RIBS.ink), borderRadius: '0 0 3px 3px', ...style }}>
    <span className="absolute top-1.5 left-[9px] h-[7px] w-2" style={{ background: hex(RIBS.rail) }} />
  </span>
);

/** One vertebra seen from the front: a waisted body with a spike above and below. */
export function vertebra(x: number, y: number, w: number, h: number): string {
  const p = (u: number, v: number) => `${(x + w * u).toFixed(2)} ${(y + h * v).toFixed(2)}`;
  return `M${p(0.5, 0)}L${p(0.62, 0.17)}L${p(1, 0.2)}Q${p(0.7, 0.5)} ${p(1, 0.8)}L${p(0.62, 0.83)}L${p(0.5, 1)}L${p(0.38, 0.83)}L${p(0, 0.8)}Q${p(0.3, 0.5)} ${p(0, 0.2)}L${p(0.38, 0.17)}Z`;
}

/** The app's mark in this look: a record cut from a chest X-ray. */
export function RibRecord({ size }: { size: number }) {
  const ribs: string[] = [];
  for (let i = 0; i < 4; i++) {
    const y = -0.27 + i * 0.165, w = 0.27 + i * 0.03;
    for (const s of [-1, 1]) ribs.push(`M${s * 0.05} ${y}C${s * w * 0.7} ${y - 0.05} ${s * w * 1.25} ${y + 0.07} ${s * w * 0.72} ${y + 0.2}`);
  }
  return (
    <svg aria-hidden width={size} height={size} viewBox="-.5 -.5 1 1" className="block shrink-0" style={{ borderRadius: '50%' }}>
      <circle r=".5" fill={hex(RIBS.film)} />
      <path d={ribs.join('')} fill="none" stroke="#8fb3c6" strokeWidth={Math.max(1 / size, 0.05)} strokeLinecap="round" />
      {Array.from({ length: 6 }, (_, i) => <rect key={i} x="-.055" y={-0.4 + i * 0.15} width=".11" height=".11" rx=".02" fill="#c4dce6" />)}
      <circle r=".045" fill={hex(RIBS.lamp)} />
    </svg>
  );
}

/** A line under words, by hand. */
export function PencilLine({ width, thick = 5, seed = 5, className = '', style }: { width: number; thick?: number; seed?: number; className?: string; style?: CSSProperties }) {
  return <svg aria-hidden width={width} height="10" className={`pointer-events-none block overflow-visible ${className}`} style={style}><path d={line([0, 5], [width, 5], thick, 2, seed)} fill="var(--color-accent)" /></svg>;
}

/** The look's small picture in Settings: the record, two films on the rail, the spine. */
export function RibsMiniature() {
  const film: CSSProperties = { position: 'absolute', width: 30, borderRadius: 2, background: hex(RIBS.film) };
  return (
    <div className="absolute inset-0" style={{ background: hex(RIBS.lamp) }}>
      <div className="absolute inset-x-0 top-0 h-3.5" style={{ background: hex(RIBS.rail) }} />
      <div className="absolute top-[22px] left-3.5"><RibRecord size={66} /></div>
      <div style={{ ...film, height: 38, left: 94, top: 14, transform: 'rotate(3deg)' }} />
      <div style={{ ...film, height: 34, left: 134, top: 14, transform: 'rotate(-2deg)' }} />
      <div className="absolute top-[58px] left-[86px]" style={{ fontFamily: "'Marck Script'", fontSize: 23, lineHeight: '29px', color: hex(RIBS.pencil) }}>SoundQuar</div>
      <svg aria-hidden width="180" height="18" className="absolute top-[97px] left-2.5" style={{ background: hex(RIBS.film) }}>
        {Array.from({ length: 20 }, (_, i) => { const h = 8 + 6 * Math.abs(Math.sin(i * 0.7)); return <path key={i} d={vertebra(5.75 + i * 8.5, 9 - h / 2, 7, h)} fill={i < 6 ? hex(RIBS.pencil) : '#8fb3c6'} />; })}
      </svg>
    </div>
  );
}

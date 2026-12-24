import { RibRecord } from '../ribs/ornaments';
import { useId, type CSSProperties } from 'react';
import { PRESETS } from '../lib/design';
import { biohazard, butterfly, fleuryCross, hood, ironCross, sigil, sparkle, spikySkull, spriteRuns, tribalCorner, type SpriteId } from '../lib/shapes';

// The drawings of the presets as React pieces (Mac: Ornaments.swift, Y2KOrnaments.swift, PixelArt.swift).

/** One SVG path filled with a colour; `draw` makes the path for the box size. */
export function Glyph({ draw, w, h = w, fill = 'currentColor', rule, className, style }: { draw: (w: number, h: number) => string; w: number; h?: number; fill?: string; rule?: 'evenodd'; className?: string; style?: CSSProperties }) {
  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} aria-hidden className={className} style={{ display: 'block', ...style }}>
      <path d={draw(w, h)} fill={fill} fillRule={rule} />
    </svg>
  );
}
export const Sparkle = (p: { w: number; h?: number; fill?: string; className?: string; style?: CSSProperties }) => <Glyph draw={(w, h) => sparkle(w, h)} {...p} />;
export const FleuryCross = (p: { w: number; fill?: string; className?: string }) => <Glyph draw={fleuryCross} {...p} />;
export const IronCross = (p: { w: number; fill?: string; className?: string }) => <Glyph draw={ironCross} {...p} />;
export const Sigil = (p: { w: number; h?: number; fill?: string; className?: string }) => <Glyph draw={sigil} {...p} />;
export const SpikySkull = (p: { w: number; fill?: string }) => <Glyph draw={spikySkull} rule="evenodd" {...p} />;
export const Butterfly = (p: { w: number; h?: number; fill?: string }) => <Glyph draw={butterfly} {...p} />;
export const TribalCorner = (p: { w: number; fill?: string; className?: string; style?: CSSProperties }) => <Glyph draw={tribalCorner} {...p} />;

/** A pixel sprite, `pixel` CSS pixels per sprite pixel, crisp edges. */
export function Sprite({ id, pixel = 3, className, style }: { id: SpriteId; pixel?: number; className?: string; style?: CSSProperties }) {
  const runs = spriteRuns(id);
  const w = Math.max(...runs.map((r) => r.x + r.w)), h = Math.max(...runs.map((r) => r.y)) + 1;
  return (
    <svg width={w * pixel} height={h * pixel} viewBox={`0 0 ${w} ${h}`} shapeRendering="crispEdges" aria-hidden className={className} style={{ display: 'block', ...style }}>
      {runs.map((r, i) => <rect key={i} x={r.x} y={r.y} width={r.w} height={1} fill={r.c} />)}
    </svg>
  );
}

/** "+" marks in the four corners of a panel, like the frames of an ASCII cracktro. */
export function AsciiCorners({ color = '#8c8c8c', inset = 3 }: { color?: string; inset?: number }) {
  const pos: CSSProperties[] = [{ top: -inset - 2, left: -inset }, { top: -inset - 2, right: -inset }, { bottom: -inset - 2, left: -inset }, { bottom: -inset - 2, right: -inset }];
  return (
    <>
      {pos.map((p, i) => <span key={i} aria-hidden className="pointer-events-none absolute font-label text-[11px] leading-none" style={{ color, ...p }}>+</span>)}
    </>
  );
}

/** Stitches ("x" marks) along the top edge of a panel. */
export function StitchRow({ color = 'currentColor' }: { color?: string }) {
  const id = useId();
  return (
    <svg aria-hidden className="pointer-events-none absolute inset-x-0 top-2 h-2 w-full opacity-55" style={{ color }}>
      <defs><pattern id={id} width="22" height="8" patternUnits="userSpaceOnUse" x="14"><path d="M1 1l6 6M7 1L1 7" stroke={color} strokeWidth="1.5" fill="none" /></pattern></defs>
      <rect x="0" y="0" width="100%" height="8" fill={`url(#${id})`} />
    </svg>
  );
}

/** A liquid-chrome drop: a squashed ellipse that reflects the sky above and grass below, with a glint. */
export function ChromeBlob({ w, h, tilt = -8, className }: { w: number; h: number; tilt?: number; className?: string }) {
  return (
    <div aria-hidden className={className} style={{ width: w, height: h, borderRadius: '50%', transform: `rotate(${tilt}deg)`, position: 'relative', border: '1px solid rgba(11,58,158,.35)',
      background: 'linear-gradient(180deg,#f4f8ff 0%,#8fb4ea 38%,#1f3f8a 52%,#c9d6ea 62%,#6f86ad 100%)' }}>
      <div style={{ position: 'absolute', left: '19%', top: '12%', width: '34%', height: '16%', borderRadius: '50%', background: 'rgba(255,255,255,.85)', filter: 'blur(.6px)' }} />
    </div>
  );
}

/** A thin tilted ring like Saturn's. */
export function OrbitRing({ w, h, tilt = -16, color = 'currentColor' }: { w: number; h: number; tilt?: number; color?: string }) {
  return <svg aria-hidden width={w} height={h} style={{ transform: `rotate(${tilt}deg)` }}><ellipse cx={w / 2} cy={h / 2} rx={w / 2 - 1} ry={h / 2 - 1} fill="none" stroke={color} strokeWidth="1.5" /></svg>;
}

/** The biohazard sign, a public warning symbol. */
export function BiohazardMark({ size, color }: { size: number; color: string }) {
  const id = useId(), b = biohazard(size);
  return (
    <svg aria-hidden width={size} height={size} viewBox={`0 0 ${size} ${size}`}>
      <defs>
        <mask id={id}>
          <rect width={size} height={size} fill="#fff" />
          <path d={b.holes} fill="#000" />
          <path d={b.gap} fill="none" stroke="#000" strokeWidth={b.gapWidth} />
        </mask>
      </defs>
      <path d={b.lobes} fill={color} mask={`url(#${id})`} />
      <path d={b.ring} fill="none" stroke={color} strokeWidth={b.ringWidth} />
    </svg>
  );
}

/** A black hood with two square pixel eyes (the Glitchcore mark). An original drawing. */
export function HoodEyes({ size, eye = '#d9d9d9' }: { size: number; eye?: string }) {
  const s = size;
  return (
    <svg aria-hidden width={s} height={s} viewBox={`0 0 ${s} ${s}`}>
      <path d={hood(s)} fill="#1d1424" />
      <ellipse cx={s * 0.5} cy={s * 0.5 + s * 0.12} rx={s * 0.29} ry={s * 0.31} fill="#000" />
      <rect x={s * 0.5 - s * 0.11} y={s * 0.5 + s * 0.06 - s * 0.06} width={s * 0.1} height={s * 0.12} fill={eye} />
      <rect x={s * 0.5 + s * 0.01} y={s * 0.5 + s * 0.06 - s * 0.06} width={s * 0.1} height={s * 0.12} fill={eye} />
    </svg>
  );
}

/** The app's mark for the current look (menu brand, Mac: BrandMark). */
export function BrandMark({ preset, size = 32 }: { preset: keyof typeof PRESETS; size?: number }) {
  const box: CSSProperties = { width: size, height: size, display: 'grid', placeItems: 'center', position: 'relative' };
  if (preset === 'gothic') return <div style={{ ...box, border: '1px solid #666' }}><FleuryCross w={size * 0.78} fill="#fff" /></div>;
  if (preset === 'cute') return <div style={box}><div style={{ position: 'relative', marginTop: size * 0.12 }}><Sprite id="bunny" pixel={size / 14} /><Sprite id="bow" pixel={size / 22} style={{ position: 'absolute', top: -size * 0.02, left: size * 0.12 }} /></div></div>;
  if (preset === 'y2k') return <div style={box}><ChromeBlob w={size * 0.96} h={size * 0.62} tilt={-10} /><Sparkle w={size * 0.36} h={size * 0.46} fill="#fff" style={{ position: 'absolute', right: size * 0.04, top: size * 0.06, filter: 'drop-shadow(0 0 2px #1f4fd8)' }} /></div>;
  if (preset === 'glitch') return <div style={{ ...box, filter: 'drop-shadow(0 0 6px rgba(176,38,255,.8))' }}><HoodEyes size={size} /></div>;
  if (preset === 'ribs') return <div style={box}><RibRecord size={size} /></div>;
  return null;
}

import { useEffect, useMemo, useRef, useState } from 'react';
import { artworkSized } from '../lib/models';
import { useDesign } from './design';
import * as I from './icons';
import { ensureFilmFilters } from '../ribs/ornaments';
import { isPlain, type PresetId } from '../lib/design';
import type { FlowSource } from '../lib/flow';
import { CoverWave } from './flow/CoverWave';
import { lookOf } from './flow/edge';
import type { Stand } from './flow/pictures';
import { useFlowMotion } from './flow/useFlowMotion';

const hue = (s: string) => { let h = 0; for (const c of s) h = (h * 31 + c.charCodeAt(0)) % 360; return h; };

const CELLS = 22;
/** Creepy cute draws covers as big pixels: the picture shrunk to a few cells and scaled up without smoothing. */
function PixelCanvas({ src, cells = CELLS }: { src: string; cells?: number }) {
  const ref = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const img = new Image();
    let dead = false;
    img.onload = () => {
      const c = ref.current;
      if (dead || !c) return;
      c.width = cells; c.height = cells;
      const g = c.getContext('2d');
      if (!g) return;
      g.imageSmoothingEnabled = true;
      try { g.drawImage(img, 0, 0, cells, cells); } catch { /* a picture that cannot be drawn stays sharp */ }
    };
    img.src = src;
    return () => { dead = true; };
  }, [src, cells]);
  return <canvas ref={ref} aria-hidden />;
}

/** "На рёбрах" prints covers as negatives on blue film: drawn once into a canvas over the picture, so scrolling costs nothing. */
function NegativeCanvas({ src, side }: { src: string; side: number }) {
  const ref = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const img = new Image();
    let dead = false;
    img.onload = () => {
      const c = ref.current;
      if (dead || !c) return;
      ensureFilmFilters();
      c.width = side; c.height = side;
      const g = c.getContext('2d');
      if (!g) return;
      const k = side / Math.min(img.naturalWidth || side, img.naturalHeight || side), w = img.naturalWidth * k, h = img.naturalHeight * k;
      try { g.filter = 'url(#sq-neg)'; g.drawImage(img, (side - w) / 2, (side - h) / 2, w, h); } catch { /* a picture that cannot be drawn stays as it is */ }
    };
    img.src = src;
    return () => { dead = true; };
  }, [src, side]);
  return <canvas ref={ref} aria-hidden />;
}

/** What a cover without a picture is made of: two colours and a note. */
function standOf(preset: PresetId, title: string): Stand {
  const h = hue(title), css = (v: string) => (typeof document === 'undefined' ? '' : resolved(v));
  const note = isPlain(preset) ? css('var(--color-ink-3)') : 'rgba(255,255,255,.4)';
  if (preset === 'ribs') return { from: '#0c1c2c', to: '#1b3a52', down: true, note };
  if (isPlain(preset)) { const c = css('color-mix(in srgb, var(--color-fade) 14%, var(--color-surface))'); return { from: c, to: c, down: true, note }; }
  return { from: `hsl(${h} 45% 28%)`, to: `hsl(${(h + 50) % 360} 55% 18%)`, down: false, note };
}
/** A colour of the design as a canvas understands it. */
function resolved(v: string): string {
  const el = document.createElement('i');
  el.style.color = v;
  document.body.appendChild(el);
  const c = getComputedStyle(el).color;
  el.remove();
  return c || '#888';
}

/** The wave over a cover that belongs to the playing track. */
function Wave({ flow, src, title, size, live }: { flow: FlowSource; src: string | null; title: string; size: string; live: boolean }) {
  const { preset } = useDesign(), { motion, calm } = useFlowMotion();
  const stand = useMemo(() => standOf(preset, title), [preset, title]);
  useEffect(() => { if (preset === 'ribs') ensureFilmFilters(); }, [preset]);
  return <CoverWave flow={flow} src={src} size={size} stand={stand} look={lookOf(preset)} motion={motion} calm={calm} cells={preset === 'cute' && !live ? CELLS : 0} negative={preset === 'ribs' ? 'url(#sq-neg)' : ''} />;
}

/** A picture with a coloured stand-in while it loads or when there is none. `live`: the playing track (colour, sharp).
 *  `flow`: it follows the playing track, another picture comes as a wave. */
export function Cover({ url, title, size = 't300x300', round = false, live = false, flow, className = '' }: { url: string | null; title: string; size?: string; round?: boolean; live?: boolean; flow?: FlowSource; className?: string }) {
  const { preset } = useDesign();
  const src = artworkSized(url, size);
  const [broken, setBroken] = useState<string | null>(null), bad = src !== null && broken === src;
  const h = hue(title);
  return (
    <div data-live={live} className={`sq-cover relative grid aspect-square place-items-center overflow-hidden ${round ? 'rounded-full' : 'rounded-xl'} ${className}`}
         style={{ background: preset === 'ribs' ? 'linear-gradient(180deg, #0c1c2c, #1b3a52)' : isPlain(preset) ? 'color-mix(in srgb, var(--color-fade) 14%, var(--color-surface))' : `linear-gradient(135deg, hsl(${h} 45% 28%), hsl(${(h + 50) % 360} 55% 18%))` }}>
      {(!src || bad) && <I.Note size={22} className={isPlain(preset) ? 'text-ink-3' : 'text-white/40'} />}
      {src && !bad && <img src={src} alt="" loading={flow ? 'eager' : 'lazy'} decoding={flow ? 'sync' : 'async'} draggable={false} onError={() => setBroken(src)} className="absolute inset-0 size-full object-cover" />}
      {src && !bad && preset === 'cute' && !round && <PixelCanvas src={src} />}
      {src && !bad && preset === 'ribs' && !live && <NegativeCanvas src={src} side={Math.min(500, Number(/^t(\d+)x/.exec(size)?.[1] ?? 300))} />}
      {flow && <Wave flow={flow} src={src} title={title} size={size} live={live} />}
    </div>
  );
}

import { useEffect, useRef, useState } from 'react';
import { artworkSized } from '../lib/models';
import { useDesign } from './design';
import * as I from './icons';
import { ensureFilmFilters } from '../ribs/ornaments';
import { isPlain } from '../lib/design';

const hue = (s: string) => { let h = 0; for (const c of s) h = (h * 31 + c.charCodeAt(0)) % 360; return h; };

/** Creepy cute draws covers as big pixels: the picture shrunk to a few cells and scaled up without smoothing. */
function PixelCanvas({ src, cells = 22 }: { src: string; cells?: number }) {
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

/** A picture with a coloured stand-in while it loads or when there is none. `live`: the playing track (colour, sharp). */
export function Cover({ url, title, size = 't300x300', round = false, live = false, className = '' }: { url: string | null; title: string; size?: string; round?: boolean; live?: boolean; className?: string }) {
  const [bad, setBad] = useState(false);
  const { preset } = useDesign();
  const src = artworkSized(url, size);
  const h = hue(title);
  return (
    <div data-live={live} className={`sq-cover relative grid aspect-square place-items-center overflow-hidden ${round ? 'rounded-full' : 'rounded-xl'} ${className}`}
         style={{ background: preset === 'ribs' ? 'linear-gradient(180deg, #0c1c2c, #1b3a52)' : isPlain(preset) ? 'color-mix(in srgb, var(--color-fade) 14%, var(--color-surface))' : `linear-gradient(135deg, hsl(${h} 45% 28%), hsl(${(h + 50) % 360} 55% 18%))` }}>
      {(!src || bad) && <I.Note size={22} className={isPlain(preset) ? 'text-ink-3' : 'text-white/40'} />}
      {src && !bad && <img src={src} alt="" loading="lazy" decoding="async" draggable={false} onError={() => setBad(true)} className="absolute inset-0 size-full object-cover" />}
      {src && !bad && preset === 'cute' && !round && <PixelCanvas src={src} />}
      {src && !bad && preset === 'ribs' && !live && <NegativeCanvas src={src} side={Math.min(500, Number(/^t(\d+)x/.exec(size)?.[1] ?? 300))} />}
    </div>
  );
}

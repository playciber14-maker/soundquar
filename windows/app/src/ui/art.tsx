import { useEffect, useRef, useState } from 'react';
import { artworkSized } from '../lib/models';
import { useDesign } from './design';
import * as I from './icons';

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

/** A picture with a coloured stand-in while it loads or when there is none. `live`: the playing track (colour, sharp). */
export function Cover({ url, title, size = 't300x300', round = false, live = false, className = '' }: { url: string | null; title: string; size?: string; round?: boolean; live?: boolean; className?: string }) {
  const [bad, setBad] = useState(false);
  const { preset } = useDesign();
  const src = artworkSized(url, size);
  const h = hue(title);
  return (
    <div data-live={live} className={`sq-cover relative grid aspect-square place-items-center overflow-hidden ${round ? 'rounded-full' : 'rounded-xl'} ${className}`}
         style={{ background: `linear-gradient(135deg, hsl(${h} 45% 28%), hsl(${(h + 50) % 360} 55% 18%))` }}>
      {(!src || bad) && <I.Note size={22} className="text-white/40" />}
      {src && !bad && <img src={src} alt="" loading="lazy" decoding="async" draggable={false} onError={() => setBad(true)} className="absolute inset-0 size-full object-cover" />}
      {src && !bad && preset === 'cute' && !round && <PixelCanvas src={src} />}
    </div>
  );
}

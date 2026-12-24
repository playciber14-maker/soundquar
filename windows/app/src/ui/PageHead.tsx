import type { ReactNode } from 'react';
import type { Head, PresetId } from '../lib/design';
import { useDesign } from './design';
import { Sparkle } from './ornaments';

/** The small caption above a page title, set the way the preset sets it (Mac: the `switch` at the top of each page). */
export function Kicker({ preset, text }: { preset: PresetId; text: string }) {
  if (preset === 'gothic') return <div className="font-label text-[11px] tracking-[0.2em] text-ink-3">{text}</div>;
  if (preset === 'cute') return <div className="font-label text-[13px] text-accent-2">{text}</div>;
  if (preset === 'y2k') return <div className="font-label text-[11.5px] font-bold tracking-[0.2em] text-ornament uppercase">✦ {text} ✦</div>;
  if (preset === 'glitch') return <div className="font-label text-[11.5px] font-bold tracking-[0.15em] text-accent uppercase">&gt;&gt; {text}_</div>;
  if (preset === 'ribs') return text ? <div className="text-sm text-ink-3">{text}</div> : null;
  return <div className="text-xs font-semibold tracking-[0.16em] text-ink-2">{text}</div>;
}

/** A page title: blackletter in Gothic, pixels in Creepy cute; Y2K: heavy italic white letters with a navy outline and sparkles
 *  either side; Glitchcore: green and violet copies split apart behind the white title, with a neon glow. */
export function PageTitle({ text, lead, size = 42 }: { text: string; lead?: string; size?: number }) {
  const { preset } = useDesign();
  if (preset === 'y2k') {
    const d = Math.max(2, size / 16), shadow = Array.from({ length: 8 }, (_, i) => `${(Math.cos((i * Math.PI) / 4) * d).toFixed(1)}px ${(Math.sin((i * Math.PI) / 4) * d).toFixed(1)}px 0 var(--color-ornament)`).join(',');
    return (
      <div className="flex min-w-0 items-center gap-3">
        <Sparkle w={size * 0.5} h={size * 0.6} fill="var(--color-ornament)" className="shrink-0" />
        <h1 className="min-w-0 truncate leading-tight" style={{ fontFamily: 'var(--font-display)', fontSize: size * 0.95, fontWeight: 900, fontStyle: 'italic', color: '#fff', textShadow: shadow, padding: `0 ${d}px`, transform: 'skewX(-4deg)' }}>{text}{lead}</h1>
        <Sparkle w={size * 0.5} h={size * 0.6} fill="var(--color-ornament)" className="shrink-0" />
      </div>
    );
  }
  if (preset === 'glitch') {
    return <h1 className="truncate leading-tight" style={{ fontFamily: 'var(--font-title)', fontSize: size, letterSpacing: 1, color: 'var(--color-ink)', textShadow: '-3px 1px 0 #b026ff, 3px -1px 0 #39ff6a, 0 0 12px rgba(176,38,255,.7)' }}>{text}{lead}</h1>;
  }
  const style = preset === 'gothic' ? { fontFamily: 'var(--font-title)', fontSize: size * 1.25, fontWeight: 400 }
    : preset === 'cute' ? { fontFamily: 'var(--font-title)', fontSize: size * 0.95, fontWeight: 600 }
    : preset === 'ribs' ? { fontFamily: 'var(--font-title)', fontSize: size * 1.3, fontWeight: 400 }
    : { fontFamily: 'var(--font-display)', fontSize: size, fontWeight: 700 };
  return (
    <h1 className="truncate leading-tight tracking-tight" style={style}>
      {text}
      {lead && <span className={preset === 'classic' ? 'bg-gradient-to-r from-[#c084fc] to-[#f5d0fe] bg-clip-text text-transparent' : 'text-ink-2'}>{lead}</span>}
    </h1>
  );
}

/** Kicker + title of a page from `pageHead`. */
export function PageHeading({ head, size, children }: { head: Head; size?: number; children?: ReactNode }) {
  const { preset } = useDesign();
  return (
    <div className="min-w-0">
      <Kicker preset={preset} text={head.kicker} />
      <PageTitle text={head.title} lead={head.lead} size={size} />
      {children}
    </div>
  );
}

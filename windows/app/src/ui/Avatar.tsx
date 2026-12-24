import { artworkSized } from '../lib/models';
import { Cover } from './art';
import { useDesign } from './design';
import { AsciiCorners, OrbitRing, Sparkle, Sprite } from './ornaments';
import { pixelPolygon } from '../lib/shapes';
import { FilmClip } from '../ribs/ornaments';

/** The person's picture, framed in the look of the current preset (Mac: PresetAvatar). */
export function Avatar({ url, name, size = 96 }: { url: string | null; name: string; size?: number }) {
  const { preset } = useDesign();
  const pic = url ? artworkSized(url, 't200x200') : null;
  const base = 'shrink-0';
  if (preset === 'gothic') return (
    <div className={`relative ${base}`} style={{ padding: 5, border: '1px solid #595959' }}>
      <div style={{ border: '1px solid #fff', width: size, height: size }}><Cover url={pic} title={name} className="size-full !rounded-none" /></div>
      <AsciiCorners color="#999" />
    </div>
  );
  if (preset === 'cute') return (
    <div className={`relative ${base}`} style={{ width: size, height: size, background: 'var(--color-ornament)', clipPath: pixelPolygon(5), padding: 3 }}>
      <div style={{ clipPath: pixelPolygon(4), width: '100%', height: '100%' }}><Cover url={pic} title={name} className="size-full !rounded-none" /></div>
      <Sprite id="bow" pixel={4} style={{ position: 'absolute', top: -2, left: '50%', transform: 'translateX(-50%)' }} />
    </div>
  );
  if (preset === 'y2k') return (
    <div className={`relative ${base}`} style={{ width: size, height: size }}>
      <div className="pointer-events-none absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 text-ornament/70"><OrbitRing w={size * 1.5} h={size * 0.42} color="var(--color-ornament)" /></div>
      <div className="relative size-full rounded-full" style={{ border: '3px solid var(--color-ornament)', boxShadow: '0 0 0 4px #fff, 0 0 0 7px var(--color-ornament)', overflow: 'hidden' }}><Cover url={pic} title={name} round className="size-full" /></div>
      <Sparkle w={18} h={22} fill="var(--color-accent-2)" style={{ position: 'absolute', right: -6, top: -8 }} />
    </div>
  );
  if (preset === 'ribs') return (
    <div className={`relative ${base}`} style={{ width: size, height: size }}><Cover url={pic} title={name} className="size-full" /><FilmClip style={{ top: -8, left: size / 2 - 13 }} /></div>
  );
  if (preset === 'glitch') return (
    <div className={base} style={{ width: size, height: size, border: '1.5px solid var(--color-accent)', borderRadius: 4, overflow: 'hidden', boxShadow: '0 0 12px color-mix(in srgb, var(--color-accent-2) 80%, transparent)' }}>
      <Cover url={pic} title={name} className="size-full !rounded-none" />
    </div>
  );
  return <div className={base} style={{ width: size, height: size }}><Cover url={pic} title={name} round className="size-full" /></div>;
}

import type { ReactNode } from 'react';
import { PRESETS, fontStack, hex, type PresetId } from '../lib/design';
import { RibsMiniature } from '../ribs/ornaments';
import { HoodEyes, IronCross, Sparkle, Sprite } from './ornaments';

/** The small drawing of how a look of the app looks, 200 x 124. */
export function PresetMiniature({ id, outline, children }: { id: PresetId; outline: string; children?: ReactNode }) {
  const t = PRESETS[id];
  const radius = id === 'gothic' || id === 'glitch' ? 2 : id === 'ribs' ? 4 : 14;
  const titleFont = fontStack(t.fonts.title ?? t.fonts.display, fontStack(t.fonts.body));
  const labelFont = fontStack(t.fonts.label, fontStack(t.fonts.body));
  return (
    <div className="relative h-[124px] w-[200px] overflow-hidden"
      style={{ borderRadius: radius, background: `linear-gradient(135deg, ${hex(t.contentTop)}, ${hex(t.contentBottom)})`, outline, outlineOffset: -1 }}>
      <div className="absolute inset-y-0 left-0 w-9" style={{ background: `linear-gradient(${hex(t.sidebarTop)}, ${hex(t.sidebarBottom)})` }}>
        {[0, 1, 2].map((i) => <div key={i} className="mx-2 mt-3 h-2" style={{ background: i === 0 ? hex(t.accent) : hex(t.divider), borderRadius: Math.min(t.corner, 4) }} />)}
      </div>
      <div className="absolute top-3 left-12 right-3">
        <div style={{ fontFamily: labelFont, fontSize: 8, letterSpacing: 1.6, color: hex(t.textMuted) }}>{id === 'cute' ? 'rawr >_<' : 'SOUNDQUAR'}</div>
        <div style={{ fontFamily: titleFont, fontSize: id === 'gothic' ? 24 : 18, lineHeight: 1.1, color: hex(t.textPrimary), fontWeight: id === 'gothic' ? 400 : 700 }}>SoundQuar</div>
      </div>
      <div className="absolute left-12 bottom-4 flex items-center gap-2">
        <div className="grid h-6 w-6 place-items-center text-[9px]" style={{ background: hex(t.accent), color: hex(t.onAccent), borderRadius: Math.min(t.corner, 12) }}>▶</div>
        <div className="h-2 w-14" style={{ background: hex(t.surface), border: `1px solid ${hex(t.divider)}`, borderRadius: Math.min(t.corner, 6) }} />
      </div>
      <div className="absolute right-3 bottom-3">
        {id === 'gothic' && <IronCross w={26} fill="#fff" />}
        {id === 'cute' && <Sprite id="bunny" pixel={2.4} />}
        {id === 'y2k' && <Sparkle w={16} h={20} fill="#ff8ad8" />}
        {id === 'glitch' && <HoodEyes size={26} />}
      </div>
      {id === 'ribs' && <RibsMiniature />}
      {children}
    </div>
  );
}

/** A preset in Settings: a small drawing of how it looks, its name and a short description (Mac: PresetCard). */
export function PresetCard({ id, selected, onSelect }: { id: PresetId; selected: boolean; onSelect: () => void }) {
  const t = PRESETS[id];
  return (
    <button type="button" onClick={onSelect} aria-pressed={selected} className="group w-[200px] text-left transition-transform hover:scale-[1.02]">
      <PresetMiniature id={id} outline={selected ? '2.5px solid var(--color-accent)' : '1px solid color-mix(in srgb, var(--color-fade) 18%, transparent)'}>
        {selected && <span className="absolute top-2 right-2 grid size-5 place-items-center rounded-full bg-accent text-[10px] font-bold text-on-accent">✓</span>}
      </PresetMiniature>
      <div className="mt-2 text-sm font-semibold text-ink">{t.title}</div>
      <div className="w-[200px] text-[11.5px] text-ink-3">{t.blurb}</div>
    </button>
  );
}

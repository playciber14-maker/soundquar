import { motion } from 'motion/react';
import type { ReactNode } from 'react';
import { PAGE_TITLES, type Page } from './nav';
import { useDesign } from './design';
import { BrandMark, Sparkle, Sprite } from './ornaments';
import * as I from './icons';
import { shapeOf } from '../lib/design';

/** The side menu is a narrow rail of icons (72 px); hovering it slides the labels out over the page, the page does not move
 *  (Mac: SidebarView). */
export const RAIL_WIDTH = 72;

interface ItemProps { label: string; icon: ReactNode; active?: boolean; onClick: () => void }

function Item({ label, icon, active = false, onClick }: ItemProps) {
  const { preset } = useDesign();
  return (
    <button type="button" onClick={onClick} aria-current={active ? 'page' : undefined} title={label} aria-label={label}
      className={`sq-nav relative flex h-11 w-full items-center gap-3.5 rounded-xl px-3 text-left text-sm font-medium transition-colors ${active ? 'text-ink' : 'text-ink-2 hover:bg-fade/5 hover:text-ink'}`}>
      {active && <motion.span layoutId="nav-pill" className="sq-nav-pill absolute inset-0 rounded-xl bg-accent/25 ring-1 ring-accent/40" transition={{ type: 'spring', stiffness: 500, damping: 40 }} />}
      {active && preset === 'cute' && <Sprite id="heart" pixel={1.6} className="absolute -left-2.5" />}
      <span className="relative grid w-6 shrink-0 place-items-center">{icon}</span>
      <span className="sq-rail-label relative flex flex-1 items-center justify-between whitespace-nowrap">
        {label}
        {active && preset === 'gothic' && <span className="font-label">†</span>}
        {active && preset === 'y2k' && <Sparkle w={11} h={14} fill="#fff" />}
        {active && preset === 'glitch' && <span className="font-label text-xs font-bold">&lt;&lt;</span>}
      </span>
    </button>
  );
}

export function Sidebar({ page, onGo, onSearch }: { page: Page; onGo: (p: Page) => void; onSearch: () => void }) {
  const { preset } = useDesign();
  return (
    <div className="relative z-20 shrink-0" style={{ width: RAIL_WIDTH }}>
      <nav aria-label="Разделы" className="sq-rail absolute inset-y-0 left-0 flex flex-col gap-1 overflow-hidden bg-gradient-to-b from-side-top to-side-bottom px-3 pt-4 pb-3">
        <div className="mb-4 flex h-9 items-center gap-3 pl-1.5">
          {shapeOf(preset) === 'classic'
            ? <span className="grid size-[34px] shrink-0 place-items-center rounded-[9px] bg-accent text-on-accent"><I.Note size={18} /></span>
            : <span className="shrink-0"><BrandMark preset={preset} size={34} /></span>}
          <span className="sq-rail-label whitespace-nowrap" style={preset === 'gothic' ? { fontFamily: 'var(--font-title)', fontSize: 24, fontWeight: 400 } : { fontFamily: 'var(--font-display)', fontSize: 17, fontWeight: 600, fontStyle: preset === 'y2k' ? 'italic' : 'normal' }}>SoundQuar</span>
        </div>
        <Item label={PAGE_TITLES.home} icon={<I.Home size={18} />} active={page === 'home'} onClick={() => onGo('home')} />
        <Item label="Поиск" icon={<I.Search size={18} />} onClick={onSearch} />
        <Item label={PAGE_TITLES.catalog} icon={<I.Compass size={18} />} active={page === 'catalog'} onClick={() => onGo('catalog')} />
        <Item label={PAGE_TITLES.library} icon={<I.Library size={18} />} active={page === 'library'} onClick={() => onGo('library')} />
        <div className="relative my-1 flex h-[30px] items-center">
          <span className="sq-rail-line absolute left-3.5 h-px w-5 bg-line" />
          <span className="sq-rail-label font-label pl-3.5 text-[11px] tracking-[0.16em] whitespace-nowrap text-ink-3" style={preset === 'ribs' ? { fontSize: 14, letterSpacing: 0 } : undefined}>{preset === 'ribs' ? 'Быстрый доступ' : 'БЫСТРЫЙ ДОСТУП'}</span>
        </div>
        <Item label={PAGE_TITLES.history} icon={<I.History size={18} />} active={page === 'history'} onClick={() => onGo('history')} />
        <div className="flex-1" />
        <Item label="Профиль" icon={<I.User size={18} />} onClick={() => onGo('library')} />
        <Item label={PAGE_TITLES.settings} icon={<I.Gear size={18} />} active={page === 'settings'} onClick={() => onGo('settings')} />
      </nav>
    </div>
  );
}

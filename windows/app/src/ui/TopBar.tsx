import { useState, type RefObject } from 'react';
import { normalizeInput } from '../lib/player';
import type { PlayerStore } from '../lib/store';
import { useDesign } from './design';
import * as I from './icons';
import type { UpdateModel } from '../lib/update';
import { UpdatePill } from './UpdatePill';
import { shapeOf } from '../lib/design';

const PROMPTS = { gothic: 'ПОИСК ▸ трек, артист, альбом', cute: 'кого слушаем? >_<', y2k: '✦ что хочешь послушать? ✦', glitch: '> поиск_', ribs: 'Трек, артист или ссылка', classic: 'Что хочешь послушать?' } as const;

/** Back, forward, reload, the search field (Ctrl+K), the update button (only when there is one) and upload (Mac: TopBarView). A SoundCloud address typed in the field plays;
 *  anything else is searched in the Catalog. */
export function TopBar({ store, canBack, canForward, onBack, onForward, onReload, onSearch, onUpload, inputRef, updates }: {
  store: PlayerStore; canBack: boolean; canForward: boolean; onBack: () => void; onForward: () => void; onReload: () => void;
  onSearch: (query: string) => void; onUpload: () => void; inputRef: RefObject<HTMLInputElement | null>; updates: UpdateModel;
}) {
  const { preset } = useDesign();
  const [text, setText] = useState('');
  const btn = (label: string, on: boolean, fn: () => void, icon: React.ReactNode) => (
    <button type="button" aria-label={label} title={label} disabled={!on} onClick={fn}
      className="sq-nav grid size-[34px] place-items-center rounded-full text-ink-2 transition-colors enabled:hover:bg-fade/5 enabled:hover:text-ink disabled:opacity-35">{icon}</button>
  );
  const submit = () => {
    const q = text.trim();
    if (!q) return;
    if (normalizeInput(q)) { if (store.playInput(q)) setText(''); return; }
    onSearch(q);
  };
  return (
    <header className="sq-topbar relative z-[2] flex h-[54px] shrink-0 items-center gap-1.5 px-[18px]">
      {btn('Назад', canBack, onBack, <I.Back size={16} />)}
      {btn('Вперёд', canForward, onForward, <I.Forward size={16} />)}
      {btn('Обновить', true, onReload, <I.Refresh size={16} />)}
      <div className="min-w-3 flex-1" />
      <form className="sq-search flex h-[38px] w-full max-w-[620px] items-center gap-2.5 px-3.5" onSubmit={(e) => { e.preventDefault(); submit(); }}>
        <I.Search size={16} className="shrink-0 text-ink-3" />
        <input ref={inputRef} value={text} onChange={(e) => setText(e.target.value)} spellCheck={false} placeholder={PROMPTS[shapeOf(preset)]}
          aria-label="Поиск или адрес трека SoundCloud" className="min-w-0 flex-1 bg-transparent text-sm text-ink outline-none placeholder:text-ink-3" style={preset === 'gothic' ? { fontFamily: 'var(--font-label)', fontSize: 13 } : undefined} />
        <kbd className="font-label shrink-0 rounded-full bg-fade/5 px-2 py-0.5 text-[11px] text-ink-3">Ctrl K</kbd>
      </form>
      <div className="min-w-3 flex-1" />
      <UpdatePill updates={updates} isPlaying={() => store.getClock().playing} />
      {btn('Загрузить трек', true, onUpload, <I.Upload size={16} />)}
      {preset === 'gothic' && <span aria-hidden className="font-label pointer-events-none absolute inset-x-0 bottom-0 overflow-hidden text-[9px] leading-none whitespace-nowrap text-[#4d4d4d]">{'· '.repeat(200)}</span>}
    </header>
  );
}

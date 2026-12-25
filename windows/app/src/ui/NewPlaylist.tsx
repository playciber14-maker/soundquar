// The card "Новый плейлист" (0.14.0; Mac: NewPlaylistOverlay): a name, closed or open, and the track that goes in first.
import { useEffect, useId, useRef, useSyncExternalStore } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import type { PlaylistBook } from '../lib/playlist-book';
import { shapeOf } from '../lib/design';
import { Cover } from './art';
import { useDesign } from './design';
import * as I from './icons';
import { PageTitle } from './PageHead';

export function NewPlaylistOverlay({ book }: { book: PlaylistBook }) {
  const v = useSyncExternalStore(book.subscribe, book.getView);
  const reduce = useReducedMotion();
  const { tokens } = useDesign();
  return (
    <AnimatePresence>
      {v.draft && (
        <motion.div key="new-playlist" className="absolute inset-0 z-50 grid place-items-center overflow-y-auto p-4" style={{ background: `rgba(0,0,0,${tokens.light ? 0.3 : 0.55})` }}
          initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.16 }}
          onPointerDown={(e) => { if (e.target === e.currentTarget) book.closeDraft(); }}>
          <motion.div className="w-full max-w-[440px]" initial={reduce ? false : { scale: 0.95 }} animate={{ scale: 1 }} exit={reduce ? undefined : { scale: 0.97 }} transition={{ duration: 0.18, ease: [0.23, 1, 0.32, 1] }}>
            <NewPlaylistCard book={book} />
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}

function NewPlaylistCard({ book }: { book: PlaylistBook }) {
  const now = useSyncExternalStore(book.subscribe, book.getView).draft, last = useRef(now);
  if (now) last.current = now;
  const d = now ?? last.current;                             // on its way out the card keeps what it showed
  const { preset, tokens } = useDesign(), shape = shapeOf(preset), id = useId();
  const card = useRef<HTMLFormElement>(null), name = useRef<HTMLInputElement>(null);
  // Esc closes the card and nothing under it; Tab stays inside; the focus goes back where it was
  useEffect(() => {
    const before = document.activeElement as HTMLElement | null;
    name.current?.focus();
    const key = (e: KeyboardEvent) => {
      if (e.isComposing) return;
      if (e.key === 'Escape') { e.preventDefault(); e.stopImmediatePropagation(); book.closeDraft(); }
      if (e.key === 'Tab') {
        const all = [...(card.current?.querySelectorAll<HTMLElement>('input, button:not([tabindex="-1"])') ?? [])].filter((x) => !(x as HTMLButtonElement).disabled);
        const i = all.indexOf(document.activeElement as HTMLElement);
        if (all.length && (i < 0 || (e.shiftKey ? i === 0 : i === all.length - 1))) { e.preventDefault(); all[e.shiftKey ? all.length - 1 : 0].focus(); }
      }
    };
    window.addEventListener('keydown', key, true);
    return () => { window.removeEventListener('keydown', key, true); if (before?.isConnected) before.focus({ preventScroll: true }); };
  }, [book]);
  const failed = d?.error ?? null;
  useEffect(() => { if (failed) name.current?.focus(); }, [failed]);
  if (!d) return null;
  const round = shape === 'classic' || shape === 'y2k' ? 12 : shape === 'ribs' ? 3 : 0;
  const choice = (title: string, icon: React.ReactNode, value: boolean) => {
    const on = d.isPrivate === value;
    return (
      <button type="button" role="radio" aria-checked={on} tabIndex={on ? 0 : -1} disabled={d.saving} onClick={() => book.setPrivate(value)}
        onKeyDown={(e) => {
          if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'].includes(e.key)) return;
          e.preventDefault(); book.setPrivate(!value);
          const other = (e.currentTarget.nextElementSibling ?? e.currentTarget.previousElementSibling) as HTMLElement | null;
          other?.focus();
        }}
        className={`flex h-[42px] min-w-0 flex-1 items-center gap-2 px-3 text-sm font-semibold transition-colors ${on ? 'text-ink' : 'text-ink-2 hover:text-ink'}`}
        style={{ borderRadius: round, border: `${on ? 1.5 : 1}px solid var(${on ? '--color-accent' : '--color-line'})`, background: on ? 'color-mix(in srgb, var(--color-fade) 8%, transparent)' : undefined }}>
        {icon}<span className="flex-1 truncate text-left">{title}</span>
        {on ? <I.Checked size={16} className="shrink-0 text-accent" /> : <I.Unchecked size={16} className="shrink-0 text-ink-3" />}
      </button>
    );
  };
  return (
    <form ref={card} role="dialog" aria-modal="true" aria-labelledby={`${id}t`} className="sq-panel sq-solid flex flex-col gap-[18px] p-[26px] shadow-[0_24px_60px_rgba(0,0,0,.45)]"
      onSubmit={(e) => { e.preventDefault(); void book.create(); }}>
      <div id={`${id}t`}><PageTitle text="Новый плейлист" size={26} /></div>
      <div className="flex flex-col gap-2">
        <input ref={name} type="text" value={d.title} readOnly={d.saving} placeholder="Название" aria-label="Название" aria-invalid={!!d.error} aria-describedby={d.error ? `${id}e` : undefined} spellCheck={false} autoComplete="off"
          onChange={(e) => book.setTitle(e.target.value)}
          className="h-[42px] w-full border border-line bg-fade/6 px-3.5 text-[15px] text-ink outline-none placeholder:text-ink-3 focus:border-accent" style={{ borderRadius: round }} />
        {d.error && <p id={`${id}e`} role="alert" className="text-[13px] leading-snug" style={{ color: tokens.light ? '#b3261e' : '#ff9d97' }}>{d.error}</p>}
      </div>
      <div className="flex flex-col gap-2">
        <div role="radiogroup" aria-label="Кому виден" className="flex gap-2">
          {choice('Закрытый', <I.Lock size={15} className="shrink-0" />, true)}
          {choice('Открытый', <I.Globe size={15} className="shrink-0" />, false)}
        </div>
        <p className="text-[13px] text-ink-3">{d.isPrivate ? 'Виден только тебе и тем, кому ты дашь ссылку.' : 'Виден всем в твоём профиле SoundCloud.'}</p>
      </div>
      {d.track && (
        <div className="flex min-w-0 items-center gap-2.5">
          <Cover url={d.track.artworkUrl ?? d.track.artistAvatarUrl} title={d.track.title} size="t120x120" className="size-10 shrink-0 !rounded-lg" />
          <div className="min-w-0"><div className="truncate text-sm font-semibold">{d.track.title}</div><div className="text-xs text-ink-3">Будет в нём первым</div></div>
        </div>
      )}
      <div className="flex justify-end gap-2.5">
        <button type="button" disabled={d.saving} onClick={() => book.closeDraft()} className="sq-btn sq-btn-ghost px-5 py-2.5 text-sm">Отмена</button>
        <button type="submit" disabled={d.saving} className="sq-btn sq-btn-primary px-6 py-2.5 text-sm">{d.saving ? 'Создаю…' : 'Создать'}</button>
      </div>
    </form>
  );
}

/** "Новый плейлист" above the own playlists of the Library. */
export const NewPlaylistButton = ({ book }: { book: PlaylistBook }) => (
  <button type="button" onClick={() => book.openDraft()} className="sq-btn sq-btn-ghost shrink-0 px-4 py-2 text-sm whitespace-nowrap"><I.Plus size={16} />Новый плейлист</button>
);

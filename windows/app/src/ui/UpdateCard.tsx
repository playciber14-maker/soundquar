// "Вышла версия X.Y.Z" over any page, by the menu above the player (0.16.0; Mac: Shell/UpdateCard.swift). It slides out from the
// left and leaves only when asked to; the button in the top bar stays. Nothing is installed without pressing the button.
import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore, type ReactNode } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import { hex, shapeOf } from '../lib/design';
import { newsOf, type UpdateModel, type UpdateOffer, type UpdateView } from '../lib/update';
import { RIBS } from '../ribs/film';
import { QUEUE_PLACE } from '../ribs/Queue';
import { FilmClip, HandText } from '../ribs/things';
import { useDesign } from './design';
import * as I from './icons';
import { BrandMark } from './ornaments';

/** Its place. It waits while the big screen is open (`hidden`). */
export function UpdateSlot({ updates, isPlaying, bar, hidden }: { updates: UpdateModel; isPlaying: () => boolean; bar: boolean; hidden: boolean }) {
  const u = useSyncExternalStore(updates.subscribe, updates.getView), film = useDesign().preset === 'ribs', still = useReducedMotion();
  const offer = u.card && !hidden ? u.offer : null;
  return (
    <>
      <span role="status" className="sr-only">{offer ? `Вышла новая версия SoundQuar, ${offer.version}` : ''}</span>
      <AnimatePresence>
        {offer && (
          <motion.div key={offer.version} initial={still ? { opacity: 0 } : { opacity: 0, x: -430 }} animate={{ opacity: 1, x: 0 }} exit={still ? { opacity: 0 } : { opacity: 0, x: -430 }} transition={{ type: 'spring', stiffness: 195, damping: 23 }}
            className="pointer-events-none absolute top-16 left-[22px] z-[19] flex w-[min(372px,calc(100%-44px))] items-end" style={{ bottom: !bar ? 24 : film ? QUEUE_PLACE.bottom : 150 }}>
            <UpdateCard updates={updates} u={u} offer={offer} isPlaying={isPlaying} />
          </motion.div>
        )}
      </AnimatePresence>
    </>
  );
}

/** What is new; a long list scrolls and fades at its lower edge. */
function News({ text }: { text: string }) {
  const ref = useRef<HTMLDivElement>(null), [long, setLong] = useState(false);
  useLayoutEffect(() => { const e = ref.current!; setLong(e.scrollHeight > e.clientHeight + 1); }, [text]);
  return (
    <div ref={ref} tabIndex={long ? 0 : undefined} className="min-h-0 shrink overflow-y-auto whitespace-pre-wrap outline-offset-4 select-text" data-long={long || undefined}
      style={{ maxHeight: 148, paddingBottom: long ? 14 : 0, maskImage: long ? 'linear-gradient(180deg, #000 88%, transparent)' : undefined }}>{text}</div>
  );
}

function UpdateCard({ updates, u, offer, isPlaying }: { updates: UpdateModel; u: UpdateView; offer: UpdateOffer; isPlaying: () => boolean }) {
  const { preset } = useDesign(), look = shapeOf(preset), film = look === 'ribs', ph = u.phase;
  const [confirm, setConfirm] = useState(false);
  useEffect(() => setConfirm(false), [ph.kind]);
  const title = `Вышла версия ${offer.version}`, news = newsOf(offer.notes), soft = film ? hex(RIBS.onFilmSoft) : 'var(--color-ink-2)';
  const small = film ? 'text-[15.5px] leading-[1.3]' : 'text-[12.5px] leading-snug';
  const go = () => { if (isPlaying()) setConfirm(true); else void updates.install(); };
  const buttons = (yes: string, does: () => void, no: string, leaves: () => void) => (
    <div className="flex shrink-0 gap-2.5">
      <button type="button" onClick={does} className={film ? 'h-[42px] rounded-[3px] px-5 text-[18px] font-semibold text-white transition-transform active:scale-[.97]' : 'sq-btn sq-btn-primary px-5 py-2.5 text-sm font-semibold'} style={film ? { background: hex(RIBS.pencil) } : undefined}>{yes}</button>
      <button type="button" onClick={leaves} className={film ? 'sq-film-btn h-[42px] px-3 text-[16px] font-semibold' : 'sq-btn sq-btn-ghost px-5 py-2.5 text-sm font-semibold'}>{no}</button>
    </div>
  );
  const progress = (text: string, part: number | null): ReactNode => (
    <div className="flex shrink-0 flex-col gap-2 pb-1" role="progressbar" aria-label={text} aria-valuemin={0} aria-valuemax={100} aria-valuenow={part === null ? undefined : Math.round(part * 100)}>
      <span className={small}>{text}</span>
      <span className="block h-1 overflow-hidden" style={{ borderRadius: look === 'classic' || look === 'y2k' ? 2 : 0, background: film ? 'rgba(255,255,255,.14)' : 'color-mix(in srgb, var(--color-fade) 12%, transparent)' }}>
        <span className={`block h-full transition-[width] ${part === null ? 'animate-pulse' : ''}`} style={{ width: part === null ? '30%' : `${Math.max(2, part * 100)}%`, background: film ? '#e2483a' : 'var(--color-accent)' }} />
      </span>
    </div>
  );
  return (
    <section aria-label={title} className={`sq-eq pointer-events-auto relative flex max-h-full w-full flex-col ${film ? 'sq-queue-film mt-[9px] gap-3 p-5' : 'sq-panel sq-solid gap-3 p-[18px]'}`} style={film ? { color: hex(RIBS.onFilm) } : undefined}>
      {film && <>
        <span aria-hidden className="sq-film-shadow absolute inset-0 rounded-[6px]" style={{ background: 'linear-gradient(90deg, #071220, #0c1d2e 40%, #0a1826)' }} />
        <FilmClip style={{ left: 'calc(50% - 13px)', top: -7 }} />
      </>}
      <div className="relative flex shrink-0 items-center gap-3">
        {look === 'classic' ? <span aria-hidden className="grid size-10 shrink-0 place-items-center rounded-[11px] bg-accent text-on-accent"><I.Note size={21} /></span> : <span aria-hidden className="shrink-0"><BrandMark preset={preset} size={40} /></span>}
        <div className="min-w-0">
          {film ? <h2><HandText text={title} size={30} width={270} color={hex(RIBS.litTitle)} style={{ lineHeight: 1.15 }} /></h2>
            : <h2 className={`truncate leading-tight font-semibold ${look === 'gothic' ? 'text-[16px] uppercase' : 'text-[18px]'}`} style={{ fontFamily: 'var(--font-display)' }}>{title}</h2>}
          <div className={small} style={{ color: soft }}>Сейчас стоит {u.current}</div>
        </div>
      </div>
      {news && <div className={`relative flex min-h-0 flex-col ${film ? 'text-[16px] leading-[1.35]' : 'text-[13px] leading-[1.45] text-ink-2'}`}><News text={news} /></div>}
      <div className="relative flex shrink-0 flex-col gap-3">
        {ph.kind === 'downloading' ? progress(ph.fraction === null ? 'Загрузка обновления…' : `Загрузка ${Math.round(ph.fraction * 100)}%`, ph.fraction)
          : ph.kind === 'installing' ? progress('Устанавливаю, приложение сейчас перезапустится…', 1)
          : confirm ? <><p role="status" className={small}>Музыка остановится, приложение перезапустится.</p>{buttons('Обновить', () => { setConfirm(false); void updates.install(); }, 'Отмена', () => setConfirm(false))}</>
          : <>{ph.kind === 'failed' && <p role="alert" className={film ? small : `${small} text-red-300`} style={film ? { color: hex(RIBS.litTitle) } : undefined}>{ph.message}</p>}
            {buttons(ph.kind === 'failed' ? 'Повторить' : 'Обновить', go, 'Позже', () => updates.later())}</>}
      </div>
    </section>
  );
}

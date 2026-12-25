// The queue of "На рёбрах" (Mac: Pages/Ribs/RibsQueue.swift): a dark film with a spine, every track is a vertebra, the playing one is
// lit. What the queue does (drag, keys, which rows are drawn) stays in ui/QueuePanel.tsx.
import { useLayoutEffect, useRef, type KeyboardEvent, type PointerEvent, type ReactNode } from 'react';
import { hex } from '../lib/design';
import type { Track } from '../lib/models';
import type { QueueEntry } from '../lib/native/queue';
import { formatTime } from '../lib/player';
import * as I from '../ui/icons';
import { useTrackMenu } from '../ui/TrackMenu';
import { RIBS } from './film';
import { useMoves } from './motion';
import { form } from './plural';
import { develop, keyOf } from './still';
import { FilmClip, HandText, useUrl } from './things';

export const QUEUE_PLACE = { right: 30, bottom: 136, top: 64, width: 460, height: 712 };
const BRIGHT = hex(RIBS.onFilm), SOFT = hex(RIBS.onFilmSoft);

export function QueueFilm({ count, onClear, onClose, children }: { count: number; onClear: () => void; onClose: () => void; children: ReactNode }) {
  const word = form(count, 'трек', 'трека', 'треков');
  return (
    <section aria-label="Очередь" className="sq-queue-film pointer-events-auto relative mt-[9px] flex w-full flex-col" style={{ maxHeight: `min(${QUEUE_PLACE.height}px, calc(100% - 9px))`, color: BRIGHT }}>
      <span aria-hidden className="sq-film-shadow absolute inset-0 rounded-[6px]" style={{ background: 'linear-gradient(90deg, #071220, #0c1d2e 24%, #0a1826)' }} />
      {['13.5%', '83%'].map((x) => <FilmClip key={x} style={{ left: x, top: -7 }} />)}
      <header className="relative flex h-[66px] shrink-0 items-center gap-0.5 pr-2 pl-6">
        <div className="flex min-w-0 flex-1 items-baseline gap-3 whitespace-nowrap"><h2 className="text-[24px] font-semibold">Очередь</h2><span className="truncate text-[16px]" style={{ color: SOFT }}>{count === 0 ? 'Дальше пусто' : count > 999 ? `${count} ${word}` : `Далее: ${count} ${word}`}</span></div>
        <button type="button" onClick={onClear} disabled={count === 0} title="Убрать всё, что ждёт после текущего трека" className="sq-film-btn h-8 px-2 text-[15.5px] font-semibold whitespace-nowrap disabled:opacity-45">Очистить следующее</button>
        <button type="button" onClick={onClose} aria-label="Закрыть очередь (Esc)" title="Закрыть очередь (Esc)" className="sq-film-btn grid h-8 w-[30px] shrink-0 place-items-center"><I.Close size={15} /></button>
      </header>
      {children}
    </section>
  );
}
export const FilmNote = ({ children, className = '' }: { children: ReactNode; className?: string }) => <div className={`py-1.5 pr-3 pl-[85px] text-[15px] leading-[1.3] ${className}`} style={{ color: SOFT }}>{children}</div>;

/** When the next track of the queue begins to play, its vertebra moves up into the place of the last one. */
export function SpineMoves({ current, next, row, children }: { current: string | number | undefined; next: string | number | undefined; row: number; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null), was = useRef({ current, next }), { on } = useMoves();
  useLayoutEffect(() => {
    const w = was.current;
    was.current = { current, next };
    if (on && current !== w.current && current !== undefined && current === w.next) ref.current?.animate([{ transform: `translateY(${row}px)` }, { transform: 'none' }], { duration: 420, easing: 'cubic-bezier(.77, 0, .175, 1)' });
  }, [current, next, row, on]);
  return <div ref={ref}>{children}</div>;
}

export function QueueVertebra({ entry, current = false, dragging = false, onPlay, onRemove, onMove, onGrab }: {
  entry: QueueEntry<Track>; current?: boolean; dragging?: boolean; onPlay?: () => void; onRemove?: () => void; onMove?: (by: number) => void; onGrab?: (e: PointerEvent) => void;
}) {
  const t = entry.track, title = t.title || 'Без названия', tint = current ? 'red' : 'film', bone = useUrl(keyOf(['vert'], tint, 'light'), () => develop(['vert'], tint, 'light'));
  const menu = useTrackMenu(t);
  const keys = (e: KeyboardEvent) => { if (e.altKey && (e.key === 'ArrowUp' || e.key === 'ArrowDown') && onMove) { e.preventDefault(); onMove(e.key === 'ArrowUp' ? -1 : 1); } };
  return (
    <div {...menu} className="sq-vertebra group relative flex h-[52px] items-center gap-[11px] pr-3" data-current={current || undefined} data-dragging={dragging || undefined}>
      <span aria-hidden title={onGrab ? 'Перетащить' : undefined} onPointerDown={onGrab ? (e) => { e.preventDefault(); onGrab(e); } : undefined} className={`grid h-full w-[74px] shrink-0 touch-none place-items-center ${onGrab ? 'cursor-grab active:cursor-grabbing' : ''}`}>
        {bone && <img alt="" draggable={false} src={bone} width={74} height={39.67} className="block max-w-none" />}
      </span>
      <button type="button" aria-disabled={current} onClick={onPlay} onKeyDown={keys} title={current ? undefined : 'Играть сейчас (Alt+↑/↓: переставить)'} aria-label={current ? `Сейчас играет: ${title}, ${t.artist}` : `Играть сейчас: ${title}, ${t.artist}`}
        className="flex h-full min-w-0 flex-1 items-center gap-3 text-left aria-disabled:cursor-default">
        <span className="min-w-0 flex-1">
          {current ? <HandText text={title} size={29} width={300} color={hex(RIBS.litTitle)} style={{ lineHeight: 1.08 }} /> : <span className="block truncate text-[17px] leading-[21px] font-semibold">{title}</span>}
          <span className="block truncate text-[15px] leading-[18px]" style={{ color: SOFT }}>{t.artist}</span>
        </span>
        {entry.queued && !current && <span className="shrink-0 text-[15px]" style={{ color: '#f3be5b' }}>добавлено</span>}
      </button>
      <span className={`min-w-[34px] shrink-0 text-right text-[16px] tabular-nums ${onRemove ? 'group-focus-within:hidden group-hover:hidden' : ''}`}>{formatTime(t.durationMs / 1000)}</span>
      {onRemove && <button type="button" aria-label={`Убрать из очереди: ${title}`} title="Убрать из очереди" onClick={onRemove} className="sq-film-btn hidden h-8 w-[34px] shrink-0 place-items-center group-focus-within:grid group-hover:grid"><I.Close size={13} /></button>}
    </div>
  );
}

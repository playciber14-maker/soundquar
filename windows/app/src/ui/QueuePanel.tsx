// The queue screen (0.9.1): what plays now and what comes next, above the player bar on the right. A click plays a track, ×
// takes it out, the dots on the left drag it (or Alt+↑/↓ moves it). A long list draws only the rows in sight.
// Also "Play next" / "Add to queue": the menu of a track (right click, or the menu key on a focused track).
import { createContext, useContext, useEffect, useMemo, useRef, useState, useSyncExternalStore, type ReactNode } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import type { PlayerStore } from '../lib/store';
import type { Track } from '../lib/models';
import { formatTime } from '../lib/player';
import { QUEUE_TAIL_TEXT, queueTail, type QueueEntry } from '../lib/native/queue';
import { dropTarget, queueItems, upcomingLabel, visibleRange } from '../lib/queueView';
import { Cover } from './art';
import { Panel } from './common';
import { useDesign } from './design';
import * as I from './icons';
import { FilmNote, QUEUE_PLACE, QueueFilm, QueueVertebra, SpineMoves } from '../ribs/Queue';

export const QUEUE_ROW = 52;

// ---- the menu of a track ("Play next", "Add to queue") --------------------------------------------------------------
type OpenMenu = (t: Track, x: number, y: number) => void;
const TrackMenuContext = createContext<OpenMenu | null>(null);

/** Props for a track's button: right click (or the menu key) opens "Play next" / "Add to queue". */
export function useTrackMenu(t: Track) {
  const open = useContext(TrackMenuContext);
  return open ? {
    onContextMenu: (e: React.MouseEvent) => {
      e.preventDefault();
      const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
      // the menu key gives no pointer place: the menu opens at the track
      const x = e.clientX || r.left + 24, y = e.clientY || r.top + r.height / 2;
      open(t, x, y);
    },
  } : {};
}

export function TrackMenuProvider({ store, children }: { store: PlayerStore; children: ReactNode }) {
  const [menu, setMenu] = useState<{ t: Track; x: number; y: number } | null>(null);
  const open = useMemo<OpenMenu>(() => (t, x, y) => setMenu({ t, x, y }), []);
  return (
    <TrackMenuContext.Provider value={open}>
      {children}
      <AnimatePresence>{menu && <TrackMenu key={`${menu.t.id}:${menu.x}:${menu.y}`} store={store} {...menu} onClose={() => setMenu(null)} />}</AnimatePresence>
    </TrackMenuContext.Provider>
  );
}

function TrackMenu({ store, t, x, y, onClose }: { store: PlayerStore; t: Track; x: number; y: number; onClose: () => void }) {
  const box = useRef<HTMLDivElement>(null);
  const first = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    first.current?.focus();
    const away = (e: PointerEvent) => { if (!box.current?.contains(e.target as Node)) onClose(); };
    const key = (e: KeyboardEvent) => {
      if (e.key === 'Escape') { e.stopImmediatePropagation(); onClose(); }
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        const items = [...(box.current?.querySelectorAll('button') ?? [])];
        const i = items.indexOf(document.activeElement as HTMLButtonElement);
        items[(i + (e.key === 'ArrowDown' ? 1 : items.length - 1)) % items.length]?.focus();
        e.preventDefault();
      }
    };
    const gone = () => onClose();
    document.addEventListener('pointerdown', away, true);
    window.addEventListener('keydown', key, true);
    window.addEventListener('blur', gone);
    window.addEventListener('resize', gone);
    return () => {
      document.removeEventListener('pointerdown', away, true);
      window.removeEventListener('keydown', key, true);
      window.removeEventListener('blur', gone);
      window.removeEventListener('resize', gone);
    };
  }, [onClose]);
  const W = 220, H = 96;
  const left = Math.max(8, Math.min(x, window.innerWidth - W - 8)), top = Math.max(8, Math.min(y, window.innerHeight - H - 8));
  const pick = (next: boolean) => { store.enqueue(t, next); onClose(); };
  const item = 'flex w-full items-center gap-2.5 rounded-lg px-3 py-2 text-left text-sm text-ink hover:bg-fade/10 focus-visible:bg-fade/10 focus-visible:outline-none';
  return (
    <motion.div ref={box} role="menu" aria-label={`Трек «${t.title}»`} initial={{ opacity: 0, scale: 0.97 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.1 }}
      className="fixed z-[60] rounded-xl border border-line bg-surface p-1 shadow-[0_10px_30px_rgba(0,0,0,.35)]" style={{ left, top, width: W }}>
      <button ref={first} type="button" role="menuitem" className={item} onClick={() => pick(true)}><I.Next size={15} fill />Играть следующим</button>
      <button type="button" role="menuitem" className={item} onClick={() => pick(false)}><I.QueueList size={15} />В очередь</button>
    </motion.div>
  );
}

// ---- the queue screen ----------------------------------------------------------------------------------------------
function useQueue(s: PlayerStore) { return useSyncExternalStore(s.subscribeQueue, s.getQueue); }

export function QueuePanel({ store: s }: { store: PlayerStore }) {
  const v = useSyncExternalStore(s.subscribeView, s.getView);
  const ribs = useDesign().preset === 'ribs', P = QUEUE_PLACE;
  return (
    <AnimatePresence>
      {v.queueOpen && v.hasTrack && (
        <motion.div key="queue" initial={{ opacity: 0, y: 14 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 14 }} transition={{ duration: 0.16 }}
          className="pointer-events-none absolute right-[22px] bottom-[150px] z-20 flex w-[min(384px,calc(100%-44px))] items-end justify-end" style={ribs ? { top: P.top, right: P.right, bottom: P.bottom, width: `min(${P.width}px, calc(100% - 60px))` } : { top: 64 }}>
          <QueueCard s={s} />
        </motion.div>
      )}
    </AnimatePresence>
  );
}

function QueueCard({ s }: { s: PlayerStore }) {
  const q = useQueue(s);
  const { preset } = useDesign();
  const items = useMemo(() => queueItems(q), [q]);
  const scroller = useRef<HTMLDivElement>(null);
  const [scroll, setScroll] = useState({ top: 0, height: 400 });
  const [drag, setDrag] = useState<{ from: number; item: number; y: number; to: number } | null>(null);
  const dragRef = useRef(drag);
  dragRef.current = drag;
  useEffect(() => {
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape' && !e.defaultPrevented) s.closeQueue(); };
    window.addEventListener('keydown', esc);
    return () => window.removeEventListener('keydown', esc);
  }, [s]);
  useEffect(() => {
    const el = scroller.current;
    if (!el) return undefined;
    const measure = () => setScroll({ top: el.scrollTop, height: el.clientHeight });
    measure();
    const ro = typeof ResizeObserver === 'function' ? new ResizeObserver(measure) : null;
    ro?.observe(el);
    return () => ro?.disconnect();
  }, []);
  // while dragging near the top or the bottom edge the list scrolls by itself
  useEffect(() => {
    if (!drag) return undefined;
    const id = setInterval(() => {
      const el = scroller.current, d = dragRef.current;
      if (!el || !d) return;
      const r = el.getBoundingClientRect(), edge = 40;
      const dy = d.y < r.top + edge ? -12 : d.y > r.bottom - edge ? 12 : 0;
      if (dy) { el.scrollTop += dy; place(d.y); }
    }, 30);
    return () => clearInterval(id);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [drag !== null]);

  const place = (clientY: number) => {
    const el = scroller.current, d = dragRef.current;
    if (!el || !d) return;
    setDrag({ ...d, y: clientY, to: dropTarget(items, d.item, clientY - listRectTop(el), QUEUE_ROW) });
  };
  const { start, end } = visibleRange(scroll.top - (scroller.current ? listTop(scroller.current) : 0), scroll.height, QUEUE_ROW, items.length);
  const tail = QUEUE_TAIL_TEXT[queueTail(q.repeat, q.continues)];
  const n = q.upcoming.length;
  const tagColor = preset === 'y2k' ? 'text-ornament' : 'text-accent-2';
  const ribs = preset === 'ribs', Item = ribs ? QueueVertebra : Row;
  const scrolls = {
    ref: scroller,
    onScroll: (e: React.UIEvent<HTMLDivElement>) => setScroll({ top: e.currentTarget.scrollTop, height: e.currentTarget.clientHeight }),
    onPointerMove: (e: React.PointerEvent) => { if (dragRef.current) place(e.clientY); },
    onPointerUp: () => { const d = dragRef.current; if (d) { setDrag(null); s.moveQueued(d.from, d.to); } },
    onPointerCancel: () => setDrag(null),
  };
  const list = (
    <div data-queue-list className="relative" style={{ height: items.length * QUEUE_ROW }}>
      {items.slice(start, end).map((it, k) => {
        const i = start + k;
        const top = i * QUEUE_ROW;
        if (it.kind === 'divider') {
          return ribs ? <div key="divider" className="absolute inset-x-0 flex items-center" style={{ top, height: QUEUE_ROW }}><FilmNote>Похожие треки · продолжение после списка</FilmNote></div> : <div key="divider" className={`font-label absolute inset-x-0 flex items-end px-2 pb-2 text-[10.5px] tracking-wider uppercase ${tagColor}`} style={{ top, height: QUEUE_ROW }}>Похожие треки · продолжение после списка</div>;
        }
        const dragging = drag?.item === i;
        return (
          <div key={it.entry.key} className="absolute inset-x-0" style={{ top, height: QUEUE_ROW, zIndex: dragging ? 2 : 1, transform: dragging ? `translateY(${dragOffset(scroller.current, drag, top)}px)` : undefined }}>
            <Item entry={it.entry} dragging={dragging}
              onPlay={() => s.playQueued(it.entry.key)} onRemove={() => s.removeQueued(it.entry.key)}
              onMove={(d) => s.moveQueued(it.index, Math.max(0, Math.min(n - 1, it.index + d)))}
              onGrab={(e) => {
                try { scroller.current?.setPointerCapture(e.pointerId); } catch { /* no capture: the drag still works inside the list */ }
                setDrag({ from: it.index, item: i, y: e.clientY, to: it.index });
              }} />
          </div>
        );
      })}
      {drag && <div aria-hidden className="pointer-events-none absolute inset-x-2 h-0.5 rounded-full bg-accent" style={{ top: lineTop(items, drag) }} />}
    </div>
  );
  if (ribs) return (
    <QueueFilm count={n} onClear={() => s.clearUpcoming()} onClose={() => s.closeQueue()}>
      <div {...scrolls} className="relative min-h-0 flex-1 overflow-x-hidden overflow-y-auto [scrollbar-width:thin]">
        <SpineMoves current={q.current?.key} next={q.upcoming[0]?.key} row={QUEUE_ROW}>
          {q.current && <QueueVertebra entry={q.current} current />}
          {n === 0 && <FilmNote>Дальше ничего нет</FilmNote>}
          {list}
        </SpineMoves>
        <FilmNote className="my-1.5">{tail}</FilmNote>
      </div>
    </QueueFilm>
  );
  return (
    <Panel className="sq-queue pointer-events-auto flex max-h-[min(600px,100%)] w-full flex-col overflow-hidden shadow-[0_10px_24px_rgba(0,0,0,.45)]">
      <div className="flex items-start gap-2 px-4 pt-3.5 pb-2" aria-label="Очередь">
        <div className="min-w-0 flex-1">
          <h2 className="text-[17px] leading-tight font-bold" style={{ fontFamily: 'var(--font-display)' }}>Очередь</h2>
          <div className="font-label mt-0.5 text-[11px] text-ink-3">{n > 0 ? upcomingLabel(n) : 'Дальше ничего нет'}</div>
        </div>
        {n > 0 && <button type="button" onClick={() => s.clearUpcoming()} className="mt-0.5 shrink-0 rounded-full px-2.5 py-1 text-xs text-ink-2 hover:bg-fade/10 hover:text-ink">Очистить следующее</button>}
        <button type="button" aria-label="Закрыть очередь (Esc)" title="Закрыть очередь (Esc)" onClick={() => s.closeQueue()}
          className="grid size-7 shrink-0 place-items-center rounded-full text-ink-2 hover:bg-fade/10 hover:text-ink"><I.Close size={15} /></button>
      </div>
      <div {...scrolls} className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 [scrollbar-width:thin]">
        <div className={`font-label px-2 pt-1 pb-1 text-[10.5px] tracking-wider uppercase ${tagColor}`}>Сейчас играет</div>
        {q.current && <Row entry={q.current} current />}
        {n > 0 && <div className="font-label px-2 pt-3 pb-1 text-[10.5px] tracking-wider text-ink-3 uppercase">Далее</div>}
        {list}
        <div className="px-2 pt-3 text-xs text-ink-3">{tail}</div>
      </div>
    </Panel>
  );
}

/** Where the list of waiting tracks is on screen now (scrolling included). */
function listRectTop(el: HTMLElement): number {
  const list = el.querySelector<HTMLElement>('[data-queue-list]');
  return list ? list.getBoundingClientRect().top : el.getBoundingClientRect().top;
}
/** Where the list of waiting tracks starts inside the scrolling box (the "now playing" rows are above it). */
function listTop(el: HTMLElement): number {
  return listRectTop(el) - el.getBoundingClientRect().top + el.scrollTop;
}
function dragOffset(el: HTMLElement | null, d: { y: number } | null, top: number): number {
  if (!el || !d) return 0;
  return d.y - listRectTop(el) - top - QUEUE_ROW / 2;
}
/** The line where the dragged track will land. */
function lineTop(items: ReturnType<typeof queueItems>, d: { to: number; item: number }): number {
  let seen = 0;
  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    if (it.kind !== 'entry' || i === d.item) continue;
    if (seen === d.to) return i * QUEUE_ROW - 1;
    seen++;
  }
  return items.length * QUEUE_ROW - 1;
}

function Row({ entry, current, dragging, onPlay, onRemove, onMove, onGrab }: {
  entry: QueueEntry<Track>; current?: boolean; dragging?: boolean;
  onPlay?: () => void; onRemove?: () => void; onMove?: (by: number) => void; onGrab?: (e: React.PointerEvent) => void;
}) {
  const t = entry.track;
  const { preset } = useDesign();
  return (
    <div className={`group flex h-[52px] items-center gap-2 rounded-xl px-1 ${current ? 'bg-accent/15' : dragging ? 'bg-surface shadow-lg ring-1 ring-accent/40' : 'hover:bg-fade/5'}`}>
      {onGrab ? (
        <span aria-hidden title="Перетащить" onPointerDown={(e) => { e.preventDefault(); onGrab(e); }}
          className="grid h-full w-5 shrink-0 cursor-grab touch-none place-items-center text-ink-3 opacity-40 group-hover:opacity-100 active:cursor-grabbing"><I.Grip size={14} /></span>
      ) : <span className="w-5 shrink-0" />}
      <button type="button" disabled={current} onClick={onPlay} title={current ? undefined : 'Играть сейчас (Alt+↑/↓: переставить)'}
        aria-label={current ? `Сейчас играет: ${t.title}, ${t.artist}` : `Играть сейчас: ${t.title}, ${t.artist}`}
        onKeyDown={(e) => { if (e.altKey && (e.key === 'ArrowUp' || e.key === 'ArrowDown') && onMove) { e.preventDefault(); onMove(e.key === 'ArrowUp' ? -1 : 1); } }}
        className="flex min-w-0 flex-1 items-center gap-2.5 text-left disabled:cursor-default">
        <Cover url={t.artworkUrl ?? t.artistAvatarUrl} title={t.title} size="t120x120" live={current} className="size-10 shrink-0 !rounded-lg" />
        <span className="min-w-0 flex-1">
          <span className={`block truncate text-sm font-semibold ${current ? (preset === 'y2k' ? 'text-ornament' : 'text-accent-2') : ''}`}>{t.title}</span>
          <span className="flex items-center gap-1.5 truncate text-xs text-ink-2">
            {entry.queued && <span className="font-label shrink-0 rounded bg-accent/20 px-1 text-[9.5px] tracking-wider text-ink uppercase">добавлено</span>}
            <span className="truncate">{t.artist}</span>
          </span>
        </span>
      </button>
      {onRemove ? (
        <>
          <span className="w-10 shrink-0 text-right text-xs tabular-nums text-ink-3 group-focus-within:hidden group-hover:hidden">{formatTime(t.durationMs / 1000)}</span>
          <button type="button" aria-label={`Убрать из очереди: ${t.title}`} title="Убрать из очереди" onClick={onRemove}
            className="hidden size-7 shrink-0 place-items-center rounded-full text-ink-2 group-focus-within:grid group-hover:grid hover:bg-fade/10 hover:text-ink"><I.Close size={14} /></button>
        </>
      ) : <span className="w-10 shrink-0 pr-1 text-right text-xs tabular-nums text-ink-3">{formatTime(t.durationMs / 1000)}</span>}
    </div>
  );
}

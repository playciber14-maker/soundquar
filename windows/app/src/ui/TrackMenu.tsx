// The menu of a track: "Играть следующим", "В очередь" and "Добавить в плейлист" (0.14.0), opened by a right click or the menu key on
// a track; and the "+" of the player, which opens the list of playlists alone. Both are drawn over the whole window.
import { createContext, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore, type ReactNode, type RefObject } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import type { PlayerStore } from '../lib/store';
import type { Track } from '../lib/models';
import type { PlaylistBook } from '../lib/playlist-book';
import * as I from './icons';

interface Menus {
  book: PlaylistBook;
  track(t: Track, x: number, y: number): void;
  /** The playlists alone, over `anchor`; a second press on the same button closes them. */
  playlists(t: Track, anchor: HTMLElement): void;
  openAt: HTMLElement | null;
}
const MenuContext = createContext<Menus | null>(null);

/** The user's own playlists (null in a preview of a single part and in the small window). */
export const usePlaylistBook = () => useContext(MenuContext)?.book ?? null;

/** Props for a track's button or row: right click (or the menu key) opens the menu of the track. */
export function useTrackMenu(t: Track) {
  const menus = useContext(MenuContext);
  return menus ? {
    onContextMenu: (e: React.MouseEvent) => {
      e.preventDefault();
      const r = (e.currentTarget as HTMLElement).getBoundingClientRect();
      // the menu key gives no pointer place: the menu opens at the track
      menus.track(t, e.clientX || r.left + 24, e.clientY || r.top + r.height / 2);
    },
  } : {};
}

type Open = { kind: 'track'; t: Track; x: number; y: number } | { kind: 'playlists'; t: Track; anchor: HTMLElement };

export function TrackMenuProvider({ store, book, children }: { store: PlayerStore; book: PlaylistBook; children: ReactNode }) {
  const [open, setOpen] = useState<Open | null>(null);
  const openAt = open?.kind === 'playlists' ? open.anchor : null;
  const value = useMemo<Menus>(() => ({
    book, openAt,
    track: (t, x, y) => { book.menuOpens(); setOpen({ kind: 'track', t, x, y }); },
    playlists: (t, anchor) => { book.menuOpens(); setOpen((o) => (o?.kind === 'playlists' && o.anchor === anchor ? null : { kind: 'playlists', t, anchor })); },
  }), [book, openAt]);
  return (
    <MenuContext.Provider value={value}>
      {children}
      <AnimatePresence>
        {open?.kind === 'track' && <TrackMenu key={`${open.t.id}:${open.x}:${open.y}`} store={store} book={book} t={open.t} x={open.x} y={open.y} onClose={() => setOpen(null)} />}
        {open?.kind === 'playlists' && <PlusMenu key={`plus:${open.t.id}`} book={book} t={open.t} anchor={open.anchor} onClose={() => setOpen(null)} />}
      </AnimatePresence>
    </MenuContext.Provider>
  );
}

// ---- how a menu behaves ---------------------------------------------------------------------------------------------
const EDGE = 8;
const ITEM = 'flex w-full items-center gap-2.5 rounded-lg px-3 py-2 text-left text-sm text-ink hover:bg-fade/10 focus-visible:bg-fade/10 focus-visible:outline-none disabled:opacity-50';
const BOX = 'fixed z-[60] rounded-xl border border-line bg-surface p-1 shadow-[0_10px_30px_rgba(0,0,0,.35)]';
const itemsOf = (box: HTMLElement | null) => [...(box?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') ?? [])];

/** Closes on a click elsewhere, Esc, or when the window loses the focus or changes its size; arrows walk inside the box with the
 *  focus. A click on `spare` (the button that opened it) is left to that button. */
function useMenuKeys(boxes: RefObject<HTMLElement | null>[], onClose: () => void, spare?: HTMLElement) {
  const latest = useRef(onClose);
  latest.current = onClose;
  const all = useRef(boxes);
  all.current = boxes;
  useEffect(() => {
    const before = document.activeElement as HTMLElement | null;
    const inside = (n: Node | null) => all.current.some((b) => b.current?.contains(n)) || !!spare?.contains(n);
    const away = (e: PointerEvent) => { if (!inside(e.target as Node)) latest.current(); };
    const key = (e: KeyboardEvent) => {
      if (e.key === 'Escape') { e.stopImmediatePropagation(); e.preventDefault(); latest.current(); before?.focus?.(); return; }
      if (e.key === 'Tab') { e.preventDefault(); latest.current(); before?.focus?.(); return; }
      if (e.key !== 'ArrowDown' && e.key !== 'ArrowUp' && e.key !== 'Home' && e.key !== 'End') return;
      const box = all.current.map((b) => b.current).find((b) => b?.contains(document.activeElement)) ?? all.current[0].current;
      const items = itemsOf(box), i = items.indexOf(document.activeElement as HTMLButtonElement);
      const to = e.key === 'Home' ? 0 : e.key === 'End' ? items.length - 1 : e.key === 'ArrowDown' ? i + 1 : i <= 0 ? items.length - 1 : i - 1;
      items[to % Math.max(1, items.length)]?.focus();
      e.preventDefault(); e.stopPropagation();
    };
    const gone = () => latest.current();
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
  }, [spare]);
}

/** Puts a box where `at` says, once its size is known, and keeps it inside the window. `again` places it anew (its rows changed). */
function usePlace(box: RefObject<HTMLElement | null>, at: (w: number, h: number) => { left: number; top: number }, again: unknown) {
  const [place, setPlace] = useState<{ left: number; top: number } | null>(null);
  useLayoutEffect(() => {
    const el = box.current;
    if (!el) return;
    const w = el.offsetWidth, h = el.offsetHeight, p = at(w, h);
    setPlace({ left: Math.max(EDGE, Math.min(p.left, window.innerWidth - w - EDGE)), top: Math.max(EDGE, Math.min(p.top, window.innerHeight - h - EDGE)) });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [again]);
  return place ? { left: place.left, top: place.top } : { left: 0, top: 0, visibility: 'hidden' as const };
}

const pop = { initial: { opacity: 0, scale: 0.97 }, animate: { opacity: 1, scale: 1 }, exit: { opacity: 0 }, transition: { duration: 0.1 } };

// ---- the menus -------------------------------------------------------------------------------------------------------
function TrackMenu({ store, book, t, x, y, onClose }: { store: PlayerStore; book: PlaylistBook; t: Track; x: number; y: number; onClose: () => void }) {
  const box = useRef<HTMLDivElement>(null), sub = useRef<HTMLDivElement>(null), more = useRef<HTMLButtonElement>(null);
  const [open, setOpen] = useState(false);
  const wait = useRef<ReturnType<typeof setTimeout> | null>(null);
  const later = (to: boolean, ms: number) => { if (wait.current) clearTimeout(wait.current); wait.current = setTimeout(() => setOpen(to), ms); };
  const stay = () => { if (wait.current) clearTimeout(wait.current); };
  useEffect(() => stay, []);
  useMenuKeys([box, sub], onClose);
  const style = usePlace(box, () => ({ left: x, top: y }), 0);
  const shown = !('visibility' in style);
  useEffect(() => { if (shown) itemsOf(box.current)[0]?.focus({ preventScroll: true }); }, [shown]);
  const pick = (next: boolean) => { store.enqueue(t, next); onClose(); };
  const enter = () => { stay(); setOpen(true); requestAnimationFrame(() => itemsOf(sub.current)[0]?.focus()); };
  return (
    <>
      <motion.div ref={box} role="menu" aria-label={`Трек «${t.title}»`} {...pop} className={`${BOX} w-[232px]`} style={style}>
        <button type="button" role="menuitem" className={ITEM} onPointerEnter={() => later(false, 180)} onClick={() => pick(true)}><I.Next size={15} fill />Играть следующим</button>
        <button type="button" role="menuitem" className={ITEM} onPointerEnter={() => later(false, 180)} onClick={() => pick(false)}><I.QueueList size={15} />В очередь</button>
        <div role="separator" className="mx-2 my-1 h-px bg-line" />
        <button ref={more} type="button" role="menuitem" aria-haspopup="menu" aria-expanded={open} className={`${ITEM} ${open ? 'bg-fade/10' : ''}`}
          onPointerEnter={() => later(true, 90)} onClick={() => { stay(); setOpen(true); }}
          onKeyDown={(e) => { if (e.key === 'ArrowRight' || e.key === 'Enter' || e.key === ' ') { e.preventDefault(); e.stopPropagation(); enter(); } }}>
          <I.ListPlus size={15} /><span className="flex-1">Добавить в плейлист</span><I.Forward size={13} className="text-ink-3" />
        </button>
      </motion.div>
      {open && shown && <SideMenu box={sub} beside={more} book={book} t={t} onEnter={stay} onBack={() => { setOpen(false); more.current?.focus(); }} onClose={onClose} />}
    </>
  );
}

/** The list of playlists beside its line of the menu: on the right, or on the left when there is no room. */
function SideMenu({ box, beside, book, t, onEnter, onBack, onClose }: {
  box: RefObject<HTMLDivElement | null>; beside: RefObject<HTMLElement | null>; book: PlaylistBook; t: Track; onEnter: () => void; onBack: () => void; onClose: () => void;
}) {
  const v = useSyncExternalStore(book.subscribe, book.getView);
  const style = usePlace(box, (w) => {
    const r = beside.current!.getBoundingClientRect();
    return { left: r.right + 2 + w > window.innerWidth - EDGE ? r.left - w - 2 : r.right + 2, top: r.top - 5 };
  }, `${v.shelf}:${v.playlists.length}`);
  return (
    <motion.div ref={box} role="menu" aria-label="Добавить в плейлист" {...pop} className={`${BOX} w-[252px]`} style={style} onPointerEnter={onEnter}
      onKeyDown={(e) => { if (e.key === 'ArrowLeft') { e.preventDefault(); e.stopPropagation(); onBack(); } }}>
      <PlaylistChoices book={book} t={t} onClose={onClose} />
    </motion.div>
  );
}

/** The same list over the "+" of the player. */
function PlusMenu({ book, t, anchor, onClose }: { book: PlaylistBook; t: Track; anchor: HTMLElement; onClose: () => void }) {
  const box = useRef<HTMLDivElement>(null);
  const v = useSyncExternalStore(book.subscribe, book.getView);
  useMenuKeys([box], onClose, anchor);
  const style = usePlace(box, (w, h) => {
    const r = anchor.getBoundingClientRect();
    return { left: r.left + r.width / 2 - Math.min(w / 2, 40), top: r.top - h - 6 < EDGE ? r.bottom + 6 : r.top - h - 6 };
  }, `${v.shelf}:${v.playlists.length}`);
  const shown = !('visibility' in style);
  useEffect(() => { if (shown) itemsOf(box.current)[0]?.focus({ preventScroll: true }); }, [shown]);
  return (
    <motion.div ref={box} role="menu" aria-label="Добавить в плейлист" {...pop} className={`${BOX} w-[252px]`} style={style}>
      <PlaylistChoices book={book} t={t} onClose={onClose} />
    </motion.div>
  );
}

function PlaylistChoices({ book, t, onClose }: { book: PlaylistBook; t: Track; onClose: () => void }) {
  const v = useSyncExternalStore(book.subscribe, book.getView);
  return (
    <>
      <button type="button" role="menuitem" className={ITEM} onClick={() => { onClose(); book.openDraft(t); }}><I.Plus size={15} />Новый плейлист…</button>
      <div role="separator" className="mx-2 my-1 h-px bg-line" />
      <div className="max-h-[min(300px,calc(100vh-90px))] overflow-y-auto [scrollbar-width:thin]">
        {v.playlists.map((p) => (
          <button key={p.id} type="button" role="menuitem" className={ITEM} title={p.title} onClick={() => { onClose(); void book.add(t, p); }}>
            {p.isPublic ? <I.Note size={15} className="shrink-0" /> : <I.Lock size={15} className="shrink-0" />}
            <span className="min-w-0 flex-1 truncate">{p.title || 'Без названия'}</span>
            <span className="shrink-0 text-xs tabular-nums text-ink-3">{p.trackCount}</span>
          </button>
        ))}
        {v.playlists.length === 0 && (
          <p className="px-3 py-2 text-[13px] text-ink-3">{v.shelf === 'loading' ? 'Загружаю плейлисты…' : v.shelf === 'failed' ? 'Плейлисты не загрузились' : 'Своих плейлистов пока нет'}</p>
        )}
      </div>
    </>
  );
}

// ---- the "+" of the player -------------------------------------------------------------------------------------------
/** Puts the track that plays now into a playlist. */
export function AddPlayingButton({ s, size = 34, icon = 18 }: { s: PlayerStore; size?: number; icon?: number }) {
  const menus = useContext(MenuContext);
  const q = useSyncExternalStore(s.subscribeQueue, s.getQueue);
  const ref = useRef<HTMLButtonElement>(null);
  const t = q.current?.track;
  if (!menus || !t) return null;
  const open = menus.openAt !== null && menus.openAt === ref.current;
  return (
    <motion.button ref={ref} type="button" aria-label="Добавить в плейлист" title="Добавить в плейлист" aria-haspopup="menu" aria-expanded={open} whileTap={{ scale: 0.9 }}
      onClick={(e) => menus.playlists(t, e.currentTarget)} style={{ width: size, height: size }}
      className={`sq-nav grid shrink-0 place-items-center rounded-full transition-colors hover:bg-fade/5 ${open ? 'text-accent' : 'text-ink-2 hover:text-ink'}`}>
      <I.Plus size={icon} />
    </motion.button>
  );
}

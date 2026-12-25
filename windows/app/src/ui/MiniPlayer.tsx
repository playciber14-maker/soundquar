// The sleep timer button, the mini player card (in the main window, over a blurred background) and the small window's page.
import { useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import type { PlayerLike } from '../lib/mini';
import { SLEEP_MINUTES, type SleepMode } from '../lib/sleep';
import { formatTime } from '../lib/player';
import { usePosition } from './usePosition';
import { Cover } from './art';
import { BarsWave } from './flow/BarsWave';
import { NameSwap } from './flow/NameSwap';
import { Sprite } from './ornaments';
import { useDesign } from './design';
import * as I from './icons';
import { PencilNames, RecordView, SpineSeek } from '../ribs/Spine';
import { setCurtain } from '../ribs/xray/engine';

const NO_BARS: number[] = [];
const useView = (s: PlayerLike) => useSyncExternalStore(s.subscribeView, s.getView);
const useSleep = (s: PlayerLike) => useSyncExternalStore(s.subscribeSleep, s.getSleep);
const sameMode = (a: SleepMode | null, b: SleepMode) => !!a && a.kind === b.kind && (a.kind !== 'minutes' || (b.kind === 'minutes' && a.minutes === b.minutes));

function RoundBtn({ label, on, disabled, onClick, children, size = 34 }: { label: string; on?: boolean; disabled?: boolean; onClick: () => void; children: ReactNode; size?: number }) {
  return (
    <motion.button
      type="button" aria-label={label} title={label} aria-pressed={on} disabled={disabled} onClick={onClick} whileTap={{ scale: 0.9 }}
      style={{ width: size, height: size }}
      className={`sq-nav grid shrink-0 place-items-center rounded-full transition-colors disabled:opacity-35 ${on ? 'text-accent' : 'text-ink-2 hover:text-ink'} hover:bg-fade/5`}
    >{children}</motion.button>
  );
}

/** The choices of the sleep timer, as a list (a menu) or two rows (the small window, where a menu has no room). */
function SleepChoices({ s, row, onDone, extra }: { s: PlayerLike; row?: boolean; onDone: () => void; extra?: ReactNode }) {
  const sl = useSleep(s);
  const pick = (m: SleepMode) => { s.sleepStart(m); onDone(); };
  const item = (key: string, text: string, active: boolean, onClick: () => void, disabled = false) => (
    <button key={key} type="button" role="menuitemradio" aria-checked={active} disabled={disabled} onClick={onClick}
      className={`sq-nav whitespace-nowrap text-left transition-colors disabled:opacity-35 ${row ? 'rounded-full px-1.5 py-0.5 text-[12px]' : 'rounded-lg px-3 py-1.5 text-[13px]'} ${active ? 'text-accent' : 'text-ink hover:bg-fade/8'}`}>
      {text}
    </button>
  );
  const minutes = SLEEP_MINUTES.map((m) => item(`m${m}`, row ? `${m} м` : `${m} минут`, sameMode(sl.mode, { kind: 'minutes', minutes: m }), () => pick({ kind: 'minutes', minutes: m })));
  const track = item('track', 'До конца трека', sameMode(sl.mode, { kind: 'endOfTrack' }), () => pick({ kind: 'endOfTrack' }), !s.canSleepWithTrack());
  const off = sl.mode && item('off', row ? 'Выключить' : 'Отменить таймер', false, () => { s.sleepCancel(); onDone(); });
  if (row) return (
    <div role="menu" aria-label="Таймер сна" className="flex flex-col gap-0.5">
      <div className="flex items-center">{minutes}</div>
      <div className="flex items-center">{track}{off}<div className="flex-1" />{extra}</div>
    </div>
  );
  return (
    <div role="menu" aria-label="Таймер сна" className="flex min-w-[180px] flex-col py-1">
      <div className="font-label px-3 pt-1 pb-1.5 text-[11px] tracking-wide text-ink-3 uppercase">Таймер сна</div>
      {minutes}{track}{off}
    </div>
  );
}

/** The moon button: a menu of choices; under it, the time left while the timer runs. */
export function SleepButton({ s, size = 30, up = true }: { s: PlayerLike; size?: number; up?: boolean }) {
  const sl = useSleep(s);
  const [open, setOpen] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const away = (e: PointerEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape') { e.stopImmediatePropagation(); setOpen(false); } };
    document.addEventListener('pointerdown', away, true);
    window.addEventListener('keydown', esc, true);
    return () => { document.removeEventListener('pointerdown', away, true); window.removeEventListener('keydown', esc, true); };
  }, [open]);
  const label = sl.mode ? `Таймер сна: осталось ${sl.label ?? ''}` : 'Таймер сна';
  return (
    <div ref={box} className="relative" style={{ width: size, height: size }}>
      <RoundBtn label={label} on={!!sl.mode} onClick={() => setOpen((o) => !o)} size={size}><I.Moon size={16} fill={!!sl.mode} /></RoundBtn>
      {sl.label && <span className="font-label pointer-events-none absolute top-full left-1/2 -translate-x-1/2 text-[9.5px] leading-none whitespace-nowrap tabular-nums text-accent">{sl.label}</span>}
      <AnimatePresence>
        {open && (
          <motion.div initial={{ opacity: 0, y: up ? 6 : -6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.14 }}
            className={`absolute left-1/2 z-50 -translate-x-1/2 rounded-xl border border-line bg-surface shadow-[0_10px_30px_rgba(0,0,0,.35)] ${up ? 'bottom-full mb-2' : 'top-full mt-2'}`}>
            <SleepChoices s={s} onDone={() => setOpen(false)} />
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

/** A thin seek bar: click or drag, the seek is sent when the pointer is released. */
function MiniSeek({ s, times = true }: { s: PlayerLike; times?: boolean }) {
  const { pos, duration } = usePosition(s, 10), t = useView(s).track, id = t.url || t.title;
  const [drag, setDrag] = useState<number | null>(null);
  const dragRef = useRef<number | null>(null);
  const ref = useRef<HTMLDivElement>(null);
  const frac = (e: React.PointerEvent) => { const r = ref.current!.getBoundingClientRect(); return Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)); };
  const set = (v: number | null) => { dragRef.current = v; setDrag(v); };
  useEffect(() => { dragRef.current = null; setDrag(null); }, [id]);      // a drag that began on one track does not move the next one
  const shown = drag ?? (duration > 0 ? pos / duration : 0);
  return (
    <div className="flex w-full items-center gap-2">
      {times && <span className="font-label w-9 text-right text-[10.5px] tabular-nums text-ink-3">{formatTime(drag !== null ? drag * duration : pos)}</span>}
      <div ref={ref} role="slider" aria-label="Перемотка" aria-valuemin={0} aria-valuemax={Math.round(duration)} aria-valuenow={Math.round(pos)} tabIndex={0}
        className="group relative h-4 flex-1 cursor-pointer touch-none"
        onPointerDown={(e) => { if (duration <= 0) return; try { e.currentTarget.setPointerCapture(e.pointerId); } catch { /* still works */ } set(frac(e)); }}
        onPointerMove={(e) => { if (dragRef.current !== null) set(frac(e)); }}
        onPointerUp={(e) => { if (dragRef.current !== null) { s.seek(frac(e)); set(null); } }}
        onKeyDown={(e) => {
          if (duration <= 0) return;
          if (e.key === 'ArrowRight') s.seek(Math.min(1, (pos + 5) / duration));
          if (e.key === 'ArrowLeft') s.seek(Math.max(0, (pos - 5) / duration));
        }}>
        <BarsWave flow={s} id={id} bars={NO_BARS} progress={shown} line />
        <div className="sq-line absolute inset-x-0 top-1/2 h-1 -translate-y-1/2 rounded-full bg-fade/12 transition-[height] group-hover:h-1.5">
          <div className="h-full rounded-full bg-accent" style={{ width: `${shown * 100}%` }} />
        </div>
      </div>
      {times && <span className="font-label w-9 text-[10.5px] tabular-nums text-ink-3">{formatTime(duration)}</span>}
    </div>
  );
}

function PlayBig({ s, size }: { s: PlayerLike; size: number }) {
  const v = useView(s);
  return (
    <div className="sq-halo shrink-0" style={{ width: size, height: size }}>
      <motion.button type="button" aria-label={v.track.playing ? 'Пауза' : 'Играть'} title={v.track.playing ? 'Пауза' : 'Играть'} onClick={() => s.togglePlay()} whileTap={{ scale: 0.92 }}
        className="sq-play grid size-full place-items-center">
        {v.track.playing ? <I.Pause size={size * 0.43} /> : <I.Play size={size * 0.43} fill />}
      </motion.button>
    </div>
  );
}

function LikeBtn({ s, size = 34 }: { s: PlayerLike; size?: number }) {
  const v = useView(s);
  const { preset } = useDesign();
  const t = v.track;
  return (
    <RoundBtn label={t.liked ? 'Убрать из лайков' : 'Нравится'} on={t.liked} disabled={!t.canLike} onClick={() => s.toggleLike()} size={size}>
      {preset === 'cute' && t.liked ? <Sprite id="stitchedHeart" pixel={3} /> : <I.Heart size={17} fill={t.liked} />}
    </RoundBtn>
  );
}

function Names({ s, big }: { s: PlayerLike; big?: boolean }) {
  const v = useView(s);
  const { preset } = useDesign();
  return (
    <div className={`min-w-0 transition-opacity ${v.skipping ? 'opacity-40' : ''} ${big ? 'text-center' : ''}`}>
      <NameSwap flow={s} id={v.track.url || v.track.title}>
      <div className={`truncate font-semibold ${big ? 'text-[19px]' : 'text-[13.5px]'}`} style={{ fontFamily: 'var(--font-display)' }} title={v.track.title}>{v.track.title || 'Ничего не играет'}</div>
      <div className={`truncate text-ink-3 ${big ? 'text-sm' : 'text-[11.5px]'} ${preset === 'gothic' ? 'font-label uppercase' : ''}`}>{v.track.artist}</div>
      </NameSwap>
    </div>
  );
}

function MiniTime({ s, end }: { s: PlayerLike; end?: boolean }) {
  const { pos, duration } = usePosition(s, 4);
  return <span className={`w-9 shrink-0 text-[12px] tabular-nums text-ink-2 ${end ? '' : 'text-right'}`}>{formatTime(end ? duration : pos)}</span>;
}

/** The card itself: a big cover, the names, the seek bar and the controls. */
export function MiniCard({ s, bars, plus, onClose, onDetach }: { s: PlayerLike; bars: number[]; plus?: ReactNode; onClose: () => void; onDetach: () => void }) {
  const v = useView(s);
  const ribs = useDesign().preset === 'ribs';
  return (
    <div className="sq-panel flex w-[380px] flex-col items-center gap-4 px-7 pt-6 pb-6 shadow-[0_24px_60px_rgba(0,0,0,.45)]" role="dialog" aria-label="Мини-плеер">
      <div className="flex w-full items-center justify-between">
        <RoundBtn label="Открепить: маленькое окно поверх программ" onClick={onDetach} size={30}><I.Mini size={16} /></RoundBtn>
        <span className="font-label text-[11px] tracking-[0.14em] text-ink-3 uppercase">Сейчас играет</span>
        <RoundBtn label="Закрыть (Esc)" onClick={onClose} size={30}><I.Close size={16} /></RoundBtn>
      </div>
      {ribs ? <>
        {/* the record on a lit pane, the title in pencil */}
        <div className="grid w-full place-items-center bg-content-top py-2"><RecordView s={s} bars={bars} style={{ width: 'min(264px, calc(100vh - 360px))', aspectRatio: '1' }} /></div>
        <PencilNames s={s} size={34} width={324} center />
        <div className="flex w-full items-center gap-2"><MiniTime s={s} /><SpineSeek s={s} bars={bars} height={28} className="flex-1" /><MiniTime s={s} end /></div>
      </> : <>
        <div className="aspect-square" style={{ width: 'min(300px, calc(100vh - 340px))' }}>
          <Cover url={v.track.artwork || null} title={v.track.title} size="t500x500" live flow={s} className="size-full shadow-[0_12px_30px_rgba(0,0,0,.35)]" />
        </div>
        <div className="w-full"><Names s={s} big /></div>
        <MiniSeek s={s} />
      </>}
      <div className="flex w-full items-center justify-between pb-2">
        {/* both sides are equally wide, so the play button stays in the middle */}
        <div className="flex w-[68px] items-center"><LikeBtn s={s} />{plus}</div>
        <RoundBtn label="Предыдущий" onClick={() => s.previous()}><I.Prev size={18} fill /></RoundBtn>
        <PlayBig s={s} size={56} />
        <RoundBtn label="Следующий" onClick={() => s.next()}><I.Next size={18} fill /></RoundBtn>
        <div className="flex w-[68px] justify-end"><SleepButton s={s} size={34} /></div>
      </div>
    </div>
  );
}

/** The card over the main window: the background blurs smoothly. Esc, a click beside the card or ✕ close it. */
export function MiniOverlay({ s, bars, plus, open, onClose, onDetach }: { s: PlayerLike; bars: number[]; plus?: ReactNode; open: boolean; onClose: () => void; onDetach: () => void }) {
  const reduce = useReducedMotion();
  const overlay = useRef<HTMLDivElement>(null);
  useEffect(() => { if (!open) return undefined; setCurtain(overlay.current); return () => setCurtain(null); }, [open]);
  useEffect(() => {
    if (!open) return;
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape') onClose(); };
    window.addEventListener('keydown', esc);
    return () => window.removeEventListener('keydown', esc);
  }, [open, onClose]);
  const t = reduce ? { duration: 0 } : { duration: 0.42, ease: [0.22, 1, 0.36, 1] as const };
  return (
    <AnimatePresence>
      {open && (
        <motion.div key="mini-overlay" ref={overlay}
          className="absolute inset-0 z-40 grid place-items-center"
          initial={{ backdropFilter: 'blur(0px) saturate(1)', backgroundColor: 'rgba(0,0,0,0)' }}
          animate={{ backdropFilter: 'blur(22px) saturate(1.15)', backgroundColor: 'rgba(0,0,0,0.30)' }}
          exit={{ backdropFilter: 'blur(0px) saturate(1)', backgroundColor: 'rgba(0,0,0,0)' }}
          transition={t}
          onPointerDown={(e) => { if (e.target === e.currentTarget) onClose(); }}
        >
          <motion.div initial={reduce ? false : { opacity: 0, scale: 0.94, y: 12 }} animate={{ opacity: 1, scale: 1, y: 0 }} exit={reduce ? { opacity: 0 } : { opacity: 0, scale: 0.96, y: 8 }} transition={t}>
            <MiniCard s={s} bars={bars} plus={plus} onClose={onClose} onDetach={onDetach} />
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}

/** The small window's page (340 × 118). The background drags the window; on hover: close and "back to the app". */
export function MiniWindowView(o: { s: PlayerLike; bars: number[]; onClose: () => void; onBack: () => void }) {
  return useDesign().preset === 'ribs' ? <RibsMini {...o} /> : <PlainMini {...o} />;
}

/** "На рёбрах": the record on its lit pane, the names and the buttons on the rail, the spine along the bottom. */
function RibsMini({ s, bars, onClose, onBack }: { s: PlayerLike; bars: number[]; onClose: () => void; onBack: () => void }) {
  const [choosing, setChoosing] = useState(false);
  const sl = useSleep(s);
  return (
    <div className="group relative flex h-full w-full overflow-hidden bg-side-top">
      <button type="button" onDoubleClick={onBack} title="Двойной клик: открыть SoundQuar" aria-label="Открыть SoundQuar" className="grid w-[114px] shrink-0 place-items-center bg-content-top">
        <RecordView s={s} bars={bars} className="pointer-events-none" style={{ width: 104, height: 104 }} />
      </button>
      <div data-tauri-drag-region className="flex min-w-0 flex-1 flex-col justify-between pt-1 pr-2.5 pb-1.5 pl-2.5">
        {choosing ? (
          <SleepChoices s={s} row onDone={() => setChoosing(false)} extra={<RoundBtn label="Назад" onClick={() => setChoosing(false)} size={22}><I.Close size={12} /></RoundBtn>} />
        ) : <>
          <div data-tauri-drag-region><PencilNames s={s} size={25} width={206} /></div>
          <div data-tauri-drag-region className="flex h-8 items-center gap-0.5">
            <RoundBtn label="Предыдущий" onClick={() => s.previous()} size={28}><I.Prev size={14} fill /></RoundBtn>
            <PlayBig s={s} size={30} />
            <RoundBtn label="Следующий" onClick={() => s.next()} size={28}><I.Next size={14} fill /></RoundBtn>
            <LikeBtn s={s} size={28} />
            <RoundBtn label={sl.mode ? `Таймер сна: осталось ${sl.label ?? ''}` : 'Таймер сна'} on={!!sl.mode} onClick={() => setChoosing(true)} size={28}>
              {sl.label ? <span className="text-[10px] tabular-nums">{sl.label}</span> : <I.Moon size={14} />}
            </RoundBtn>
            <div data-tauri-drag-region className="flex-1" />
            <MiniTime s={s} />
          </div>
        </>}
        <SpineSeek s={s} bars={bars} height={25} />
      </div>
      <div className="absolute top-1 right-1 flex gap-0.5 rounded bg-side-top opacity-0 transition-opacity group-hover:opacity-100 focus-within:opacity-100">
        <RoundBtn label="Вернуть в окно SoundQuar" onClick={onBack} size={22}><I.Expand size={13} /></RoundBtn>
        <RoundBtn label="Закрыть мини-плеер" onClick={onClose} size={22}><I.Close size={13} /></RoundBtn>
      </div>
    </div>
  );
}

function PlainMini({ s, onClose, onBack }: { s: PlayerLike; onClose: () => void; onBack: () => void }) {
  const v = useView(s);
  const [choosing, setChoosing] = useState(false);
  const sl = useSleep(s);
  return (
    <div data-tauri-drag-region className="group relative flex h-full w-full items-center gap-3 overflow-hidden bg-gradient-to-b from-content-top to-content-bottom px-3 py-2.5">
      <button type="button" onDoubleClick={onBack} title="Двойной клик: открыть SoundQuar" aria-label="Открыть SoundQuar" className="shrink-0">
        <Cover url={v.track.artwork || null} title={v.track.title} size="t200x200" live flow={s} className="size-[92px] !rounded-lg" />
      </button>
      <div data-tauri-drag-region className="flex min-w-0 flex-1 flex-col justify-between self-stretch">
        {choosing ? (
          <SleepChoices s={s} row onDone={() => setChoosing(false)} extra={<RoundBtn label="Назад" onClick={() => setChoosing(false)} size={22}><I.Close size={12} /></RoundBtn>} />
        ) : <div data-tauri-drag-region className="pr-12"><Names s={s} /></div>}
        {choosing ? null : (
          <div data-tauri-drag-region className="flex items-center gap-1">
            <RoundBtn label="Предыдущий" onClick={() => s.previous()} size={30}><I.Prev size={15} fill /></RoundBtn>
            <PlayBig s={s} size={38} />
            <RoundBtn label="Следующий" onClick={() => s.next()} size={30}><I.Next size={15} fill /></RoundBtn>
            <div data-tauri-drag-region className="flex-1" />
            <LikeBtn s={s} size={30} />
            <RoundBtn label={sl.mode ? `Таймер сна: осталось ${sl.label ?? ''}` : 'Таймер сна'} on={!!sl.mode} onClick={() => setChoosing(true)} size={30}>
              {sl.label ? <span className="font-label text-[10px] tabular-nums">{sl.label}</span> : <I.Moon size={15} />}
            </RoundBtn>
          </div>
        )}
        <MiniSeek s={s} times={false} />
      </div>
      <div className="absolute top-1.5 right-1.5 flex gap-0.5 opacity-0 transition-opacity group-hover:opacity-100 focus-within:opacity-100">
        <RoundBtn label="Вернуть в окно SoundQuar" onClick={onBack} size={24}><I.Expand size={13} /></RoundBtn>
        <RoundBtn label="Закрыть мини-плеер" onClick={onClose} size={24}><I.Close size={13} /></RoundBtn>
      </div>
    </div>
  );
}

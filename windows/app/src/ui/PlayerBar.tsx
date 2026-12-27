import { memo, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { motion } from 'motion/react';
import type { PlayerStore } from '../lib/store';
import { useWaveform } from './useWaveform';
import { formatTime, volumePercent } from '../lib/player';
import { usePosition } from './usePosition';
import { BarsWave } from './flow/BarsWave';
import { Cover } from './art';
import { Sprite } from './ornaments';
import { useDesign } from './design';
import { siteOpen } from '../lib/tauri';
import * as I from './icons';
import { NameSwap } from './flow/NameSwap';
import { SleepButton } from './MiniPlayer';
import { AddPlayingButton } from './TrackMenu';
import { SpineSeek } from '../ribs/Spine';
import { isPlain } from '../lib/design';
import type { NowScreen } from '../now/screen';
import type { EqualizerModel } from '../lib/equalizer';
import { EqualizerButton } from './EqualizerPanel';

function useView(s: PlayerStore) { return useSyncExternalStore(s.subscribeView, s.getView); }

const Time = memo(function Time({ s, side }: { s: PlayerStore; side: 'left' | 'right' }) {
  const { pos, duration } = usePosition(s, 4);
  return <span className={`font-label w-10 text-[10.5px] tabular-nums text-ink-3 select-none ${side === 'left' ? 'text-right' : 'text-left'}`}>{side === 'left' ? formatTime(pos) : formatTime(duration)}</span>;
});

/** Progress bar = seek bar. Click or drag; the seek is sent when the pointer is released. */
const SeekBar = memo(function SeekBar({ s, id, bars }: { s: PlayerStore; id: string; bars: number[] }) {
  const { pos, duration } = usePosition(s, 30);
  const [drag, setDragState] = useState<number | null>(null);
  const dragRef = useRef<number | null>(null);          // read by the handlers at once (state updates a moment later)
  const setDrag = (v: number | null) => { dragRef.current = v; setDragState(v); };
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => { setDrag(null); }, [id]);              // a drag that began on one track does not move the next one
  const frac = (e: React.PointerEvent) => {
    const r = ref.current!.getBoundingClientRect();
    return Math.min(1, Math.max(0, (e.clientX - r.left) / r.width));
  };
  const shown = drag ?? (duration > 0 ? pos / duration : 0);
  return (
    <div
      ref={ref} role="slider" aria-label="Перемотка" aria-valuemin={0} aria-valuemax={Math.round(duration)} aria-valuenow={Math.round(pos)}
      tabIndex={0}
      className="group relative h-8 flex-1 cursor-pointer touch-none"
      onPointerDown={(e) => { if (duration <= 0) return; try { e.currentTarget.setPointerCapture(e.pointerId); } catch { /* no capture: the bar still works */ } setDrag(frac(e)); }}
      onPointerMove={(e) => { if (dragRef.current !== null) setDrag(frac(e)); }}
      onPointerUp={(e) => { if (dragRef.current !== null) { s.seek(frac(e)); setDrag(null); } }}
      onKeyDown={(e) => {
        if (duration <= 0) return;
        if (e.key === 'ArrowRight') s.seek(Math.min(1, (pos + 5) / duration));
        if (e.key === 'ArrowLeft') s.seek(Math.max(0, (pos - 5) / duration));
      }}
    >
      <BarsWave flow={s} id={id} bars={bars} progress={shown} />
      {bars.length === 0 && (
        <>
          <div className="sq-line absolute inset-x-0 top-1/2 h-1 -translate-y-1/2 rounded-full bg-fade/10 transition-[height] group-hover:h-1.5">
            <div className="h-full rounded-full bg-accent" style={{ width: `${shown * 100}%` }} />
          </div>
          <div className="sq-line absolute top-1/2 size-3 -translate-x-1/2 -translate-y-1/2 rounded-full bg-ink opacity-0 shadow transition-opacity group-hover:opacity-100"
               style={{ left: `${shown * 100}%` }} />
        </>
      )}
    </div>
  );
});

function IconBtn({ label, on, disabled, onClick, children }: { label: string; on?: boolean; disabled?: boolean; onClick: () => void; children: React.ReactNode }) {
  return (
    <motion.button
      type="button" aria-label={label} title={label} aria-pressed={on} disabled={disabled} onClick={onClick}
      whileTap={{ scale: 0.9 }}
      className={`sq-nav grid size-[34px] place-items-center rounded-full transition-colors disabled:opacity-35 ${on ? 'text-accent' : 'text-ink-2 hover:text-ink'} hover:bg-fade/5`}
    >{children}</motion.button>
  );
}

/** The repeat button says what it does now; a press goes off → list → track → off. */
export const REPEAT_LABEL = { off: 'Повтор выключен: повторять список', all: 'Повтор списка: повторять трек', one: 'Повтор трека: выключить повтор' } as const;

/** The cover in the plain looks: a button that opens the big screen. It steps out while its cover is there. */
function BarCover({ now, children }: { now: NowScreen; children: React.ReactNode }) {
  const { coverAway } = useSyncExternalStore(now.subscribe, now.getState);
  return (
    <button type="button" ref={(el) => { now.barCover = el; return () => { if (now.barCover === el) now.barCover = null; }; }} title="Открыть большой экран (Ctrl+Shift+N)" aria-label="Открыть большой экран"
      onMouseDown={(e) => e.preventDefault()} onClick={() => now.open()} style={{ visibility: coverAway ? 'hidden' : undefined }}
      className="group relative size-[52px] shrink-0 rounded-lg transition-transform duration-100 active:scale-[.94]">
      {children}
      <span aria-hidden className="pointer-events-none absolute inset-0 grid place-items-center rounded-lg bg-black/45 text-white opacity-0 transition-opacity duration-100 group-hover:opacity-100 group-focus-visible:opacity-100"><I.Up size={20} /></span>
    </button>
  );
}

const pathOf = (u: string) => { try { return new URL(u).pathname; } catch { return '/'; } };

/** The floating player panel at the bottom of the page (Mac: PlayerBar). Only while a track is loaded. */
export function PlayerBar({ store: s, waveformFor, now, equalizer, onMini }: { store: PlayerStore; waveformFor: (trackUrl: string) => Promise<number[]>; now: NowScreen; equalizer: EqualizerModel; onMini: () => void }) {
  const v = useView(s);
  const { preset } = useDesign();
  const ribs = preset === 'ribs';
  const t = v.track;
  const bars = useWaveform(waveformFor, v.hasTrack ? t.url : null);
  const shownVolume = v.muted ? 0 : volumePercent(v.volume);
  return (
    <div className={`pointer-events-none absolute inset-x-0 bottom-0 z-10 flex flex-col items-center gap-2 ${ribs ? '' : 'px-[22px] pb-4'}`}>
      {v.notice && (
        <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} role="status"
          className="pointer-events-auto rounded-full border border-line bg-surface px-4 py-1.5 text-sm text-ink shadow-lg">{v.notice}</motion.div>
      )}
      {v.hasTrack && (
        <motion.footer initial={{ opacity: 0, y: 24 }} animate={{ opacity: 1, y: 0 }} transition={{ type: 'spring', stiffness: 260, damping: 28 }}
          className={`${ribs ? 'sq-lower-rail' : 'sq-panel max-w-[1040px] shadow-[0_10px_24px_rgba(0,0,0,.45)]'} pointer-events-auto flex w-full flex-col gap-2 px-[22px] py-3.5`} style={{ minHeight: 122 }}>
          <div className="flex items-center gap-4 max-[1120px]:gap-2.5">
            {isPlain(preset) ? <BarCover now={now}><Cover url={t.artwork || null} title={t.title} size="t200x200" live flow={s} className="size-[52px] shrink-0 !rounded-lg" /></BarCover>
              : <Cover url={t.artwork || null} title={t.title} size="t200x200" live flow={s} className="size-[52px] shrink-0 !rounded-lg" />}
            <div className={`w-[200px] min-w-0 transition-opacity max-[1120px]:w-[120px] ${v.skipping ? 'opacity-40' : ''}`}>
              <NameSwap flow={s} id={t.url || t.title}>
                <div className="truncate text-[15px] font-semibold" style={{ fontFamily: 'var(--font-display)' }}>{t.title}</div>
                <div className={`truncate text-xs text-ink-3 ${preset === 'gothic' ? 'font-label uppercase' : ''}`}>{t.artist}</div>
              </NameSwap>
            </div>
            <div className="flex shrink-0 items-center">
              {t.canLike && (
                <IconBtn label={t.liked ? 'Убрать из лайков' : 'Нравится'} on={t.liked} onClick={() => s.toggleLike()}>
                  {preset === 'cute' && t.liked ? <Sprite id="stitchedHeart" pixel={3} /> : <I.Heart size={18} fill={t.liked} />}
                </IconBtn>
              )}
              <AddPlayingButton s={s} />
            </div>
            <div className="min-w-1.5 flex-1" />
            <div className="flex items-center gap-4 max-[1120px]:gap-1">
              <IconBtn label={v.shuffleWanted ? 'Перемешивание включено: выключить' : 'Играть вперемешку'} on={v.shuffleWanted} disabled={!t.canShuffle} onClick={() => s.setShuffle(!v.shuffleWanted)}>
                <I.Shuffle size={17} />
              </IconBtn>
              <IconBtn label={REPEAT_LABEL[v.repeatWanted]} on={v.repeatWanted !== 'off'} onClick={() => s.cycleRepeat()}>
                {v.repeatWanted === 'one' ? <I.RepeatOne size={17} /> : <I.Repeat size={17} />}
              </IconBtn>
              <IconBtn label="Предыдущий" onClick={() => s.previous()}><I.Prev size={17} fill /></IconBtn>
              <div className="sq-halo size-[46px]">
                <motion.button
                  type="button" aria-label={t.playing ? 'Пауза' : 'Играть'} onClick={() => s.togglePlay()}
                  whileTap={{ scale: 0.92 }}
                  className="sq-play grid size-full place-items-center"
                >
                  {t.playing ? <I.Pause size={20} /> : <I.Play size={20} fill />}
                </motion.button>
              </div>
              <IconBtn label="Следующий" onClick={() => s.next()}><I.Next size={17} fill /></IconBtn>
              <SleepButton s={s} />
              <IconBtn label={v.queueOpen ? 'Закрыть очередь' : 'Очередь'} on={v.queueOpen} onClick={() => s.toggleQueue()}><I.QueueList size={17} /></IconBtn>
            </div>
            <div className="min-w-1.5 flex-1" />
            {/* narrow windows (860-1120 px): the percent hides and the slider shortens, so the track name keeps its room */}
            <div className="flex w-[250px] items-center justify-end gap-1.5 max-[1120px]:w-auto">
              <IconBtn label={v.muted ? 'Включить звук' : 'Выключить звук'} onClick={() => s.toggleMute()}>
                {v.muted || v.volume === 0 ? <I.VolumeOff size={16} /> : <I.Volume size={16} />}
              </IconBtn>
              <input type="range" min={0} max={100} value={shownVolume} aria-label="Громкость SoundQuar" title="Громкость SoundQuar"
                onChange={(e) => s.setVolume(Number(e.target.value) / 100)} className="h-1 w-20 cursor-pointer accent-accent max-[1120px]:w-14" />
              <span className="font-label w-10 text-[11px] tabular-nums text-ink-2 max-[1120px]:hidden">{shownVolume}%</span>
              <span className="contents max-[940px]:hidden"><EqualizerButton model={equalizer} /></span>
              <IconBtn label="Мини-плеер (Ctrl+Shift+M)" onClick={onMini}><I.Mini size={16} /></IconBtn>
              <span className="contents max-[1120px]:hidden"><IconBtn label="Открыть трек на сайте" onClick={() => void siteOpen(pathOf(t.url))}><I.External size={15} /></IconBtn></span>
            </div>
          </div>
          <div className="flex h-[30px] items-center gap-2.5">
            <Time s={s} side="left" />
            {ribs ? <SpineSeek s={s} bars={bars} height={28} className="flex-1" /> : <SeekBar s={s} id={t.url || t.title} bars={bars} />}
            <Time s={s} side="right" />
          </div>
        </motion.footer>
      )}
    </div>
  );
}

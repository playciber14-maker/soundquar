// The big "Сейчас играет" screen on the page: the tape (tapeview.ts) and what is pressed on it (Mac: NowPlaying/NowView.swift).
import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore, type CSSProperties, type ReactNode } from 'react';
import { motionMode } from '../lib/backdrop';
import { formatTime, volumePercent } from '../lib/player';
import { onWindowSeen, windowSeen } from '../lib/seen';
import type { PlayerStore } from '../lib/store';
import { NameSwap } from '../ui/flow/NameSwap';
import * as I from '../ui/icons';
import { useReduceMotion } from '../ui/LiveBackdrop';
import { REPEAT_LABEL } from '../ui/PlayerBar';
import { useQueueList } from '../ui/QueuePanel';
import { useDesign } from '../ui/design';
import { planOf, type Plan } from './layout';
import type { NowScreen, NowState } from './screen';
import type { Paper } from './song';
import { TapeView } from './tapeview';

/** `under`: the player card lies over the screen, so the tape rests. */
export function NowView({ now, store, paper, under }: { now: NowScreen; store: PlayerStore; paper: Paper; under: boolean }) {
  const { phase } = useSyncExternalStore(now.subscribe, now.getState);
  return phase === 'closed' ? null : <Screen now={now} store={store} paper={paper} under={under} />;
}

function Screen({ now, store: s, paper, under }: { now: NowScreen; store: PlayerStore; paper: Paper; under: boolean }) {
  const n = useSyncExternalStore(now.subscribe, now.getState), v = useSyncExternalStore(s.subscribeView, s.getView);
  const { effects } = useDesign(), still = motionMode(effects, useReduceMotion(), false) === 'still', calm = effects === 'calm';
  const root = useRef<HTMLDivElement>(null), host = useRef<HTMLDivElement>(null), tape = useRef<TapeView | null>(null);
  const [plan, setPlan] = useState<Plan>(() => planOf(1180, 748)), [shown, setShown] = useState(false);
  const first = useRef(paper);

  useLayoutEffect(() => {
    const box = host.current, all = root.current;
    if (!box || !all) return undefined;
    const t = new TapeView(first.current, now.hooks, now.tapeReported);
    tape.current = t;
    box.append(t.el);
    const size = () => setPlan((p) => (p.width === all.clientWidth && p.height === all.clientHeight ? p : planOf(all.clientWidth, all.clientHeight)));
    size(); t.measure();
    const ro = typeof ResizeObserver === 'function' ? new ResizeObserver(size) : null;
    ro?.observe(all);
    now.still = still || !windowSeen();
    t.setMotion({ still, calm });
    now.mounted(t);
    const before = document.activeElement;
    all.focus({ preventScroll: true });
    const id = setTimeout(() => setShown(true), now.still ? 0 : 140);
    return () => {
      clearTimeout(id); ro?.disconnect(); now.unmounted(t); t.dispose(); tape.current = null;
      if (before instanceof HTMLElement && before.isConnected && before !== document.body) before.focus({ preventScroll: true });
    };
    // the tape lives as long as the screen; what changes meanwhile goes in below
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [now]);
  useEffect(() => { now.still = still || !windowSeen(); tape.current?.setMotion({ still, calm }); }, [now, still, calm]);
  useEffect(() => {
    const on = () => { tape.current?.sleep(under || !windowSeen()); now.still = still || !windowSeen(); };
    on();
    return onWindowSeen(on);
  }, [now, under, still]);

  const seen = shown && n.phase !== 'closing';
  return (
    <div ref={root} role="dialog" aria-modal="true" aria-label="Сейчас играет" tabIndex={-1} data-now={n.phase}
      className="absolute inset-0 z-30 overflow-hidden outline-none select-none" style={{ pointerEvents: n.phase === 'closing' ? 'none' : undefined }}
      onMouseDown={(e) => { if ((e.target as HTMLElement).closest('button')) e.preventDefault(); }}>
      <div ref={host} className="absolute inset-0" />
      <div className="pointer-events-none absolute inset-0" style={{ opacity: seen ? 1 : 0, transition: `opacity ${seen ? 300 : 130}ms ease-out` }}>
        <Foot now={now} n={n} s={s} plan={plan} />
        <Aside now={now} n={n} s={s} plan={plan} />
        <div className="absolute top-3.5 right-4"><Btn label="Свернуть (Esc)" onClick={() => now.close()}><I.Down size={20} /></Btn></div>
        {v.notice && <div role="status" className="absolute inset-x-0 bottom-6 flex justify-center px-6"><span className="max-w-[620px] rounded-[18px] border border-line bg-surface px-4 py-2 text-center text-[13px] font-medium text-ink">{v.notice}</span></div>}
      </div>
    </div>
  );
}

/** A button of the big screen; `on`: in the colour of the cover. */
function Btn({ label, on, accent, disabled, pressed, tight, onClick, children }: { label: string; on?: boolean; accent?: string; disabled?: boolean; pressed?: boolean; tight?: boolean; onClick: () => void; children: ReactNode }) {
  return (
    // a disabled button shows no tooltip of its own, so the words stand on the box around it
    <span title={label} className="pointer-events-auto block shrink-0">
      <button type="button" aria-label={label} aria-pressed={pressed} disabled={disabled} onClick={onClick}
        className={`grid ${tight ? 'h-10 w-8' : 'size-10'} place-items-center rounded-full transition-[color,scale] duration-150 active:scale-[.92] disabled:pointer-events-none disabled:opacity-30 ${on ? '' : 'text-ink-2 enabled:hover:text-ink'}`} style={on ? { color: accent } : undefined}>{children}</button>
    </span>
  );
}

// ---- under the cover ------------------------------------------------------------------------------------------------------
function Times({ now, duration }: { now: NowScreen; duration: number }) {
  const at = useSyncExternalStore(now.subscribeSecond, now.getSecond);
  return (
    <div role="slider" tabIndex={0} aria-label="Перемотка" aria-valuemin={0} aria-valuemax={Math.round(duration)} aria-valuenow={Math.min(at, Math.round(duration))} aria-valuetext={`${formatTime(at)} из ${formatTime(duration)}`}
      className="flex h-4 justify-between text-[13px] leading-4 text-ink-3 tabular-nums"><span>{formatTime(at)}</span><span>{formatTime(duration)}</span></div>
  );
}

function wordsHelp(n: NowState): string {
  switch (n.lyrics.kind) {
    case 'off': return 'Поиск текстов выключен. Нажмите, чтобы включить';
    case 'looking': return 'Ищу текст…';
    case 'none': return n.piece ? 'Это отрывок трека: текст к нему не подставить' : 'У этого трека текста нет';
    default: return 'Текст песни';
  }
}

function Foot({ now, n, s, plan }: { now: NowScreen; n: NowState; s: PlayerStore; plan: Plan }) {
  const v = useSyncExternalStore(s.subscribeView, s.getView), t = v.track, big = !plan.narrow, volume = v.muted ? 0 : volumePercent(v.volume);
  const tight = plan.cover < 402;                          // the smallest window: all eight buttons still under the cover
  return (
    <div className="absolute left-0 px-6" style={{ top: plan.cover + 5, width: plan.cover, paddingTop: 9 }}>
      <Times now={now} duration={n.duration} />
      <div className="flex items-center gap-3" style={{ marginTop: big ? 6 : 4 }}>
        <div title={t.title} className="pointer-events-auto min-w-0 flex-1 overflow-hidden transition-opacity duration-150" style={{ height: big ? 56 : 48, opacity: v.skipping ? 0.4 : 1 }}>
          <NameSwap flow={s} id={t.url || t.title}>
            <div className="truncate font-bold tracking-[-0.4px]" style={{ fontSize: big ? 27 : 22, lineHeight: big ? '34px' : '28px' }}>{t.title || 'Без названия'}</div>
            <div className="truncate text-ink-2" style={{ fontSize: big ? 16 : 14.5, lineHeight: big ? '21px' : '19px' }}>{t.artist}</div>
          </NameSwap>
        </div>
        {t.canLike && <Btn label={t.liked ? 'Убрать из лайков' : 'Нравится'} on={t.liked} pressed={t.liked} accent={n.accent} onClick={() => s.toggleLike()}><I.Heart size={22} fill={t.liked} /></Btn>}
      </div>
      <div className="-ml-2 flex items-center justify-between" style={{ marginTop: big ? 12 : 6 }}>
        <div className="flex items-center" style={{ gap: big ? 6 : 0 }}>
          <Btn tight={tight} label={v.shuffleWanted ? 'Перемешивание включено: выключить' : 'Играть вперемешку'} on={v.shuffleWanted} pressed={v.shuffleWanted} accent={n.accent} disabled={!t.canShuffle} onClick={() => s.setShuffle(!v.shuffleWanted)}><I.Shuffle size={18} /></Btn>
          <Btn tight={tight} label="Предыдущий трек" onClick={() => s.previous()}><I.Prev size={20} fill /></Btn>
          <button type="button" title={t.playing ? 'Пауза' : 'Играть'} aria-label={t.playing ? 'Пауза' : 'Играть'} onClick={() => s.togglePlay()}
            className="pointer-events-auto mx-1.5 grid size-[54px] shrink-0 place-items-center rounded-full transition-[background-color,color,scale] duration-200 active:scale-[.92]" style={{ background: n.accent, color: n.on }}>
            {t.playing ? <I.Pause size={24} /> : <I.Play size={24} fill className="translate-x-[1px]" />}
          </button>
          <Btn tight={tight} label="Следующий трек" onClick={() => s.next()}><I.Next size={20} fill /></Btn>
          <Btn tight={tight} label={REPEAT_LABEL[v.repeatWanted]} on={v.repeatWanted !== 'off'} pressed={v.repeatWanted !== 'off'} accent={n.accent} onClick={() => s.cycleRepeat()}>{v.repeatWanted === 'one' ? <I.RepeatOne size={18} /> : <I.Repeat size={18} />}</Btn>
        </div>
        <div className="flex items-center" style={{ gap: big ? 2 : 0 }}>
          <Btn tight={tight} label={wordsHelp(n)} on={n.tab === 'words' && n.hasWords && n.lyrics.kind !== 'off'} accent={n.accent} disabled={!n.hasWords} onClick={() => now.openWords()}><I.Words size={19} /></Btn>
          <Btn tight={tight} label={n.tab === 'queue' ? 'Закрыть очередь' : 'Очередь'} on={n.tab === 'queue'} pressed={n.tab === 'queue'} accent={n.accent} onClick={() => now.setTab(n.tab === 'queue' ? 'words' : 'queue')}><I.QueueList size={19} /></Btn>
        </div>
        <div className="flex items-center gap-1.5">
          <Btn tight={tight} label={v.muted ? 'Включить звук' : 'Выключить звук'} onClick={() => s.toggleMute()}>{v.muted || v.volume === 0 ? <I.VolumeOff size={18} /> : <I.Volume size={18} />}</Btn>
          {big && <input type="range" min={0} max={100} value={volume} aria-label="Громкость SoundQuar" title="Громкость SoundQuar" onChange={(e) => s.setVolume(Number(e.target.value) / 100)} className="sq-now-volume pointer-events-auto w-[88px] cursor-pointer" style={{ '--to': `${volume}%`, '--full': n.accent } as CSSProperties} />}
        </div>
      </div>
    </div>
  );
}

// ---- to the right of the sound --------------------------------------------------------------------------------------------
function Aside({ now, n, s, plan }: { now: NowScreen; n: NowState; s: PlayerStore; plan: Plan }) {
  const loose = n.lyrics.kind === 'ready' && n.lyrics.lyrics.kind === 'loose' ? n.lyrics.lyrics.lines : null;
  return (
    <div className="absolute inset-y-0" style={{ left: plan.textX, right: 0 }}>
      <div key={n.side} className="sq-now-side absolute inset-0">
        {n.side === 'question' && <Question n={n} top={plan.needle - 74} answer={(yes) => now.lyrics.decide(yes)} />}
        {n.side === 'loose' && loose && <Loose lines={loose} plan={plan} />}
        {n.side === 'queue' && <Queue s={s} plan={plan} />}
      </div>
      {n.lyrics.kind === 'ready' && n.tab === 'words' && <span className="absolute bottom-3.5 text-[11.5px] text-ink-3" style={{ right: plan.narrow ? 14 : 24 }}>Текст: LRCLIB</span>}
    </div>
  );
}

/** Asked once, on the screen itself; nothing is sent before "Искать". */
function Question({ n, top, answer }: { n: NowState; top: number; answer: (yes: boolean) => void }) {
  const b = 'h-9 rounded-full px-[18px] text-sm font-semibold transition-[scale,background-color] duration-150 active:scale-[.94]';
  return (
    <div className="pointer-events-auto absolute max-w-[380px] pr-6" style={{ top: Math.max(56, top) }}>
      <h2 className="text-[22px] leading-7 font-bold">Искать тексты песен?</h2>
      <p className="mt-2.5 text-[14.5px] leading-[1.4] text-ink-2">Название, исполнитель и длина трека уйдут на lrclib.net, открытую базу текстов. Ответ можно поменять в настройках.</p>
      <div className="mt-4 flex gap-2.5">
        <button type="button" onClick={() => answer(true)} className={b} style={{ background: n.accent, color: n.on }}>Искать</button>
        <button type="button" onClick={() => answer(false)} className={`${b} border-[1.5px] border-line hover:bg-fade/5`}>Не надо</button>
      </div>
    </div>
  );
}

/** Words nobody has put seconds to: they stand still and are read like a page. */
function Loose({ lines, plan }: { lines: string[]; plan: Plan }) {
  const size = plan.font * 0.78, mask = 'linear-gradient(to bottom, transparent, #000 12%, #000 86%, transparent 98%)';
  return (
    <div tabIndex={0} aria-label="Текст песни" className="pointer-events-auto absolute inset-y-0 left-0 overflow-y-auto pr-4 font-medium outline-none [scrollbar-width:none]" style={{ width: plan.textWidth, fontSize: size, lineHeight: 1.3, paddingTop: plan.needle * 0.42, paddingBottom: 130, maskImage: mask }}>
      {lines.map((l, i) => (l ? <p key={i} style={{ marginBottom: size * 0.38 }}>{l}</p> : <div key={i} style={{ height: size }} />))}
    </div>
  );
}

/** What comes next, in the place of the words. The rows are those of the queue screen. */
function Queue({ s, plan }: { s: PlayerStore; plan: Plan }) {
  const { n, tail, scrolls, list } = useQueueList(s);
  return (
    <div className="pointer-events-auto absolute bottom-0 left-0 flex flex-col" style={{ top: 26, right: plan.narrow ? 54 : 70 }}>
      <div className="flex h-[30px] shrink-0 items-center justify-between pl-1">
        <h2 className="text-[17px] font-semibold">{n > 0 ? 'Дальше' : 'Дальше ничего нет'}</h2>
        {n > 0 && <button type="button" onClick={() => s.clearUpcoming()} className="rounded-full px-2.5 py-1 text-xs text-ink-2 hover:bg-fade/10 hover:text-ink">Очистить следующее</button>}
      </div>
      <div {...scrolls} className="mt-1.5 min-h-0 flex-1 overflow-x-hidden overflow-y-auto pb-6 [scrollbar-width:none]">
        {list}
        <div className="px-1 pt-3 text-xs text-ink-3">{tail}</div>
      </div>
    </div>
  );
}

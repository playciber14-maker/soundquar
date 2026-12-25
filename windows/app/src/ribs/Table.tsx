// The top of Home in "На рёбрах": a light table with the playing track cut on an X-ray, the next tracks hanging as films and
// the spine to seek along (Mac: Pages/RibsTable.swift). The moving pictures are one canvas (xray/); words and buttons lie over it.
import { useEffect, useMemo, useRef, useState, useSyncExternalStore, type CSSProperties, type ReactNode } from 'react';
import type { PlayerStore } from '../lib/store';
import type { Track } from '../lib/models';
import { formatTime } from '../lib/player';
import { siteOpen } from '../lib/tauri';
import { useDesign } from '../ui/design';
import { useReduceMotion } from '../ui/LiveBackdrop';
import { useWaveform } from '../ui/useWaveform';
import * as I from '../ui/icons';
import { HAND, PLAIN, fitTitle, handStyle, lineOf, titleHeight, useHandFont } from './hand';
import { PencilLine } from './ornaments';
import { tally } from './pencil';
import { days, daysText } from './plural';
import { daysLeft } from './season';
import { XRay } from './xray/XRay';
import type { Next } from './xray/view';
import { tableLayout } from './xray/layout';

type PlayerView = ReturnType<PlayerStore['getView']>;

/** A track title written on the film with a red grease pencil. */
export function PencilTitle({ text, size, width, id }: { text: string; size: number; width: number; id: string }) {
  const ready = useHandFont();
  const { effects } = useDesign();
  const f = useMemo(() => fitTitle(text, size, width), [text, size, width, ready]);      // eslint-disable-line react-hooks/exhaustive-deps
  // written anew when the track changes, not when the page opens
  const first = useRef(id), again = first.current !== id;
  if (again) first.current = '';
  const line = lineOf(f.hand) * f.size;
  return (
    <h1 key={id} title={text} className={again && effects !== 'off' ? 'sq-written' : ''} style={{ color: 'var(--color-accent)', fontFamily: f.hand ? HAND : PLAIN, fontSize: f.size, fontWeight: f.hand ? 400 : 600, letterSpacing: '-.02em', lineHeight: `${line}px`, height: titleHeight(f), width: width + 14 }}>
      {f.lines.map((s, i) => <span key={i} className="block overflow-hidden text-ellipsis whitespace-nowrap" style={{ marginTop: i ? -f.size * 0.3 : 0, padding: '0 8px', marginLeft: -8, marginRight: -8 }}>{s}{i + 1 < f.lines.length ? ' ' : ''}</span>)}
      <PencilLine width={Math.max(60, f.width * 0.86)} thick={(5 * size) / 92} seed={([...id].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 97, 0)) + 3} style={{ marginLeft: 6, marginTop: f.lines.length > 1 ? 2 : -f.size * 0.13 }} />
    </h1>
  );
}

/** The artist under the title: comes in with a new title, not when the page opens. */
function Artist({ id, name, style }: { id: string; name: string; style: CSSProperties }) {
  const first = useRef(id), again = first.current !== id;
  if (again) first.current = '';
  return <div key={id} title={name} className={`truncate text-ornament ${again ? 'sq-by' : ''}`} style={style}>{name}</div>;
}

/** Another track: the old words are rubbed out while the new ones are being written. */
function Rubbed({ id, children }: { id: string; children: ReactNode }) {
  const { effects } = useDesign(), reduce = useReduceMotion();
  const last = useRef({ id, words: children }), [old, setOld] = useState<{ id: string; n: number; words: ReactNode } | null>(null);
  let now = old;
  if (last.current.id !== id) { now = effects === 'off' || reduce ? null : { id, n: (old?.n ?? 0) + 1, words: last.current.words }; setOld(now); }
  last.current = { id, words: children };
  return (
    <div className="relative">
      {children}
      {now && <div key={now.n} aria-hidden className="sq-rubbed pointer-events-none absolute inset-x-0 top-0 select-none" onAnimationEnd={(e) => { if (e.target === e.currentTarget) setOld(null); }}>{now.words}</div>}
    </div>
  );
}

/** "До Нового года" with a pencil stroke for every day left, the fifth across the four before it. */
function NewYearCount({ unit, style }: { unit: number; style: CSSProperties }) {
  const left = daysLeft(new Date()), z = Math.max(0.72, unit), rows = left === null ? 0 : Math.ceil(left / 15);
  const words = { fontFamily: HAND, fontSize: 30 * z, lineHeight: 1.25 };
  return (
    <div role="img" aria-label={left === null ? 'С Новым годом!' : `До Нового года ${daysText(left)}`} className="pointer-events-none absolute z-[1] text-ornament" style={style}>
      <div className="whitespace-nowrap" style={words}>{left === null ? 'С Новым годом!' : 'До Нового года'}</div>
      {left !== null && (left <= 31
        ? <svg aria-hidden width={204 * z} height={rows * 44 * z} viewBox={`0 0 204 ${rows * 44}`} className="block overflow-visible" style={{ marginTop: 8 * z }}><path d={tally(left)} fill="currentColor" /></svg>
        : <div className="whitespace-nowrap" style={{ ...words, marginTop: 8 * z }}>{left} {days(left)}</div>)}
    </div>
  );
}

export function RibsTable({ player, view, waveformFor, mixTracks, hasMix, loading, onSwim, onMixTrack, onOpenMix, onRefresh }: {
  player: PlayerStore; view: PlayerView; waveformFor: (u: string) => Promise<number[]>; mixTracks: Track[]; hasMix: boolean; loading: boolean;
  onSwim: () => void; onMixTrack: (t: Track) => void; onOpenMix?: () => void; onRefresh: () => void;
}) {
  const { newYear } = useDesign();
  const queue = useSyncExternalStore(player.subscribeQueue, player.getQueue);
  const box = useRef<HTMLElement>(null);
  const [width, setWidth] = useState(0);
  useEffect(() => {
    const el = box.current!;
    const ro = new ResizeObserver(() => setWidth(el.clientWidth));
    setWidth(el.clientWidth); ro.observe(el);
    return () => ro.disconnect();
  }, []);
  // what plays now, whatever list it came from; otherwise the first track of the mix
  const live = view.hasTrack, first = mixTracks[0];
  const track = live ? { id: view.track.url || view.track.title, url: view.track.url || null, title: view.track.title, artist: view.track.artist, seconds: 0 }
    : first ? { id: first.permalinkUrl ?? String(first.id), url: first.permalinkUrl, title: first.title, artist: first.artist, seconds: first.durationMs / 1000 } : null;
  const bars = useWaveform(waveformFor, track?.url ?? null);
  const upcoming = useMemo(() => {
    if (live && queue.upcoming.length > 0) return queue.upcoming.slice(0, 4).map((e) => ({ key: `q${e.key}`, track: e.track, play: () => player.playQueued(e.key) }));
    return mixTracks.filter((t) => (t.permalinkUrl ?? String(t.id)) !== track?.id).slice(0, 4).map((t) => ({ key: `m${t.id}`, track: t, play: () => onMixTrack(t) }));
  }, [live, queue, mixTracks, track?.id, player, onMixTrack]);
  const next = useMemo<Next[]>(() => upcoming.map((u) => ({ key: u.key, title: u.track.title || 'Без названия', detail: `${u.track.artist}, ${formatTime(u.track.durationMs / 1000)}` })), [upcoming]);
  const ready = useHandFont();
  const name = track ? track.title.trim() || 'Без названия' : '';
  const l0 = tableLayout(Math.max(1, width), newYear, 0);
  const words = useMemo(() => (name ? titleHeight(fitTitle(name, l0.titleSize, l0.titleWidth)) - 0.16 * l0.titleSize + 6 * l0.u + l0.artistSize * 1.26 : 0), [name, l0.titleSize, l0.titleWidth, l0.artistSize, l0.u, ready]);   // eslint-disable-line react-hooks/exhaustive-deps
  const l = tableLayout(Math.max(1, width), newYear, words);
  return (
    <section ref={box} aria-label="Сейчас на столе" className="relative overflow-hidden" style={{ height: l.height, background: 'var(--color-content-top)' }}>
      {width > 0 && <>
        <div className="absolute z-[1]" style={{ left: l.titleX, top: l.titleY - 0.16 * l.titleSize }}>
          {track ? <Rubbed id={track.id}>
            <PencilTitle text={name} size={l.titleSize} width={l.titleWidth} id={track.id} />
            <Artist id={track.id} name={track.artist} style={{ ...handStyle(track.artist, l.artistSize), lineHeight: `${l.artistSize * 1.26}px`, marginTop: 6 * l.u, paddingLeft: 8 * l.u, width: l.titleWidth }} />
          </Rubbed> : <p className="pt-5 text-[17px] text-ink-2" style={{ width: l.titleWidth }}>{loading ? 'Собираю ваш поток…' : 'Персональный микс SoundCloud не найден в ваших подборках.'}</p>}
        </div>
        <div className="absolute z-[1] flex items-center gap-1" style={{ left: l.titleX + 6 * l.u, top: l.actionsY }}>
          <button type="button" onClick={onSwim} disabled={view.starting || (!hasMix && !first)} className="sq-btn sq-btn-primary flex items-center gap-2 px-5 py-2.5 text-[15px] whitespace-nowrap disabled:opacity-60"><I.Play size={15} fill />{view.starting ? 'Запускаю…' : 'Плыть по течению'}</button>
          {onOpenMix && <button type="button" onClick={onOpenMix} className="sq-btn sq-btn-ghost px-4 py-2.5 text-[15px] whitespace-nowrap">Весь микс</button>}
          <button type="button" aria-label="Обновить течение" title="Обновить" onClick={onRefresh} disabled={loading} className="sq-icon grid size-10 place-items-center text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
          <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => void siteOpen('/')} className="sq-icon grid size-10 place-items-center text-ink"><I.External size={18} /></button>
        </div>
        {newYear && <NewYearCount unit={l.u} style={{ left: Math.min(l.tallyX, width - 208 * Math.max(0.72, l.u)), top: l.titleY + 4 * l.u }} />}
      </>}
      <XRay kind="table" className="!absolute inset-0" clock={player} track={track?.id ?? ''} bars={bars} live={live} liked={live && view.track.liked} duration={track?.seconds ?? 0} next={next} words={words}
        onSeek={(f) => player.seek(f)} onFilm={(k) => upcoming.find((u) => u.key === k)?.play()} />
    </section>
  );
}

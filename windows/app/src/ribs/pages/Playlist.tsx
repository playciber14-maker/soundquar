// Playlist page of "На рёбрах" (Mac: Pages/Ribs/RibsPlaylist.swift): the paper envelope with its record on the left, the tracks on the
// right, each with a bone as long as it lasts. While the playlist plays, its record is out of the envelope and turns.
import { memo, useLayoutEffect, useRef, type ReactNode, type RefObject } from 'react';
import { compact, type Track } from '../../lib/models';
import { formatTime } from '../../lib/player';
import { KIND_LABELS, kindOf, type PlaylistRef, type PlaylistRow, type PlaylistView } from '../../lib/playlist';
import type { PlayerStore } from '../../lib/store';
import { hex } from '../../lib/design';
import * as I from '../../ui/icons';
import { useTrackMenu } from '../../ui/QueuePanel';
import { useHover } from '../cards';
import { WellField } from '../controls';
import { hash } from '../disc';
import { RIBS } from '../film';
import { HAND, PLAIN, fitTitle, lineOf, useHandFont } from '../hand';
import { PlaylistRecord } from '../motion';
import { curve, wax, type Pt } from '../pencil';
import { tracks as tracksWord } from '../plural';
import { Rows, frame, useRoom } from '../shelf';
import { BoneStrip, FilmDisc, FishFilm, HandText, RibsBack, SmallPrint, Waiting, Words, usePaper, useWidth } from '../things';

const ROW = 54, TILT = -1.2, PAPER_PAD = 22, LEFT = 474, LEFT_H = 638;
/** How long the bone of a track is: a share of the longest one here, never too short to see. */
export const boneWidth = (ms: number, most: number, room: number) => Math.max(60, room * Math.min(1, Math.max(1, ms) / Math.max(1, most)));

export function RibsPlaylist({ view: v, playlist, player, from, starting, duration, isPlaying, onTrack, onPlayAll, onSite, onBack, onQuery, onRetry, onMore, end }: {
  view: PlaylistView; playlist: PlaylistRef; player: PlayerStore; from: string; starting: boolean; duration: string | null; isPlaying: (t: Track) => boolean; onTrack: (t: Track) => void;
  onPlayAll: () => void; onSite: () => void; onBack: () => void; onQuery: (q: string) => void; onRetry: () => void; onMore: () => void; end: RefObject<HTMLDivElement | null>;
}) {
  const [box, W] = useWidth<HTMLDivElement>(), { w, inner } = frame(W), wide = w >= 1060, info = v.info;
  const all = v.rows.map((r) => r.track), on = all.some(isPlaying), kind = info?.kind ?? kindOf(playlist), total = v.total || playlist.trackCount, likes = info?.likes ?? playlist.likes, by = info?.owner || playlist.subtitle;
  const fields: [string, string][] = [];
  if (by) fields.push([kind === 'playlist' || kind === 'album' ? 'Автор' : 'О чём', by]);
  if (total > 0) fields.push(['Внутри', `${total} ${tracksWord(total)}`]);
  if (duration) fields.push(['Время', duration]);
  if (likes > 0) fields.push(['Нравится', compact(likes)]);
  const title = info?.title || playlist.title || 'Без названия', canPlay = v.state === 'ready' || !!info?.permalinkUrl;

  const back = <RibsBack title={from} onClick={onBack} />;
  const envelope = (k: number) => <Envelope k={k} kind={KIND_LABELS[kind]} title={title} fields={fields} art={info?.artworkUrl ?? playlist.artworkUrl ?? all[0]?.artworkUrl ?? null} seed={hash(playlist.id) % 997} on={on} clock={player} />;
  const buttons = (
    <>
      <button type="button" onClick={onPlayAll} disabled={starting || !canPlay} className="sq-btn sq-btn-primary flex items-center gap-2.5 px-[22px] py-3 text-[16px] whitespace-nowrap disabled:opacity-60"><I.Play size={16} fill />{starting ? 'Запускаю…' : 'Играть'}</button>
      <button type="button" onClick={onSite} className="sq-btn sq-btn-ghost flex items-center gap-2.5 px-[22px] py-3 text-[16px] whitespace-nowrap"><I.External size={16} />Открыть на сайте</button>
    </>
  );
  return (
    <div ref={box} className="pb-[30px]">
      {W > 0 && (wide ? (
        <div className="mx-auto flex items-start" style={{ width: w }}>
          <Beside height={LEFT_H} width={LEFT}>
            <div className="h-[38px] pl-3.5">{back}</div>
            <div className="pl-[40px]">{envelope(1)}</div>
            <div className="flex gap-1 pt-[30px] pl-[40px]">{buttons}</div>
          </Beside>
          <div className="pt-9"><Tracks v={v} width={w - LEFT - 36} player={player} isPlaying={isPlaying} onTrack={onTrack} onQuery={onQuery} onRetry={onRetry} onMore={onMore} end={end} /></div>
        </div>
      ) : (
        <div className="mx-auto pt-3.5" style={{ width: inner }}>
          <div className="-ml-3">{back}</div>
          <div className="flex items-end gap-[30px] pt-1 pb-6">{envelope(0.74)}<div className="flex flex-col items-start gap-1 pb-2.5">{buttons}</div></div>
          <Tracks v={v} width={inner} player={player} isPlaying={isPlaying} onTrack={onTrack} onQuery={onQuery} onRetry={onRetry} onMore={onMore} end={end} />
        </div>
      ))}
    </div>
  );
}

/** Stays next to the list while it scrolls. In a window too low for all of it, its lower end stays in sight. */
function Beside({ width, height, children }: { width: number; height: number; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null), room = useRoom(ref), top = room > 0 ? Math.min(0, room - height) : 0;
  return <div ref={ref} className="sticky shrink-0 pt-3" style={{ width, top, height }}>{children}</div>;
}

const NOTCH: [number, number, number] = [140, 280, 43], LINES = [198, 240, 282, 324];
/** Under the title, as long as most of it. */
const under = (w: number) => wax(Array.from({ length: 12 }, (_, i): Pt => [32 + (i * w) / 11, 143 + Math.sin(i * 0.9) * 1.8 - i * 0.4]), 3.6, 4);
function Envelope({ k, kind, title, fields, art, seed, on, clock }: { k: number; kind: string; title: string; fields: [string, string][]; art: string | null; seed: number; on: boolean; clock: PlayerStore }) {
  useHandFont();
  const sheet = usePaper(400, 348, NOTCH, LINES, 28), fit = fitTitle(title, 62, 344), two = fit.lines.length > 1;
  return (
    <div style={{ width: 400 * k, height: 486 * k }}>
      <div className="relative origin-top-left" style={{ width: 400, height: 486, transform: k === 1 ? undefined : `scale(${k})` }}>
        <div aria-hidden className="absolute" style={{ left: 48, top: 0, width: 336, height: 336, transform: `translateY(${on ? 0 : 26}px)`, transition: 'transform .55s cubic-bezier(.77,0,.175,1)' }}>
          <span className="absolute inset-[5px] rounded-full" style={{ boxShadow: '0 5px 14px rgba(16,32,46,.3)' }} />
          <PlaylistRecord url={art} seed={seed} size={336} lit={on} clock={clock} />
        </div>
        <div className="absolute left-0" style={{ top: 138, width: 400, height: 348, transform: `rotate(${TILT}deg)`, color: hex(RIBS.ink) }}>
          {sheet ? <img alt="" aria-hidden draggable={false} src={sheet} className="pointer-events-none absolute max-w-none" style={{ left: -PAPER_PAD, top: -PAPER_PAD, width: 400 + PAPER_PAD * 2, height: 348 + PAPER_PAD * 2 }} /> : <span aria-hidden className="absolute inset-x-0 top-11 bottom-0" style={{ background: hex(RIBS.kraft) }} />}
          <span className="absolute text-[15px]" style={{ left: 28, top: 24 }}>{kind}</span>
          <h1 title={title} className="absolute flex flex-col justify-end" style={{ left: 28, top: two ? 44 : 58, width: 346, height: 92, color: '#b8190f', fontFamily: fit.hand ? HAND : PLAIN, fontWeight: fit.hand ? 400 : 600, fontSize: fit.size, letterSpacing: '-.02em', lineHeight: lineOf(fit.hand) }}>
            {fit.lines.map((l, i) => <span key={i} className="block overflow-hidden text-ellipsis whitespace-nowrap" style={{ marginTop: i ? -fit.size * 0.3 : 0, padding: '0 4px', marginInline: -4 }}>{l}</span>)}
          </h1>
          <svg aria-hidden className="pointer-events-none absolute inset-0 size-full overflow-visible"><path d={under(Math.max(80, fit.width * 0.78))} fill={hex(RIBS.pencil)} /></svg>
          <dl>
            {fields.map(([name, value], i) => <div key={name} className="absolute flex items-end" style={{ left: 28, top: 163 + i * 42, width: 344, height: 36 }}><dt className="w-[104px] shrink-0 pb-[3px] text-[15px]">{name}</dt><dd className="min-w-0"><HandText text={value} size={28} width={240} /></dd></div>)}
          </dl>
        </div>
      </div>
    </div>
  );
}

function Tracks({ v, width: w, player, isPlaying, onTrack, onQuery, onRetry, onMore, end }: { v: PlaylistView; width: number; player: PlayerStore; isPlaying: (t: Track) => boolean; onTrack: (t: Track) => void; onQuery: (q: string) => void; onRetry: () => void; onMore: () => void; end: RefObject<HTMLDivElement | null> }) {
  if (v.state === 'failed') return <div className="flex flex-col items-start gap-2 pt-3.5" style={{ width: w }}><p role="alert" className="text-[16px] text-accent">{v.message ?? 'Не удалось загрузить плейлист.'}</p><button type="button" onClick={onRetry} className="sq-btn sq-btn-ghost -ml-4 flex items-center gap-2 px-4 py-2 text-[16px]"><I.Refresh size={16} />Повторить</button></div>;
  if (v.state !== 'ready') return <div className="pt-3.5" style={{ width: w }}><Waiting>Загружаю треки…</Waiting></div>;
  const most = v.rows.reduce((a, r) => Math.max(a, r.track.durationMs), 1), bone = Math.min(250, Math.max(96, (w - 60) * 0.31)), searching = v.query.trim() !== '';
  return (
    <div style={{ width: w }}>
      <div className="flex items-center gap-3.5 pb-6 pl-1">
        <WellField value={v.query} onChange={onQuery} label="Найти в плейлисте" prompt="Найти в плейлисте" count={v.rows.length} style={{ width: Math.min(420, w * 0.56), flexShrink: 0 }} />
        {v.rows.length > 0 && <SmallPrint className="min-w-0 truncate">Чем длиннее кость, тем длиннее трек</SmallPrint>}
      </div>
      {v.rows.length === 0 && v.remaining === 0 && !v.loadingMore && (searching ? <div role="status" className="flex items-center gap-[22px] pt-2.5"><FishFilm width={220} /><HandText text="Здесь такого нет" size={34} /></div> : <Words>В этом плейлисте пока нет треков.</Words>)}
      <Rows items={v.rows} row={ROW} keyOf={(r) => `${r.index}-${r.track.id}`}>
        {(r) => <Row r={r} on={isPlaying(r.track)} width={boneWidth(r.track.durationMs, most, bone)} room={bone} plain={w < 620} hours={most >= 3_600_000} player={player} onTrack={onTrack} />}
      </Rows>
      {v.remaining > 0 && !v.moreError && <div ref={end} className="pt-3"><Waiting>{searching ? 'Ищу по всему списку…' : `Загружаю ещё, осталось ${v.remaining}`}</Waiting></div>}
      {v.moreError && <p role="alert" className="pt-3 text-[16px] text-[#7d5200]">Не удалось догрузить: {v.moreError} <button type="button" onClick={onMore} className="underline">Повторить</button></p>}
    </div>
  );
}

/** A track: its number by hand, the record, the bone as long as it lasts. */
const Row = memo(function Row({ r, on, width, room, plain, hours, player, onTrack }: { r: PlaylistRow; on: boolean; width: number; room: number; plain: boolean; hours: boolean; player: PlayerStore; onTrack: (t: Track) => void }) {
  const t = r.track, menu = useTrackMenu(t), [hover, over] = useHover();
  return (
    <button type="button" onClick={() => onTrack(t)} {...menu} {...over} aria-current={on ? 'true' : undefined} aria-label={`${r.index + 1}. ${t.title || 'Без названия'}, ${t.artist}, ${formatTime(t.durationMs / 1000)}`} className="sq-row flex w-full items-center gap-4 pr-2 text-left" style={{ height: ROW - 4, marginTop: 2 }}>
      <span className="flex w-[38px] shrink-0 justify-end"><HandText text={String(r.index + 1)} size={26} width={38} color={on ? 'var(--color-accent)' : undefined} /></span>
      <FilmDisc url={t.artworkUrl ?? t.artistAvatarUrl} seed={t.id} size={42} lit={hover || on} />
      <span className="min-w-0 flex-1">
        <span className={`block truncate text-[16.5px] leading-[20px] font-semibold ${on ? 'text-accent' : 'text-ink'}`}>{t.title || 'Без названия'}</span>
        <span className="block truncate text-[15px] leading-[18px] text-ink-2">{t.artist}</span>
      </span>
      <span className="relative block shrink-0" style={{ width: room }}><BoneStrip width={width} height={26} />{on && <PlayedBone width={width} clock={player} />}</span>
      {!plain && <span title="Прослушиваний" className="w-[70px] shrink-0 truncate text-right text-[16px] text-ink-3">{t.playbackCount > 0 ? compact(t.playbackCount) : ''}</span>}
      <span className="shrink-0 text-right text-[16px] tabular-nums text-ink" style={{ width: hours ? 62 : 40 }}>{formatTime(t.durationMs / 1000)}</span>
    </button>
  );
});

/** The red part of the playing track's bone with a pencil mark. It follows the clock by itself: the list is not drawn again. */
function PlayedBone({ width, clock }: { width: number; clock: PlayerStore }) {
  const red = useRef<HTMLSpanElement>(null), mark = useRef<SVGSVGElement>(null);
  useLayoutEffect(() => {
    let drawn = -1;
    const set = () => {
      const c = clock.getClock(), x = c.duration > 0 ? width * Math.min(1, Math.max(0, c.position / c.duration)) : 0;
      if (Math.abs(x - drawn) < 0.5) return;
      drawn = x;
      red.current!.style.clipPath = `inset(0 ${(width - x).toFixed(1)}px 0 0)`;
      mark.current!.style.transform = `translateX(${(Math.min(width - 2, Math.max(2, x)) - 5).toFixed(1)}px)`;
    };
    set();
    return clock.subscribeClock(set);
  }, [clock, width]);
  return (
    <span aria-hidden className="pointer-events-none absolute inset-0">
      <span ref={red} className="absolute inset-y-0 left-0 block" style={{ width }}><BoneStrip width={width} height={26} tint="red" /></span>
      <svg ref={mark} width="10" height="42" className="absolute left-0 overflow-visible" style={{ top: -8 }}><path d={curve([5, 1], [5, 41], 1, 3.2, 4)} fill="var(--color-accent)" /></svg>
    </span>
  );
}

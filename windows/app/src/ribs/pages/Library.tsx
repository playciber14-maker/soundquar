// Library of "На рёбрах" (Mac: Pages/Ribs/RibsLibrary.swift): your hand on film, a genre in every finger, lit as far as you listen
// to it; below, the card index.
import { useEffect, useMemo, useState, type PointerEvent } from 'react';
import { greeting, releaseDate, type MonthStats, type PlaylistItem, type Track } from '../../lib/models';
import type { GenreFingerprint } from '../../lib/genres';
import type { LibraryModel, LibraryView } from '../../lib/library';
import type { PlayerStore } from '../../lib/store';
import { FRESH } from '../../lib/models';
import { siteOpen } from '../../lib/tauri';
import { useDesign } from '../../ui/design';
import * as I from '../../ui/icons';
import { NewPlaylistButton } from '../../ui/NewPlaylist';
import { usePlaylistBook } from '../../ui/TrackMenu';
import { RibsArtistCard, RibsPlaylistCard, RibsTrackCard, RibsTrackRow, artistCardHeight, playlistCardHeight, trackCardHeight, TRACK_ROW } from '../cards';
import { DividerTabs } from '../controls';
import { handStyle } from '../hand';
import { ago, days, plays } from '../plural';
import { ShelfGrid, frame } from '../shelf';
import { bulb, finger, fingerAt, fingerEnd, handBoxes, type Box, type Name, type Tint } from '../still';
import { Developed, FilmClip, FilmPicture, FilmTitle, GenreLabel, HandText, HangingFilm, Leaders, RibsSync, SmallPrint, Waiting, Words, useWidth, type Leader } from '../things';

export type LibraryTab = 'overview' | 'likes' | 'playlists' | 'albums' | 'artists';
type Snapshot = NonNullable<LibraryView['snapshot']>;

/** A genre and its finger. The longest finger gets the biggest share: middle, index, ring, thumb, little one. */
export interface Finger { id: number; name: string; percent: number; share: number }
export function fingers(fp: GenreFingerprint | null | undefined): Finger[] {
  const own = (fp?.shares ?? []).filter((s) => !s.isOther).slice(0, 5), top = Math.max(1, ...own.map((s) => s.percent));
  return own.map((s, i) => ({ id: [2, 1, 3, 0, 4][i], name: s.name, percent: s.percent, share: s.percent / top }));
}
/** Finger tips and the forearm on the film, 0...1. */
const TIPS = [[7, 50], [24, 14], [46, 9], [65, 14], [81, 30], [61, 122]].map(([x, y]) => [(x * 2.75) / 280, (y * 2.75 + 14) / 400] as const);

function Hand({ w, h, own, lit, onLit }: { w: number; h: number; own: Finger[]; lit: number | null; onLit: (i: number | null) => void }) {
  const { newYear } = useDesign(), [boxes, setBoxes] = useState<Box[]>([]);
  useEffect(() => { let alive = true; void handBoxes().then((b) => { if (alive) setBoxes(b); }); return () => { alive = false; }; }, []);
  const film = useMemo<Name[]>(() => (newYear ? ['hand', 'hand-ball'] : ['hand']), [newYear]);
  const move = (e: PointerEvent<HTMLElement>) => {
    const r = e.currentTarget.getBoundingClientRect(), f = fingerAt((e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height), to = f !== null && own.some((x) => x.id === f) ? f : null;
    if (to !== lit) onLit(to);
  };
  return (
    <div onPointerMove={move} onPointerLeave={() => onLit(null)} className="absolute inset-0">
      <FilmPicture names={film} at={w} />
      {own.map((f) => {
        const b = boxes[f.id], tint: Tint = newYear ? bulb(f.id) : 'red';
        return b && <div key={f.id} className="pointer-events-none absolute transition-opacity duration-150" style={{ left: b.x * w, top: b.y * h, width: b.w * w, height: b.h * h, opacity: lit === null || lit === f.id ? 1 : 0.18 }}>
          <Developed id={`finger ${f.id} ${fingerEnd(f.share)} ${tint} ${film.join('+')}`} make={() => finger(f.id, f.share, tint, film)} at={b.w * w} />
        </div>;
      })}
    </div>
  );
}

/** The last days as vertebrae, the more music the taller. */
function Month({ m }: { m: MonthStats }) {
  const last = m.perDay.slice(-Math.max(7, Math.min(30, m.spanDays))), most = Math.max(1, ...last), step = Math.min(18, 166 / Math.max(1, last.length));
  return (
    <div className="flex items-center gap-5">
      <div aria-hidden className="flex h-20 w-[166px] shrink-0 items-center">
        {last.map((n, i) => <span key={i} className="flex shrink-0 justify-center" style={{ width: step }}><span className="block shrink-0" style={{ width: step * 1.06, height: Math.max(9, (74 * n) / most), opacity: n > 0 ? 1 : 0.35 }}><FilmPicture names={['day']} look="cut" at={60} /></span></span>)}
      </div>
      <div className="min-w-0 text-[16px] leading-[1.35] text-ink">
        <div className="font-semibold">{m.spanDays >= 25 ? 'Твой месяц в музыке' : 'Недавно в музыке'}</div>
        {m.plays === 0 ? <div>За 30 дней в истории нет прослушиваний</div> : <>
          <div>{m.plays} {plays(m.plays)}{m.spanDays >= 25 ? '' : ` за ${m.spanDays} ${days(m.spanDays)}`}, {m.minutes} мин</div>
          {m.topArtist && <div className="truncate">Чаще всего: {m.topArtist}</div>}
        </>}
      </div>
    </div>
  );
}

export function RibsLibrary({ model, view: v, player, isPlaying, tab, onTab, onOpen, onPlayList }: {
  model: LibraryModel; view: LibraryView; player: PlayerStore; isPlaying: (t: Track) => boolean; tab: LibraryTab; onTab: (t: LibraryTab) => void; onOpen: (p: PlaylistItem) => void; onPlayList: (p: PlaylistItem) => void;
}) {
  const [box, W] = useWidth<HTMLDivElement>(), { w, inner, side } = frame(W), [lit, setLit] = useState<number | null>(null);
  const s = v.snapshot, ready = v.state.kind === 'ready' && !!s, fp = s?.fingerprint ?? null, own = useMemo(() => fingers(fp), [fp]), other = fp?.shares.find((x) => x.isOther);
  const refresh = () => void model.refresh();
  const pageButtons = <>
    <button type="button" aria-label="Обновить" title="Обновить" onClick={refresh} disabled={v.refreshing || v.state.kind === 'loading'} className="sq-icon grid size-10 place-items-center text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
    <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => void siteOpen('/you/library')} className="sq-icon grid size-10 place-items-center text-ink"><I.External size={18} /></button>
  </>;
  const tabs = (buttons: boolean) => s && <DividerTabs label="Разделы библиотеки" inset={side + 18} value={tab} onChange={onTab} tabs={[
    { id: 'overview', title: 'Обзор' }, { id: 'likes', title: 'Лайки', count: s.likedCount || undefined }, { id: 'playlists', title: 'Плейлисты', count: s.ownPlaylists.length + s.likedPlaylists.length },
    { id: 'albums', title: 'Альбомы', count: s.likedAlbums.length }, { id: 'artists', title: 'Артисты', count: s.artists.length },
  ]} trailing={buttons ? <div className="flex items-center gap-1">{w > 900 && (v.refreshing || v.shownFrom !== null) && <span className="mr-2"><RibsSync refreshing={v.refreshing} shownFrom={v.shownFrom} error={v.refreshError} onRetry={refresh} /></span>}{pageButtons}</div> : undefined} />;

  const label = (f: Finger, size: number, width: number, right = false) => (
    <span onPointerEnter={() => setLit(f.id)} onPointerLeave={() => setLit(null)} className={`flex transition-opacity duration-150 ${right ? 'justify-end' : ''}`} style={{ opacity: lit === null || lit === f.id ? 1 : 0.4 }}><GenreLabel name={f.name} share={f.percent} size={size} width={width} /></span>
  );
  const shuffled = () => { const p = s?.likedPool ?? []; if (p.length) player.playTracks(p[Math.floor(Math.random() * p.length)], p); };
  const hello = (z: number, width: number) => {
    const name = s?.profile.username, first = greeting(new Date().getHours()) + (name ? ',' : '');
    return (
      <div style={{ width }}>
        <h1>{[first, name].filter((x): x is string => !!x).map((x, i) => <HandText key={i} text={x} size={z} width={width} style={{ lineHeight: 1, height: z * 1.11, paddingTop: z * 0.1, boxSizing: 'content-box', marginTop: -z * 0.1, ...(handStyle(x, 1).fontSize < 1 ? { fontWeight: 600 } : null) }} />)}</h1>
        <div className="mt-3 pl-1">
          {v.state.kind === 'loading' || v.state.kind === 'idle' ? <Waiting>Загружаю вашу музыку…</Waiting>
            : v.state.kind === 'failed' ? <div className="flex flex-col items-start gap-2"><p role="alert" className="text-[16px] text-accent">{v.state.message}</p><button type="button" onClick={refresh} className="sq-btn sq-btn-ghost -ml-4 px-4 py-2 text-[15px]">Попробовать снова</button></div>
              : <RibsSync refreshing={v.refreshing} shownFrom={v.shownFrom} error={v.refreshError} onRetry={refresh} />}
        </div>
        <div className="mt-3.5 flex items-center gap-1 pl-1">
          {ready && s.likedPool.length > 0 && <button type="button" onClick={shuffled} className="sq-btn sq-btn-primary flex items-center gap-2.5 px-6 py-3 text-[16px] whitespace-nowrap"><I.Shuffle size={17} />Играть твой звук</button>}
          {pageButtons}
        </div>
      </div>
    );
  };
  const note = fp && fp.shares.length > 0 ? <SmallPrint>По {fp.totalTracks - fp.unspecified} трекам с жанром (лайки и история).{fp.unspecified > 0 ? ` Ещё ${fp.unspecified} без жанра не считаются.` : ''}</SmallPrint>
    : ready ? <SmallPrint>Пока не из чего считать: нет лайков и прослушиваний с жанром.</SmallPrint> : v.state.kind === 'loading' ? <SmallPrint>Считаю жанры…</SmallPrint> : null;

  const wide = () => {
    const X = 272, Y = 9, hw = 252, hh = 360, right = w - 492, words = right - 588;
    const at = [{ end: [244, 212], y: 196, left: true, bend: -8 }, { end: [244, 100], y: 84, left: true, bend: -12 }, { end: [560, 56], y: 38, left: false, bend: 12 }, { end: [560, 112], y: 94, left: false, bend: 8 }, { end: [560, 168], y: 150, left: false, bend: 6 }, { end: [560, 318], y: 300, left: false, bend: -10 }] as const;
    const tip = (i: number) => [X + TIPS[i][0] * hw, Y + TIPS[i][1] * hh] as const;
    const lines: Leader[] = own.map((f) => ({ from: tip(f.id), to: at[f.id].end, bend: at[f.id].bend }));
    if (other) lines.push({ from: tip(5), to: at[5].end, bend: at[5].bend, red: false });
    return (
      <div className="relative mx-auto" style={{ width: w, height: 386 }}>
        <HangingFilm w={hw} h={hh} style={{ position: 'absolute', left: X, top: Y }}><Hand w={hw} h={hh} own={own} lit={lit} onLit={setLit} /></HangingFilm>
        <FilmClip style={{ left: X + hw / 2 - 13, top: 0 }} />
        <Leaders lines={lines} />
        {own.map((f) => { const p = at[f.id]; return <div key={f.id} className="absolute flex h-[34px] items-center" style={{ left: p.left ? 18 : 568, top: p.y - 6, width: p.left ? 220 : words, justifyContent: p.left ? 'flex-end' : 'flex-start' }}>{label(f, 29, p.left ? 220 : words, p.left)}</div>; })}
        {other && <div className="absolute flex h-[34px] items-center" style={{ left: 568, top: 294, width: words }}><GenreLabel name={other.name} share={other.percent} width={words} /></div>}
        <div className="absolute" style={{ left: 600, top: 350, width: w - 636 }}>{note}</div>
        <div className="absolute" style={{ left: right, top: 20 }}>{hello(54, 456)}</div>
        {ready && <div className="absolute" style={{ left: right + 4, top: 262, width: 456 }}><Month m={s.month} /></div>}
      </div>
    );
  };
  const compact = () => (
    <div className="mx-auto flex gap-[34px]" style={{ width: inner }}>
      <div className="flex w-[216px] shrink-0 flex-col gap-[3px] pt-[9px]">
        <HangingFilm w={196} h={280} clips={[98]} className="mb-3"><Hand w={196} h={280} own={own} lit={lit} onLit={setLit} /></HangingFilm>
        {[...own].sort((a, b) => b.percent - a.percent).map((f) => <div key={f.id}>{label(f, 23, 216)}</div>)}
        {other && <GenreLabel name={other.name} share={other.percent} size={23} width={216} />}
      </div>
      <div className="flex min-w-0 flex-1 flex-col gap-6 pt-[22px]">{hello(48, inner - 250)}{ready && <Month m={s.month} />}{note}</div>
    </div>
  );

  return (
    <div ref={box} className="pb-[34px]">
      {W > 0 && (ready && tab !== 'overview' ? <><div className="pt-3.5">{tabs(true)}</div><div className="mx-auto pt-7" style={{ width: inner }}><Shelf s={s} tab={tab} width={inner} player={player} isPlaying={isPlaying} onOpen={onOpen} onPlayList={onPlayList} /></div></>
        : <>
          {w >= 1230 ? wide() : compact()}
          {ready && <><div style={{ paddingTop: w >= 1230 ? 0 : 26 }}>{tabs(false)}</div><div className="mx-auto pt-3.5" style={{ width: inner }}><Overview s={s} loading={v.freshLoading} player={player} isPlaying={isPlaying} /></div></>}
        </>)}
    </div>
  );
}

function Overview({ s, loading, player, isPlaying }: { s: Snapshot; loading: boolean; player: PlayerStore; isPlaying: (t: Track) => boolean }) {
  const now = Date.now(), [first, ...rest] = s.fresh, since = (t: Track) => ago(releaseDate(t, now), now);
  return (
    <div className="flex flex-col gap-[34px]">
      <section className="flex flex-col gap-4">
        <FilmTitle title="Свежее от подписок" count={s.fresh.length || undefined} hint="Собственные треки тех, на кого вы подписаны, за 2 месяца (без репостов)." />
        {first ? (
          <div className="flex items-start gap-3.5">
            <div className="w-[230px] shrink-0"><RibsTrackCard track={first} size={184} detail={`${first.artist}, ${since(first)}`} playing={isPlaying(first)} onPlay={(t) => player.playTracks(t, s.fresh)} /></div>
            <div className="min-w-0 flex-1">{rest.slice(0, 5).map((t) => <div key={t.id} style={{ height: TRACK_ROW }}><RibsTrackRow track={t} trailing={since(t)} disc={38} playing={isPlaying(t)} onPlay={(x) => player.playTracks(x, s.fresh)} /></div>)}</div>
          </div>
        ) : loading ? <Waiting>Смотрю новые треки у {Math.min(s.artists.length, FRESH.maxArtists)} артистов…</Waiting> : <Words>У ваших подписок за 2 месяца новых треков нет.</Words>}
      </section>
      {s.recent.length > 0 && <section className="flex flex-col gap-4">
        <FilmTitle title="Недавнее" />
        <div className="-mx-3 -mt-2 flex gap-[26px] overflow-x-auto px-3 pt-2 pb-3.5 [scrollbar-width:thin]">{s.recent.map((t) => <RibsTrackCard key={t.id} track={t} size={150} playing={isPlaying(t)} onPlay={(x) => player.playTracks(x, s.recent)} />)}</div>
      </section>}
    </div>
  );
}

function Shelf({ s, tab, width, player, isPlaying, onOpen, onPlayList }: { s: Snapshot; tab: LibraryTab; width: number; player: PlayerStore; isPlaying: (t: Track) => boolean; onOpen: (p: PlaylistItem) => void; onPlayList: (p: PlaylistItem) => void }) {
  const book = usePlaylistBook();
  const lists = (items: PlaylistItem[], album = false) => (
    <ShelfGrid items={items} width={width} size={album ? 176 : 240} gap={album ? 44 : 40} most={album ? 200 : 270} down={34} height={(z) => playlistCardHeight(z, album)} keyOf={(p) => p.id}>
      {(p, z) => <RibsPlaylistCard item={{ ...p, by: p.ownerName, locked: !p.isPublic }} size={z} onOpen={() => onOpen(p)} onPlay={() => onPlayList(p)} />}
    </ShelfGrid>
  );
  if (tab === 'likes') return (
    <div className="flex flex-col gap-[18px]">
      {s.likedCount > s.likedPool.length && <SmallPrint>Показаны последние {s.likedPool.length} из {s.likedCount}. Остальные есть на сайте.</SmallPrint>}
      {s.likedPool.length === 0 ? <Words>Лайков пока нет.</Words>
        : <ShelfGrid items={s.likedPool} width={width} height={trackCardHeight} keyOf={(t) => t.id}>{(t, z) => <RibsTrackCard track={t} size={z} playing={isPlaying(t)} onPlay={(x) => player.playTracks(x, s.likedPool)} />}</ShelfGrid>}
    </div>
  );
  if (tab === 'playlists') return (
    <div className="flex flex-col gap-4">
      <div className="flex items-center justify-between gap-3"><FilmTitle title="Ваши плейлисты" count={s.ownPlaylists.length || undefined} />{book && <NewPlaylistButton book={book} />}</div>
      {s.ownPlaylists.length > 0 ? <div className="pb-[26px]">{lists(s.ownPlaylists)}</div> : <Words>Своих плейлистов пока нет.</Words>}
      {s.likedPlaylists.length > 0 && <><FilmTitle title="Любимые плейлисты" count={s.likedPlaylists.length} />{lists(s.likedPlaylists)}</>}
    </div>
  );
  if (tab === 'albums') return s.likedAlbums.length > 0 ? lists(s.likedAlbums, true) : <Words>Любимых альбомов пока нет.</Words>;
  return s.artists.length === 0 ? <Words>Подписок пока нет.</Words>
    : <ShelfGrid items={s.artists} width={width} height={artistCardHeight} keyOf={(a) => a.id}>{(a, z) => <RibsArtistCard artist={a} size={z} onOpen={a.permalinkUrl ? () => void siteOpen(new URL(a.permalinkUrl!).pathname) : undefined} />}</ShelfGrid>;
}


// Catalog of "На рёбрах" (Mac: Pages/Ribs/RibsCatalog.swift, RibsSkeleton.swift): a dancing skeleton on film, a genre chart in every
// bone; the bone under the pointer, or of the genre under it, lights up red. The search opens the card index of what was found.
import { useEffect, useRef, useState, type PointerEvent, type ReactNode } from 'react';
import type { CatalogPlaylist, TasteRow } from '../../lib/catalog';
import type { CatalogModel, CatalogView, SearchFilter } from '../../lib/catalog-model';
import { compact, type Artist, type Track } from '../../lib/models';
import { siteOpen } from '../../lib/tauri';
import { useDesign } from '../../ui/design';
import * as I from '../../ui/icons';
import { RibsArtistCard, RibsPlaylistCard, RibsTrackCard, artistCardHeight, playlistCardHeight, trackCardHeight } from '../cards';
import { DividerTabs, WellField } from '../controls';
import { WavingArm } from '../motion';
import type { Pt } from '../pencil';
import { form, tracks } from '../plural';
import { Later, ShelfGrid, frame } from '../shelf';
import { boneAt, skeletonBone, skeletonBoxes, type Box, type Name } from '../still';
import { BoneStrip, Developed, FilmClip, FilmPicture, FilmTitle, FishFilm, HandText, HangingFilm, Leaders, RibsSync, SmallPrint, Waiting, Words, useWidth, type Leader } from '../things';

/** The places of the bones a line starts from, on a film of 400 x 750; the charts take the bones in this order. */
const BONES: readonly Pt[] = [[88, 82], [205, 174], [158, 324], [216, 314], [150, 572], [312, 544], [74, 220], [205, 220], [172, 464], [286, 396], [176, 676], [258, 630]];
/** Bones with their words on the left, from top to bottom, and on the right; where the words stand. */
export const SIDES = { left: [0, 6, 2, 8, 4, 10], leftY: [42, 182, 300, 418, 540, 640], right: [1, 7, 3, 9, 5, 11], rightY: [96, 166, 262, 384, 498, 600] };
const filmOf = (dressed: boolean): Name[] => ['skeleton', 'skeleton-head', ...(dressed ? ['skeleton-horns' as const] : [])];
const allOf = (dressed: boolean): Name[] => [...filmOf(dressed), 'skeleton-arm', ...(dressed ? ['skeleton-spark' as const] : [])];

function Skeleton({ width: w, count, lit, onLit, open }: { width: number; count: number; lit: number | null; onLit: (i: number | null) => void; open: (i: number) => void }) {
  const { newYear } = useDesign(), k = w / 400, h = 750 * k, [boxes, setBoxes] = useState<Box[]>([]), names = filmOf(newYear);
  useEffect(() => { let alive = true; void skeletonBoxes().then((b) => { if (alive) setBoxes(b); }); return () => { alive = false; }; }, []);
  const at = (e: PointerEvent<HTMLElement> | React.MouseEvent<HTMLElement>) => { const r = e.currentTarget.getBoundingClientRect(), i = boneAt((e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height); return i !== null && i < count ? i : null; };
  const b = lit === null ? undefined : boxes[lit];
  return (
    // the genres next to the film are the buttons for the keyboard and for screen readers
    <div onPointerMove={(e) => { const i = at(e); if (i !== lit) onLit(i); }} onPointerLeave={() => onLit(null)} onClick={(e) => { const i = at(e); if (i !== null) open(i); }} className="absolute inset-0" style={{ cursor: lit === null ? undefined : 'pointer' }}>
      <FilmPicture key={names.join()} names={names} at={w} />
      <WavingArm dressed={newYear} k={k} />
      {b && b.w > 0 && <div key={lit} className="sq-lit pointer-events-none absolute" style={{ left: b.x * w, top: b.y * h, width: b.w * w, height: b.h * h }}><Developed id={`bone ${lit} ${allOf(newYear).join('+')}`} make={() => skeletonBone(lit!, allOf(newYear))} at={b.w * w} /></div>}
    </div>
  );
}

/** A genre's name next to its bone: opens the genre's chart. */
const Genre = ({ name, size = 29, width, on, onLit, onClick }: { name: string; size?: number; width?: number; on: boolean; onLit?: (h: boolean) => void; onClick: () => void }) => (
  <button type="button" onClick={onClick} onPointerEnter={() => onLit?.(true)} onPointerLeave={() => onLit?.(false)} onFocus={(e) => { if (e.target.matches(':focus-visible')) onLit?.(true); }} onBlur={() => onLit?.(false)} title={`Чарт «${name}»`} aria-label={`Чарт: ${name}`} className="block max-w-full text-left">
    <HandText text={name} size={size} width={width} color={on ? 'var(--color-accent)' : undefined} />
  </button>
);
/** A row that scrolls sideways; the shadows of its things are not cut off. */
const SideShelf = ({ gap, children }: { gap: number; children: ReactNode }) => <div className="-mx-3 -my-3.5 flex items-start overflow-x-auto px-3 py-3.5 [scrollbar-width:thin]" style={{ gap }}>{children}</div>;

/** While the answer is on its way: a film develops from top to bottom. */
export const DevelopingFilm = () => (
  <div role="status" className="flex flex-col items-center gap-4 pt-[30px]">
    <HangingFilm w={150} h={176}><div className="absolute inset-0" style={{ background: '#a9b7bd' }} /><div className="sq-developing absolute inset-0"><FilmPicture names={['chest']} at={150} /></div></HangingFilm>
    <Words>Ищу…</Words>
  </div>
);

const FILTERS: { id: SearchFilter; title: string }[] = [{ id: 'tracks', title: 'Треки' }, { id: 'playlists', title: 'Плейлисты' }, { id: 'albums', title: 'Альбомы' }, { id: 'users', title: 'Артисты' }];
const pathOf = (u: string | null) => { try { return u ? new URL(u).pathname : '/discover'; } catch { return '/discover'; } };
const card = (p: CatalogPlaylist) => ({ id: p.id, title: p.title, by: p.subtitle, trackCount: p.trackCount, artworkUrl: p.artworkUrl, isAlbum: p.isAlbum });
const nameOf = (c: CatalogPlaylist) => c.genre ?? c.title;
export const likesText = (n: number) => (n > 0 ? `${compact(n)} ${n < 1000 ? form(n, 'отметка', 'отметки', 'отметок') : 'отметок'} «нравится»` : '');

export function RibsCatalog({ model, view: v, query, onQuery, filter, onFilter, surprising, onSurprise, isPlaying, playTrack, playList, openList }: {
  model: CatalogModel; view: CatalogView; query: string; onQuery: (q: string) => void; filter: SearchFilter; onFilter: (f: SearchFilter) => void; surprising: boolean; onSurprise: () => void;
  isPlaying: (t: Track) => boolean; playTrack: (t: Track) => void; playList: (p: CatalogPlaylist) => void; openList: (p: CatalogPlaylist) => void;
}) {
  const [box, W] = useWidth<HTMLDivElement>(), { w, inner, side } = frame(W), [lit, setLit] = useState<number | null>(null), [composing, setComposing] = useState(false), keep = useRef<number | null>(null);
  const ready = v.state.kind === 'ready', n = Math.min(12, v.charts.length), loading = v.state.kind === 'idle' || v.state.kind === 'loading';
  const searching = query.trim() !== '' && !composing, refresh = () => void model.refresh();
  const open = (i: number) => { const c = v.charts[i]; if (c) openList(c); };
  const over = (i: number) => (h: boolean) => setLit((x) => (h ? i : x === i ? null : x));
  const field = (big: boolean, style?: React.CSSProperties) => (
    <WellField value={query} onChange={onQuery} label="Поиск по названию или артисту" prompt="Название или артист" big={big} keep={keep} onCompose={setComposing} onSubmit={() => void model.search(query, filter)} style={style} />
  );

  const label = (i: number, size: number, width: number) => <Genre name={nameOf(v.charts[i])} size={size} width={width} on={lit === i} onLit={over(i)} onClick={() => open(i)} />;
  /** Genres that got no bone. */
  const more = (size: number) => v.charts.length > 12 && <div className="flex flex-wrap gap-x-[22px] gap-y-1.5">{v.charts.slice(12).map((c) => <Genre key={c.id} name={nameOf(c)} size={size} on={false} onClick={() => openList(c)} />)}</div>;

  const column = (cw: number, top: boolean) => (
    <div style={{ width: cw }}>
      <div className="flex items-center gap-1" style={{ height: top ? 92 : 72 }}>
        <h1 className="min-w-0 flex-1"><HandText text="Каталог" size={top ? 76 : 60} /></h1>
        <button type="button" aria-label="Обновить" title="Обновить" onClick={refresh} disabled={v.refreshing || loading} className="sq-icon grid size-10 shrink-0 place-items-center text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
        <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => void siteOpen('/discover')} className="sq-icon grid size-10 shrink-0 place-items-center text-ink"><I.External size={18} /></button>
      </div>
      <div className="flex flex-col gap-2 pt-0.5">
        {loading ? <Waiting>Загружаю каталог SoundCloud…</Waiting>
          : v.state.kind === 'failed' ? <div className="flex flex-col items-start gap-2"><p role="alert" className="text-[16px] text-accent">{v.state.message}</p><button type="button" onClick={refresh} className="sq-btn sq-btn-ghost -ml-4 px-4 py-2 text-[15px]">Попробовать снова</button></div>
            : <><Words>{v.charts.length === 0 ? 'Найди музыку по названию или артисту' : 'Выбери жанр на снимке или найди по названию'}</Words>
              {(v.refreshing || v.shownFrom !== null || v.refreshError) && <RibsSync refreshing={v.refreshing} shownFrom={v.shownFrom} error={v.refreshError} onRetry={refresh} />}</>}
      </div>
      <div className="pt-3.5">{field(false)}</div>
      {ready && v.charts.length > 0 && <button type="button" onClick={onSurprise} disabled={surprising} className="sq-btn sq-btn-primary mt-3.5 px-[22px] py-3 text-[16px]">{surprising ? 'Ищу…' : 'Удиви меня'}</button>}
      {ready && v.showcase && <div className="pt-8"><Showcase p={v.showcase} onPlay={() => playList(v.showcase!)} onOpen={() => openList(v.showcase!)} /></div>}
      {ready && (v.taste.length > 0 || v.skippedGenres.length > 0) && (
        <section className="pt-[34px]">
          <div className="flex h-8 items-center justify-between gap-2"><FilmTitle title="Из твоего вкуса" />{v.taste.length > 0 && <button type="button" onClick={() => void model.shuffleTaste()} className="sq-btn sq-btn-ghost -mr-4 flex items-center gap-2 px-4 py-2 text-[16px]"><I.Shuffle size={16} />Перемешать</button>}</div>
          <SmallPrint>{v.taste.length === 0 ? 'Для ваших жанров у SoundCloud нет чартов.' : 'Чарты SoundCloud под жанры твоего звукового отпечатка.'}</SmallPrint>
          {v.taste[0] && <div className="pt-3.5"><Taste row={v.taste[0]} width={cw} disc={Math.min(134, Math.max(104, Math.floor((cw - 54) / 4)))} short most={most} isPlaying={isPlaying} onPlay={playTrack} /></div>}
        </section>
      )}
    </div>
  );
  const most = Math.max(1, ...v.taste.map((r) => r.genre.percent));

  const wide = () => {
    const X = 205, Y = 9, k = 0.93, at = (i: number): Pt => [X + BONES[i][0] * k, Y + BONES[i][1] * k];
    const left = SIDES.left.map((i, r) => ({ i, y: SIDES.leftY[r], r })).filter((x) => x.i < n), right = SIDES.right.map((i, r) => ({ i, y: SIDES.rightY[r], r })).filter((x) => x.i < n);
    const lines: Leader[] = [...left.map((x) => ({ from: at(x.i), to: [186, x.y + 16] as const, bend: x.r % 2 ? 8 : -8 })), ...right.map((x) => ({ from: at(x.i), to: [596, x.y + 16] as const, bend: x.r % 2 ? -9 : 9 }))];
    return (
      <div className="mx-auto flex items-start" style={{ width: w }}>
        <div className="shrink-0" style={{ width: 780 }}>
          <div className="relative" style={{ height: 720 }}>
            <HangingFilm w={400 * k} h={750 * k} style={{ position: 'absolute', left: X, top: Y }}><Skeleton width={400 * k} count={n} lit={lit} onLit={setLit} open={open} /></HangingFilm>
            <FilmClip style={{ left: X + 200 * k - 13, top: 0 }} />
            <Leaders lines={lines} />
            {left.map((x) => <div key={x.i} className="absolute flex h-[34px] items-center justify-end" style={{ left: 14, top: x.y - 2, width: 164 }}>{label(x.i, 29, 164)}</div>)}
            {right.map((x) => <div key={x.i} className="absolute flex h-[34px] items-center" style={{ left: 604, top: x.y - 2, width: 176 }}>{label(x.i, 29, 176)}</div>)}
          </div>
          <div className="pt-[18px] pl-9">{more(24)}</div>
        </div>
        <div className="pt-[26px] pl-[24px]">{column(w - 840, true)}</div>
      </div>
    );
  };
  const narrow = () => (
    <div className="mx-auto flex gap-[34px]" style={{ width: inner }}>
      <div className="flex w-[216px] shrink-0 flex-col items-start gap-0.5 pt-[9px]">
        <HangingFilm w={212} h={397.5} clips={[106]} className="mb-3.5"><Skeleton width={212} count={n} lit={lit} onLit={setLit} open={open} /></HangingFilm>
        {v.charts.map((c, i) => (i < n ? <div key={c.id}>{label(i, 23, 216)}</div> : <Genre key={c.id} name={nameOf(c)} size={23} width={216} on={false} onClick={() => openList(c)} />))}
      </div>
      <div className="min-w-0 pt-3.5">{column(inner - 250, false)}</div>
    </div>
  );

  return (
    <div ref={box} className="pb-[34px]">
      {W > 0 && (searching ? (
        <>
          <div className="mx-auto pt-7" style={{ width: inner }}>{field(true, { maxWidth: 760 })}</div>
          <div className="pt-5"><DividerTabs label="Что искать" inset={side + 18} tabs={FILTERS} value={filter} onChange={onFilter} /></div>
          <div className="mx-auto pt-[26px]" style={{ width: inner }}><Found v={v} width={inner} album={filter === 'albums'} isPlaying={isPlaying} playTrack={playTrack} playList={playList} openList={openList} /></div>
        </>
      ) : (
        <>
          {w >= 1230 ? wide() : narrow()}
          {ready && <div className="mx-auto flex flex-col gap-[34px] pt-[34px]" style={{ width: inner }}>
            {v.taste.slice(1).map((r) => <Later key={r.genre.name} height={227}><Taste row={r} width={inner} disc={140} most={most} isPlaying={isPlaying} onPlay={playTrack} /></Later>)}
            {v.skippedGenres.length > 0 && <SmallPrint>Нет чарта на SoundCloud: {v.skippedGenres.join(', ')}.</SmallPrint>}
            {v.sections.map((s) => (
              <section key={s.id} className="flex flex-col gap-1.5">
                <FilmTitle title={s.title} count={s.items.length} />
                {s.description && <SmallPrint>{s.description}</SmallPrint>}
                <div className="pt-3.5"><Later height={Math.max(0, ...s.items.map((p) => playlistCardHeight(194, p.isAlbum)))}><SideShelf gap={26}>{s.items.map((p) => <RibsPlaylistCard key={p.id} item={card(p)} size={194} onOpen={() => openList(p)} onPlay={() => playList(p)} />)}</SideShelf></Later></div>
              </section>
            ))}
            {v.sections.length === 0 && v.charts.length === 0 && <Words>Каталог пока пуст. Нажми «Обновить» или открой его на сайте.</Words>}
          </div>}
        </>
      ))}
    </div>
  );
}

function Showcase({ p, onPlay, onOpen }: { p: CatalogPlaylist; onPlay: () => void; onOpen: () => void }) {
  const inside = [p.trackCount > 0 ? `${p.trackCount} ${tracks(p.trackCount)}` : '', likesText(p.likes)].filter(Boolean).join(', ');
  return (
    <div className="flex items-center gap-[30px]">
      <RibsPlaylistCard item={card(p)} size={206} onOpen={onOpen} onPlay={onPlay} />
      <div className="min-w-0 flex-1 pt-6 text-[16px] leading-[1.35] text-ink">
        <div className="text-[19px] font-semibold">{p.isAlbum ? 'Альбом с витрины' : 'Плейлист с витрины'}</div>
        {p.subtitle && <div className="truncate">{p.subtitle}</div>}
        <div>{inside}</div>
        <div className="flex flex-wrap items-center gap-1 pt-3.5">
          <button type="button" onClick={onPlay} className="sq-btn sq-btn-primary flex items-center gap-2.5 px-[22px] py-3"><I.Play size={16} fill />Играть</button>
          <button type="button" onClick={onOpen} className="sq-btn sq-btn-ghost px-[22px] py-3">Список треков</button>
        </div>
      </div>
    </div>
  );
}

/** A genre of yours, how much of it you listen to (the length of the bone) and its chart. */
function Taste({ row: r, width, disc, short = false, most, isPlaying, onPlay }: { row: TasteRow; width: number; disc: number; short?: boolean; most: number; isPlaying: (t: Track) => boolean; onPlay: (t: Track) => void }) {
  const room = short ? width - 176 : Math.min(420, width - 400);
  return (
    <div className="flex flex-col gap-3.5" style={{ width }}>
      <div className="flex items-center gap-3.5 whitespace-nowrap">
        <h3 className="truncate text-[18px] font-semibold text-ink" style={{ minWidth: short ? 94 : 126 }}>{r.genre.name}</h3>
        <BoneStrip height={short ? 21 : 24} width={Math.max(60, (room * r.genre.percent) / most)} style={{ flexShrink: 1 }} />
        <span className="text-[16px] font-semibold text-ink tabular-nums">{r.genre.percent}%</span>
        {(!short || r.related) && <SmallPrint className="min-w-0 truncate">{r.related ? `Своего чарта нет, показан близкий: ${nameOf(r.chart)}` : `Из чарта SoundCloud «${nameOf(r.chart)}»`}</SmallPrint>}
      </div>
      <SideShelf gap={short ? 18 : 26}>
        {r.tracks.length === 0 ? Array.from({ length: 6 }, (_, i) => <span key={i} aria-hidden className="shrink-0 rounded-full" style={{ width: disc, height: disc, background: '#a9b7bd' }} />)
          : r.tracks.map((t) => <RibsTrackCard key={t.id} track={t} size={disc} playing={isPlaying(t)} onPlay={onPlay} />)}
      </SideShelf>
    </div>
  );
}

function Found({ v, width, album, isPlaying, playTrack, playList, openList }: { v: CatalogView; width: number; album: boolean; isPlaying: (t: Track) => boolean; playTrack: (t: Track) => void; playList: (p: CatalogPlaylist) => void; openList: (p: CatalogPlaylist) => void }) {
  const r = v.results;
  if (r.kind === 'none' || r.kind === 'loading') return <DevelopingFilm />;
  if (r.kind === 'failed') return <p role="alert" className="text-[16px] text-accent">{r.message}</p>;
  if (r.items.length === 0) return (
    <div role="status" className="flex flex-col items-center gap-1 pt-[34px] text-center">
      <FishFilm width={Math.min(380, width * 0.6)} />
      <HandText text="Ничего не нашлось" size={40} className="pt-3.5" />
      <Words>Попробуй другие слова или другую вкладку.</Words>
    </div>
  );
  if (r.kind === 'tracks') return <ShelfGrid items={r.items as Track[]} width={width} height={trackCardHeight} keyOf={(t) => t.id}>{(t, z) => <RibsTrackCard track={t} size={z} playing={isPlaying(t)} onPlay={playTrack} />}</ShelfGrid>;
  if (r.kind === 'users') return <ShelfGrid items={r.items as Artist[]} width={width} height={artistCardHeight} keyOf={(a) => a.id}>{(a, z) => <RibsArtistCard artist={a} size={z} onOpen={() => void siteOpen(pathOf(a.permalinkUrl))} />}</ShelfGrid>;
  return (
    <ShelfGrid items={r.items as CatalogPlaylist[]} width={width} size={album ? 176 : 240} gap={album ? 44 : 40} most={album ? 200 : 270} down={34} height={(z) => playlistCardHeight(z, album)} keyOf={(p) => p.id}>
      {(p, z) => <RibsPlaylistCard item={card(p)} size={z} onOpen={() => openList(p)} onPlay={() => playList(p)} />}
    </ShelfGrid>
  );
}

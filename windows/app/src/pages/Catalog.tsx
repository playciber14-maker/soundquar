import { listWith } from '../lib/native/queue';
import { useEffect, useRef, useState, useSyncExternalStore } from 'react';
import type { CatalogModel, SearchFilter } from '../lib/catalog-model';
import type { CatalogPlaylist } from '../lib/catalog';
import type { PlayerStore } from '../lib/store';
import { clockTime, compact, samePage, type Artist, type Track } from '../lib/models';
import { siteOpen } from '../lib/tauri';
import { PageHeading } from '../ui/PageHead';
import { useDesign } from '../ui/design';
import { isPlain, pageHead, plainStep, type PresetId } from '../lib/design';
import { refFromCatalog, type PlaylistRef } from '../lib/playlist';
import { Cover } from '../ui/art';
import { Panel, PlaylistCard, Section, Strip, TrackCard, TrackRow, plural } from '../ui/common';
import * as I from '../ui/icons';
import { RibsCatalog } from '../ribs/pages/Catalog';

const FILTERS: [SearchFilter, string][] = [['tracks', 'Треки'], ['playlists', 'Плейлисты'], ['albums', 'Альбомы'], ['users', 'Артисты']];
const BAR_COLORS = ['#ef5350', '#f59e0b', '#b44cf0', '#6366f1', '#22c55e'];
const barColor = (i: number, preset: PresetId) => (isPlain(preset) ? plainStep(i) : BAR_COLORS[i % BAR_COLORS.length]);
const pathOf = (u: string | null) => { try { return u ? new URL(u).pathname : '/discover'; } catch { return '/discover'; } };

export function CatalogPage({ model, player, view, onOpenPlaylist, incoming }: { model: CatalogModel; player: PlayerStore; view: ReturnType<PlayerStore['getView']>; onOpenPlaylist: (r: PlaylistRef) => void; incoming?: { q: string; tick: number } | null }) {
  const v = useSyncExternalStore(model.subscribe, model.getView);
  const { preset } = useDesign();
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState<SearchFilter>('tracks');
  const [surprising, setSurprising] = useState(false);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  useEffect(() => { void model.loadIfNeeded(); }, [model]);
  // a search typed in the top bar lands here
  useEffect(() => { if (incoming) { setQuery(incoming.q); setFilter('tracks'); } }, [incoming]);

  // the search runs a moment after the last key
  useEffect(() => {
    clearTimeout(timer.current);
    if (!query.trim()) { model.clearSearch(); return; }
    timer.current = setTimeout(() => void model.search(query, filter), 350);
    return () => clearTimeout(timer.current);
  }, [query, filter, model]);

  const found = v.results.kind === 'tracks' ? v.results.items : undefined;
  const playTrack = (t: Track) => player.playTracks(t, listWith(t, found, v.openChartTracks, ...v.taste.map((r) => r.tracks)));
  const playList = (p: CatalogPlaylist) => player.playList(p);
  const openList = (p: CatalogPlaylist) => onOpenPlaylist(refFromCatalog(p));
  const isPlaying = (t: Track) => view.hasTrack && samePage(t.permalinkUrl, view.track.url);
  const surprise = async () => { setSurprising(true); try { const t = await model.surprise(); if (t) playTrack(t); } finally { setSurprising(false); } };
  const searching = query.trim().length > 0;
  const ready = v.state.kind === 'ready';
  if (preset === 'ribs') return <RibsCatalog model={model} view={v} query={query} onQuery={setQuery} filter={filter} onFilter={setFilter} surprising={surprising} onSurprise={() => void surprise()} isPlaying={isPlaying} playTrack={playTrack} playList={playList} openList={openList} />;

  return (
    <div className="mx-auto flex max-w-5xl flex-col gap-7 px-8 py-6">
      <Panel className="flex items-center gap-6 p-7">
        <div className="grid size-20 shrink-0 place-items-center rounded-2xl bg-accent/25 text-accent-2 ring-1 ring-accent/40"><I.Compass size={36} /></div>
        <div className="min-w-0 flex-1">
          <PageHeading head={pageHead('catalog', preset)} />
          <div className="mt-1 text-sm text-ink-2">
            {ready ? `${v.sections.reduce((a, s) => a + s.items.length, 0)} подборок · ${v.charts.filter((c) => c.genre !== 'All Genres').length} жанров` : v.state.kind === 'failed' ? <span className="text-red-300">{v.state.message}</span> : 'Загружаю каталог…'}
            {v.refreshing && ' · обновляю…'}
            {v.refreshError && <span className="text-amber-300"> · Показаны данные от {v.shownFrom ? clockTime(v.shownFrom) : '—'}. {v.refreshError}</span>}
          </div>
        </div>
        <div className="flex shrink-0 flex-col items-end gap-2">
          <button type="button" onClick={surprise} disabled={!ready || surprising}
            className="sq-btn sq-btn-primary px-5 py-2.5 text-sm font-semibold">
            {surprising ? 'Ищу…' : 'Удиви меня'}
          </button>
          <div className="flex gap-1">
            <button type="button" aria-label="Обновить" title="Обновить" onClick={() => void model.refresh()} disabled={v.refreshing || v.state.kind === 'loading'}
              className="grid size-9 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
            <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => void siteOpen('/discover')}
              className="grid size-9 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink"><I.External size={18} /></button>
          </div>
        </div>
      </Panel>

      <div className="flex flex-col gap-3">
        <div className="relative">
          <input
            value={query} onChange={(e) => setQuery(e.target.value)} spellCheck={false} aria-label="Поиск по названию или артисту"
            placeholder="Поиск по названию или артисту"
            className="w-full rounded-full border border-transparent bg-surface px-5 py-3 text-sm text-ink outline-none placeholder:text-ink-3 focus:border-accent/60"
          />
          {query && <button type="button" aria-label="Очистить поиск" onClick={() => setQuery('')} className="absolute top-1/2 right-3 grid size-7 -translate-y-1/2 place-items-center rounded-full text-ink-3 hover:bg-fade/10 hover:text-ink">×</button>}
        </div>
        {searching && (
          <div className="flex gap-2" role="group" aria-label="Что искать">
            {FILTERS.map(([id, label]) => (
              <button key={id} type="button" aria-pressed={filter === id} onClick={() => setFilter(id)}
                className="sq-tab px-4 py-1.5 text-sm font-medium" role="tab" aria-selected={filter === id}>{label}</button>
            ))}
          </div>
        )}
      </div>

      {searching ? (
        <Results model={model} playTrack={playTrack} playList={playList} openList={openList} isPlaying={isPlaying} />
      ) : (
        ready && (
          <>
            {v.showcase && <Showcase p={v.showcase} onPlay={() => playList(v.showcase!)} onOpen={() => openList(v.showcase!)} />}
            <Taste model={model} playTrack={playTrack} isPlaying={isPlaying} />
            {v.charts.length > 0 && (
              <Section title="Тренды по жанрам" count={v.charts.length}>
                <div className="flex flex-wrap gap-2">
                  {v.charts.map((c) => (
                    <button key={c.id} type="button" onClick={() => (v.openChart?.id === c.id ? model.closeChart() : void model.openChart(c))} aria-pressed={v.openChart?.id === c.id}
                      className="sq-tab px-4 py-2.5 text-sm font-medium" role="tab" aria-selected={v.openChart?.id === c.id}>{c.genre}</button>
                  ))}
                </div>
                {v.openChart && (
                  <Panel className="mt-4 p-5">
                    <div className="mb-3 flex items-center gap-3">
                      <h3 className="text-base font-bold">Чарт «{v.openChart.genre}»</h3>
                      <span className="text-sm text-ink-3">{v.openChart.trackIds.length} {plural(v.openChart.trackIds.length)}</span>
                      <button type="button" onClick={() => openList(v.openChart!)} className="sq-btn sq-btn-ghost ml-auto px-4 py-1.5 text-sm">Открыть список</button>
                      <button type="button" onClick={() => playList(v.openChart!)} className="sq-btn sq-btn-primary flex items-center gap-2 px-4 py-1.5 text-sm font-semibold"><I.Play size={14} fill /> Играть чарт</button>
                      <button type="button" aria-label="Закрыть" onClick={() => model.closeChart()} className="grid size-8 place-items-center rounded-full text-ink-2 hover:bg-fade/10">×</button>
                    </div>
                    {v.openChartLoading ? <p className="text-ink-2">Загружаю чарт…</p> : (
                      <div className="grid gap-x-6 md:grid-cols-2">{v.openChartTracks.slice(0, 50).map((t, i) => (
                        <TrackRow key={t.id} track={t} playing={isPlaying(t)} onPlay={playTrack} right={<span className="tabular-nums">{i + 1}</span>} />
                      ))}</div>
                    )}
                  </Panel>
                )}
              </Section>
            )}
            {v.sections.map((s) => (
              <Section key={s.id} title={s.title} count={s.items.length}>
                <Strip>{s.items.map((p) => <PlaylistCard key={p.id} item={{ title: p.title, trackCount: p.trackCount, artworkUrl: p.artworkUrl, isAlbum: p.isAlbum, isPublic: true, ownerName: p.subtitle }} onOpen={() => openList(p)} onPlay={() => playList(p)} />)}</Strip>
              </Section>
            ))}
            {v.sections.length === 0 && v.charts.length === 0 && <p className="text-ink-2">Каталог пока пуст. Нажми «Обновить» или открой его на сайте.</p>}
          </>
        )
      )}
    </div>
  );
}

function Showcase({ p, onPlay, onOpen }: { p: CatalogPlaylist; onPlay: () => void; onOpen: () => void }) {
  return (
    <Panel className="flex items-center gap-6 overflow-hidden p-5">
      <Cover url={p.artworkUrl} title={p.title} size="t300x300" className="size-40 shrink-0" />
      <div className="min-w-0 flex-1">
        <div className="text-xs font-semibold tracking-[0.2em] text-ink-2">{p.isAlbum ? 'АЛЬБОМ' : 'ПЛЕЙЛИСТ'}</div>
        <div className="mt-1 truncate text-2xl font-bold">{p.title}</div>
        {p.subtitle && <div className="truncate text-sm text-ink-2">{p.subtitle}</div>}
        <div className="mt-1 text-sm text-ink-3">{p.trackCount} {plural(p.trackCount)}{p.likes > 0 ? ` · ♡ ${compact(p.likes)}` : ''}</div>
        <div className="mt-4 flex items-center gap-3">
          <button type="button" onClick={onPlay} className="sq-btn sq-btn-primary flex items-center gap-2 px-5 py-2 text-sm font-semibold transition-transform">
            <I.Play size={16} fill /> Играть
          </button>
          <button type="button" onClick={onOpen} className="sq-btn sq-btn-ghost px-4 py-2 text-sm">Открыть список</button>
        </div>
      </div>
    </Panel>
  );
}

function Taste({ model, playTrack, isPlaying }: { model: CatalogModel; playTrack: (t: Track) => void; isPlaying: (t: Track) => boolean }) {
  const { preset } = useDesign();
  const v = useSyncExternalStore(model.subscribe, model.getView);
  if (v.taste.length === 0) return null;
  return (
    <Section title="Открывай новое. Из твоего вкуса">
      <div className="mb-3 flex items-center gap-3">
        <p className="text-sm text-ink-2">Чарты SoundCloud по жанрам из твоего звукового отпечатка.</p>
        <button type="button" onClick={() => void model.shuffleTaste()} className="sq-btn sq-btn-ghost ml-auto flex items-center gap-2 px-4 py-1.5 text-sm"><I.Shuffle size={14} /> Перемешать</button>
      </div>
      <div className="flex flex-col gap-6">
        {v.taste.map((row, i) => (
          <div key={row.genre.name}>
            <div className="mb-2 flex items-center gap-3">
              <span className="size-2.5 rounded-full" style={{ background: barColor(i, preset) }} />
              <span className="text-sm font-semibold">{row.genre.name}</span>
              <span className="text-sm tabular-nums text-ink-2">{row.genre.percent}%</span>
              <div className="h-1.5 w-32 overflow-hidden rounded-full bg-fade/10"><div className="h-full rounded-full" style={{ width: `${row.genre.percent}%`, background: barColor(i, preset) }} /></div>
              {row.related && <span className="text-xs text-ink-3">нет своего чарта, ближайший: {row.chart.genre}</span>}
            </div>
            <Strip>{row.tracks.map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={playTrack} />)}</Strip>
          </div>
        ))}
      </div>
      {v.skippedGenres.length > 0 && <p className="mt-3 text-xs text-ink-3">У SoundCloud нет чарта для: {v.skippedGenres.join(', ')}. Эти жанры пропущены.</p>}
    </Section>
  );
}

function Results({ model, playTrack, playList, openList, isPlaying }: { model: CatalogModel; playTrack: (t: Track) => void; playList: (p: CatalogPlaylist) => void; openList: (p: CatalogPlaylist) => void; isPlaying: (t: Track) => boolean }) {
  const r = useSyncExternalStore(model.subscribe, model.getView).results;
  if (r.kind === 'none' || r.kind === 'loading') return <p className="text-ink-2">Ищу…</p>;
  if (r.kind === 'failed') return <p className="text-red-300">{r.message}</p>;
  if (r.items.length === 0) return <p className="text-ink-2">Ничего не нашлось. Попробуй другой запрос.</p>;
  if (r.kind === 'tracks') return <div className="grid gap-x-6 md:grid-cols-2">{r.items.map((t: Track) => <TrackRow key={t.id} track={t} playing={isPlaying(t)} onPlay={playTrack} />)}</div>;
  if (r.kind === 'users') return <div className="grid grid-cols-[repeat(auto-fill,minmax(8rem,1fr))] gap-4">{r.items.map((a: Artist) => (
    <button key={a.id} type="button" onClick={() => void siteOpen(pathOf(a.permalinkUrl))} className="text-center" title="Открыть на сайте">
      <Cover url={a.avatarUrl} title={a.name} size="t200x200" round className="mx-auto w-24" />
      <div className="mt-2 truncate text-sm font-semibold">{a.name}</div><div className="text-xs text-ink-3">{compact(a.followers)} подписчиков</div>
    </button>))}</div>;
  return <div className="grid grid-cols-[repeat(auto-fill,minmax(10rem,1fr))] gap-x-4 gap-y-6 [&>*]:w-auto">{r.items.map((p: CatalogPlaylist) => (
    <PlaylistCard key={p.id} item={{ title: p.title, trackCount: p.trackCount, artworkUrl: p.artworkUrl, isAlbum: p.isAlbum, isPublic: true, ownerName: p.subtitle }} onOpen={() => openList(p)} onPlay={() => playList(p)} />))}</div>;
}

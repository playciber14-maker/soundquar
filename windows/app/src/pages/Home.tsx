import { listWith } from '../lib/native/queue';
import { useEffect, useMemo, useSyncExternalStore } from 'react';
import type { CatalogModel } from '../lib/catalog-model';
import type { HomeModel } from '../lib/home';
import type { LibraryModel } from '../lib/library';
import type { PlayerStore } from '../lib/store';
import { ageLabel, compact, greeting, samePage, type Track } from '../lib/models';
import { formatTime } from '../lib/player';
import { siteOpen } from '../lib/tauri';
import { PageHeading } from '../ui/PageHead';
import { useDesign } from '../ui/design';
import { pageHead } from '../lib/design';
import { refFromCatalog, type PlaylistRef } from '../lib/playlist';
import { Cover } from '../ui/art';
import { Avatar } from '../ui/Avatar';
import { Panel, Section, Strip, TrackCard, TrackRow, MenuButton } from '../ui/common';
import { usePosition } from '../ui/usePosition';
import { useWaveform } from '../ui/useWaveform';
import { BarsWave } from '../ui/flow/BarsWave';
import { NameSwap } from '../ui/flow/NameSwap';
import * as I from '../ui/icons';
import { RibsTable } from '../ribs/Table';

type PlayerView = ReturnType<PlayerStore['getView']>;

export function HomePage({ home, library, catalog, player, view, waveformFor, onRefresh, onOpenPlaylist }: {
  home: HomeModel; library: LibraryModel; catalog: CatalogModel; player: PlayerStore; view: PlayerView;
  waveformFor: (trackUrl: string) => Promise<number[]>; onRefresh: () => void; onOpenPlaylist: (r: PlaylistRef) => void;
}) {
  const h = useSyncExternalStore(home.subscribe, home.getView);
  const lib = useSyncExternalStore(library.subscribe, library.getView);
  useEffect(() => { void home.showSaved(); void library.loadIfNeeded(); void catalog.loadIfNeeded(); }, [home, library, catalog]);
  const s = lib.snapshot;
  const { preset } = useDesign();
  const now = Date.now();
  const play = (t: Track) => player.playTracks(t, listWith(t, h.mixTracks, cont, s?.liked, h.secondMixTracks));
  const isPlaying = (t: Track) => view.hasTrack && samePage(t.permalinkUrl, view.track.url);

  // The flow: the playing mix track (when one is playing), else the first track of the mix.
  const { hero, wave } = useMemo(() => {
    const list = h.mixTracks;
    const at = view.hasTrack ? list.findIndex((t) => samePage(t.permalinkUrl, view.track.url)) : -1;
    const i = at >= 0 ? at : 0;
    return { hero: list[i] ?? null, wave: list.slice(i + 1, i + 11) };
  }, [h.mixTracks, view.hasTrack, view.track.url]);

  // "Continue": the six latest different tracks from the listening history.
  const cont = useMemo(() => { const seen = new Set<number>(); return (s?.recent ?? []).filter((t) => !seen.has(t.id) && !!seen.add(t.id)).slice(0, 6); }, [s?.recent]);

  const swim = () => { if (h.mix?.permalinkUrl) player.playCollection(h.mix.permalinkUrl, h.mixTracks); else if (hero) play(hero); };
  const favorites = (s?.topArtists ?? []).filter((a) => h.favoriteFresh[String(a.id)]);

  const ribs = preset === 'ribs';
  return (<>
    {ribs && <RibsTable player={player} view={view} waveformFor={waveformFor} mixTracks={h.mixTracks} hasMix={!!h.mix} loading={h.loading}
      onSwim={swim} onMixTrack={play} onOpenMix={h.mix ? () => onOpenPlaylist(refFromCatalog(h.mix!)) : undefined} onRefresh={onRefresh} />}
    <div className={`mx-auto flex flex-col gap-8 px-8 ${ribs ? 'max-w-[1180px] pt-3.5 pb-6' : 'max-w-5xl py-6'}`}>
      {!ribs && <>
      <header className="flex items-center gap-6">
        <div className="min-w-0 flex-1">
          <PageHeading head={pageHead('home', preset, { greeting: greeting(new Date().getHours()), name: s?.profile.username ?? '' })} size={40} />
          <p className="mt-1 text-ink-2">Твоя личная волна: подобрали под тебя.</p>
        </div>
        <Avatar url={s?.profile.avatarUrl ?? null} name={s?.profile.username ?? 'me'} size={80} />
      </header>

      {hero ? (
        <Flow hero={hero} mixTitle={h.mix?.title ?? 'Твой микс'} player={player} view={view} waveformFor={waveformFor} loading={h.loading}
              onSwim={swim} onRefresh={onRefresh} playing={isPlaying(hero)} onOpenMix={h.mix ? () => onOpenPlaylist(refFromCatalog(h.mix!)) : undefined} />
      ) : (
        <Panel className="p-7">
          <h2 className="text-lg font-bold">Течение</h2>
          <p className="mt-2 max-w-lg text-ink-2">
            {h.loading ? 'Подбираю твой личный микс…' : 'Личного микса SoundCloud пока нет. Он появляется на сайте после нескольких прослушиваний; ниже остальное для тебя.'}
          </p>
          {!h.loading && <button type="button" onClick={onRefresh} className="sq-btn sq-btn-ghost mt-4 px-4 py-2 text-sm">Обновить</button>}
        </Panel>
      )}
      </>}

      {cont.length > 0 && (
        <Section title="Продолжить">
          <Strip>{cont.map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={play} />)}</Strip>
        </Section>
      )}

      {wave.length > 0 && (
        <Section title="Волна" subtitle="Следующее в твоём миксе SoundCloud." count={wave.length}>
          <div className="grid gap-x-8 md:grid-cols-2">
            {wave.map((t, i) => (
              <TrackRow key={t.id} track={t} playing={isPlaying(t)} onPlay={play}
                right={<span className="flex items-center gap-3"><span className="tabular-nums text-ink-3">{formatTime(t.durationMs / 1000)}</span><span className="w-5 text-right tabular-nums text-ink-3">{String(i + 1).padStart(2, '0')}</span></span>} />
            ))}
          </div>
        </Section>
      )}

      {favorites.length > 0 && (
        <Section title="От любимых" subtitle="Свежий трек каждого артиста, которого ставишь чаще всего." count={favorites.length}>
          <Strip>
            {favorites.map((a) => {
              const t = h.favoriteFresh[String(a.id)];
              return (
                <MenuButton key={a.id} track={t} onClick={() => play(t)} className="group w-36 shrink-0 text-center" title={`${a.name}: ${t.title}`}>
                  <Cover url={a.avatarUrl} title={a.name} size="t200x200" round className="mx-auto w-28 transition-transform group-hover:scale-[1.04]" />
                  <div className="mt-2 truncate text-sm font-semibold">{a.name}</div>
                  <div className="truncate text-xs text-ink-2">{t.title}</div>
                </MenuButton>
              );
            })}
          </Strip>
        </Section>
      )}

      <div className="grid gap-8 lg:grid-cols-2">
        {s && s.fresh.length > 0 && (
          <Section title="Свежее" subtitle="Новое у тех, на кого ты подписан." count={s.fresh.length}>
            <div className="flex flex-col">
              {s.fresh.slice(0, 6).map((t) => (
                <TrackRow key={t.id} track={t} playing={isPlaying(t)} onPlay={play}
                  right={<span>{ageLabel(t.displayDate !== null && t.displayDate <= now + 3_600_000 ? t.displayDate : t.createdAt ?? t.displayDate, now)}</span>} />
              ))}
            </div>
          </Section>
        )}
        {h.deeper.length > 0 && (
          <Section title="Глубже" subtitle="Не на слуху, но в твоём ключе: до 50K прослушиваний." count={h.deeper.length}>
            <div className="flex flex-col">
              {h.deeper.slice(0, 6).map((t) => (
                <TrackRow key={t.id} track={t} playing={isPlaying(t)} onPlay={play} right={<span>{compact(t.playbackCount)} ▶</span>} />
              ))}
            </div>
          </Section>
        )}
      </div>

      {((s && s.liked.length > 0) || h.secondMixTracks.length > 0) && (
        <Section title="Затоны">
          <div className="flex flex-col gap-6">
            {s && s.liked.length > 0 && (
              <div>
                <div className="mb-2 flex items-baseline gap-2 text-sm"><span className="tabular-nums text-ink-3">01</span><span className="font-semibold">Любимые треки</span></div>
                <Strip>{s.liked.slice(0, 12).map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={play} />)}</Strip>
              </div>
            )}
            {h.secondMixTracks.length > 0 && (
              <div>
                <div className="mb-2 flex items-baseline gap-2 text-sm"><span className="tabular-nums text-ink-3">02</span><span className="font-semibold">Рекомендации для вас</span>
                  {h.secondMix?.permalinkUrl && <button type="button" onClick={() => player.playCollection(h.secondMix!.permalinkUrl!, h.secondMixTracks)} className="ml-2 text-xs text-accent-2 hover:underline">Играть всё</button>}
                  {h.secondMix && <button type="button" onClick={() => onOpenPlaylist(refFromCatalog(h.secondMix!))} className="ml-2 text-xs text-accent-2 hover:underline">Открыть список</button>}</div>
                <Strip>{h.secondMixTracks.slice(0, 12).map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={play} />)}</Strip>
              </div>
            )}
          </div>
        </Section>
      )}

      <p className="pb-2 text-center text-sm text-ink-3">{ribs ? 'Течение продолжается, очередь доливается сама' : '∞ течение продолжается'}</p>
    </div>
  </>);
}

function Flow({ hero, mixTitle, player, view, waveformFor, loading, onSwim, onRefresh, playing, onOpenMix }: {
  hero: Track; mixTitle: string; player: PlayerStore; view: PlayerView; waveformFor: (u: string) => Promise<number[]>;
  loading: boolean; onSwim: () => void; onRefresh: () => void; playing: boolean; onOpenMix?: () => void;
}) {
  const bars = useWaveform(waveformFor, hero.permalinkUrl);
  const { pos, duration } = usePosition(player, 10);
  const progress = playing && duration > 0 ? pos / duration : 0, id = hero.permalinkUrl ?? String(hero.id);
  return (
    <Panel className="flex flex-col gap-6 p-6 md:flex-row">
      <Cover url={hero.artworkUrl ?? hero.artistAvatarUrl} title={hero.title} size="t500x500" flow={player} className="size-52 shrink-0 shadow-xl shadow-accent/20" />
      <div className="flex min-w-0 flex-1 flex-col">
        <div className="text-xs font-semibold tracking-[0.2em] text-ink-2">ТЕЧЕНИЕ · {mixTitle.toUpperCase()}</div>
        <NameSwap flow={player} id={id}>
          <div className="mt-1 truncate text-3xl font-bold">{hero.title}</div>
          <div className="truncate text-ink-2">{hero.artist}</div>
        </NameSwap>
        <div className="mt-auto pt-5">
          <div className="relative h-16">
            <BarsWave flow={player} id={id} bars={bars} progress={progress} hero />
            {bars.length === 0 && <div className="sq-line absolute inset-x-0 top-1/2 h-1.5 -translate-y-1/2 rounded-full bg-fade/10"><div className="h-full rounded-full bg-accent" style={{ width: `${progress * 100}%` }} /></div>}
          </div>
          <div className="mt-1 flex justify-between text-xs tabular-nums text-ink-3"><span>{playing ? formatTime(pos) : '0:00'}</span><span>{formatTime(hero.durationMs / 1000)}</span></div>
          <div className="mt-4 flex items-center gap-3">
            <button type="button" onClick={onSwim} disabled={view.starting}
              className="sq-btn sq-btn-primary flex items-center gap-2 px-6 py-2.5 text-sm font-semibold transition-transform disabled:opacity-60">
              <I.Play size={16} fill /> {view.starting ? 'Запускаю…' : 'Плыть по течению'}
            </button>
            {onOpenMix && <button type="button" onClick={onOpenMix} className="sq-btn sq-btn-ghost px-4 py-2 text-sm">Весь микс</button>}
            <button type="button" aria-label="Обновить течение" title="Обновить" onClick={onRefresh} disabled={loading}
              className="grid size-10 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
            <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => void siteOpen('/')}
              className="grid size-10 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink"><I.External size={18} /></button>
          </div>
        </div>
      </div>
    </Panel>
  );
}

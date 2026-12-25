import { listWith } from '../lib/native/queue';
import { useEffect, useMemo, useState, useSyncExternalStore } from 'react';
import type { LibraryModel, LibraryView } from '../lib/library';
import type { PlayerStore } from '../lib/store';
import { ageLabel, clockTime, compact, greeting, samePage, type PlaylistItem, type Track } from '../lib/models';
import { siteOpen } from '../lib/tauri';
import { refFromItem, type PlaylistRef } from '../lib/playlist';
import { PageHeading } from '../ui/PageHead';
import { useDesign } from '../ui/design';
import { pageHead, isPlain, plainStep, shapeOf } from '../lib/design';
import { Avatar } from '../ui/Avatar';
import { Cover } from '../ui/art';
import { Panel, PlaylistCard, Section, Strip, TrackCard, TrackRow, plural, MenuButton } from '../ui/common';
import * as I from '../ui/icons';
import { NewPlaylistButton } from '../ui/NewPlaylist';
import { usePlaylistBook } from '../ui/TrackMenu';
import { RibsLibrary } from '../ribs/pages/Library';

const BAR_COLORS = ['#ef5350', '#f59e0b', '#b44cf0', '#6366f1', '#22c55e'];
type Tab = 'overview' | 'likes' | 'playlists' | 'albums' | 'artists';
const TABS: Tab[] = ['overview', 'likes', 'playlists', 'albums', 'artists'];

const pathOf = (u: string | null) => { try { return u ? new URL(u).pathname : '/'; } catch { return '/'; } };

function useTab(): [Tab, (t: Tab) => void] {
  const [tab, set] = useState<Tab>(() => { try { const t = localStorage.getItem('sq.libraryTab') as Tab; return TABS.includes(t) ? t : 'overview'; } catch { return 'overview'; } });
  return [tab, (t) => { set(t); try { localStorage.setItem('sq.libraryTab', t); } catch { /* ignore */ } }];
}

function SyncPill({ v, onRefresh }: { v: LibraryView; onRefresh: () => void }) {
  if (v.state.kind === 'loading' || v.state.kind === 'idle') return <span className="text-sm text-ink-2">Загружаю вашу музыку…</span>;
  if (v.state.kind === 'failed') return <span className="text-sm text-red-300">{v.state.message}</span>;
  if (v.refreshError) return (
    <span className="text-sm text-amber-300">
      Показаны данные от {v.shownFrom ? clockTime(v.shownFrom) : '—'}. {v.refreshError}{' '}
      <button type="button" onClick={onRefresh} className="underline">Повторить</button>
    </span>
  );
  if (v.refreshing) return <span className="text-sm text-ink-2">{v.shownFrom ? `Сохранённые данные от ${clockTime(v.shownFrom)}. ` : ''}Обновляю…</span>;
  return <span className="inline-flex items-center gap-2 rounded-full bg-emerald-400/10 px-3 py-1 text-xs font-medium text-emerald-300"><span className="size-1.5 rounded-full bg-emerald-300" />Синхронизировано</span>;
}

export function LibraryPage({ model, player, view, onOpenPlaylist }: { model: LibraryModel; player: PlayerStore; view: ReturnType<PlayerStore['getView']>; onOpenPlaylist: (r: PlaylistRef) => void }) {
  const v = useSyncExternalStore(model.subscribe, model.getView);
  const { preset } = useDesign();
  const [tab, setTab] = useTab();
  const book = usePlaylistBook();
  useEffect(() => { void model.loadIfNeeded(); }, [model]);
  const s = v.snapshot;
  const now = Date.now();
  const play = (t: Track) => player.playTracks(t, listWith(t, s?.liked, s?.recent, s?.likedPool));
  const isPlaying = (t: Track) => view.hasTrack && samePage(t.permalinkUrl, view.track.url);
  const openPl = (p: PlaylistItem) => onOpenPlaylist(refFromItem(p));
  const playPl = (p: PlaylistItem) => player.playList({ id: String(p.id), isSystem: false });
  const yourSound = useMemo(() => s?.likedPool ?? [], [s]);
  if (preset === 'ribs') return <RibsLibrary model={model} view={v} player={player} isPlaying={isPlaying} tab={tab} onTab={setTab} onOpen={openPl} onPlayList={playPl} />;

  return (
    <div className="mx-auto flex max-w-5xl flex-col gap-7 px-8 py-6">
      <Panel className="flex flex-col gap-6 p-7">
        <div className="flex items-center gap-6">
          <Avatar url={s?.profile.avatarUrl ?? null} name={s?.profile.username ?? 'me'} size={96} />
          <div className="min-w-0 flex-1">
            <PageHeading head={pageHead('library', preset, { greeting: greeting(new Date().getHours()), name: s?.profile.username ?? '' })} size={preset === 'y2k' || preset === 'glitch' ? 34 : 38}>
              <div className="mt-2"><SyncPill v={v} onRefresh={() => void model.refresh()} /></div>
            </PageHeading>
          </div>
          <div className="flex shrink-0 flex-col items-end gap-3">
            {v.state.kind === 'ready' && yourSound.length > 0 && (
              <button type="button" onClick={() => play(yourSound[Math.floor(Math.random() * yourSound.length)])}
                className="sq-btn sq-btn-primary flex items-center gap-2 px-5 py-2.5 text-sm font-semibold transition-transform">
                <I.Shuffle size={16} /> Играть твой звук
              </button>
            )}
            <div className="flex gap-1">
              <button type="button" aria-label="Обновить" title="Обновить" onClick={() => void model.refresh()} disabled={v.refreshing || v.state.kind === 'loading'}
                className="grid size-9 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
              <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => siteOpen('/you/library')}
                className="grid size-9 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink"><I.External size={18} /></button>
            </div>
          </div>
        </div>
        {s?.fingerprint && s.fingerprint.shares.length > 0 && <Fingerprint fp={s.fingerprint} />}
        {v.state.kind === 'failed' && (
          <button type="button" onClick={() => void model.refresh()} className="sq-btn sq-btn-ghost self-start px-4 py-2 text-sm">Попробовать снова</button>
        )}
      </Panel>

      {v.state.kind === 'ready' && s && (
        <>
          <nav className="flex flex-wrap gap-2" aria-label="Разделы библиотеки">
            {([
              ['overview', 'Обзор', undefined], ['likes', 'Лайки', s.likedCount || undefined], ['playlists', 'Плейлисты', s.ownPlaylists.length + s.likedPlaylists.length],
              ['albums', 'Альбомы', s.likedAlbums.length], ['artists', 'Артисты', s.artists.length],
            ] as [Tab, string, number | undefined][]).map(([id, label, n]) => (
              <button key={id} type="button" onClick={() => setTab(id)} aria-pressed={tab === id}
                className="sq-tab px-4 py-2 text-sm font-medium" role="tab" aria-selected={tab === id}>
                {label}{n !== undefined && <span className="ml-1.5 opacity-70">{n}</span>}
              </button>
            ))}
          </nav>

          {tab === 'overview' && (
            <>
              <Fresh tracks={s.fresh} loading={v.freshLoading} now={now} play={play} isPlaying={isPlaying} />
              {s.recent.length > 0 && <Section title="Продолжить"><Strip>{s.recent.map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={play} />)}</Strip></Section>}
              {s.month.plays > 0 && <Month s={s.month} />}
              {s.ownPlaylists.length > 0 && <Section title="Ваши плейлисты" count={s.ownPlaylists.length} action={{ label: 'Все', onClick: () => setTab('playlists') }}><Strip>{s.ownPlaylists.slice(0, 10).map((p) => <PlaylistCard key={p.id} item={p} onOpen={() => openPl(p)} onPlay={() => playPl(p)} />)}</Strip></Section>}
              {s.likedAlbums.length > 0 && <Section title="Любимые альбомы" count={s.likedAlbums.length} action={{ label: 'Все', onClick: () => setTab('albums') }}><Strip>{s.likedAlbums.slice(0, 10).map((p) => <PlaylistCard key={p.id} item={p} onOpen={() => openPl(p)} onPlay={() => playPl(p)} />)}</Strip></Section>}
              {s.artists.length > 0 && <Section title="Артисты" count={s.artists.length} action={{ label: 'Все', onClick: () => setTab('artists') }}><Strip>{s.artists.slice(0, 12).map((a) => <ArtistCard key={a.id} a={a} />)}</Strip></Section>}
              {s.liked.length > 0 && <Section title="Любимые треки" count={s.likedCount} action={{ label: 'Все', onClick: () => setTab('likes') }}><Strip>{s.liked.map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={play} />)}</Strip></Section>}
              {s.liked.length === 0 && s.recent.length === 0 && s.ownPlaylists.length === 0 && <p className="text-ink-2">Здесь пока пусто: лайкни пару треков на сайте, и они появятся.</p>}
            </>
          )}
          {tab === 'likes' && <LikesGrid tracks={s.likedPool} total={s.likedCount} play={play} isPlaying={isPlaying} />}
          {tab === 'playlists' && (
            <>
              <Section title="Ваши плейлисты" count={s.ownPlaylists.length || undefined} extra={book && <NewPlaylistButton book={book} />}>{s.ownPlaylists.length === 0 ? <p className="text-ink-2">Своих плейлистов пока нет.</p> : <Grid>{s.ownPlaylists.map((p) => <PlaylistCard key={p.id} item={p} onOpen={() => openPl(p)} onPlay={() => playPl(p)} />)}</Grid>}</Section>
              {s.likedPlaylists.length > 0 && <Section title="Любимые плейлисты" count={s.likedPlaylists.length}><Grid>{s.likedPlaylists.map((p) => <PlaylistCard key={p.id} item={p} onOpen={() => openPl(p)} onPlay={() => playPl(p)} />)}</Grid></Section>}
            </>
          )}
          {tab === 'albums' && (s.likedAlbums.length ? <Grid>{s.likedAlbums.map((p) => <PlaylistCard key={p.id} item={p} onOpen={() => openPl(p)} onPlay={() => playPl(p)} />)}</Grid> : <p className="text-ink-2">Любимых альбомов пока нет.</p>)}
          {tab === 'artists' && (s.artists.length ? <Grid>{s.artists.map((a) => <ArtistCard key={a.id} a={a} />)}</Grid> : <p className="text-ink-2">Подписок пока нет.</p>)}
        </>
      )}
    </div>
  );
}

const Grid = ({ children }: { children: React.ReactNode }) => <div className="grid grid-cols-[repeat(auto-fill,minmax(10rem,1fr))] gap-x-4 gap-y-6 [&>*]:w-auto">{children}</div>;

function ArtistCard({ a }: { a: { name: string; avatarUrl: string | null; followers: number; permalinkUrl: string | null } }) {
  return (
    <button type="button" onClick={() => siteOpen(pathOf(a.permalinkUrl))} disabled={!a.permalinkUrl} title="Открыть на сайте" className="w-32 shrink-0 text-center disabled:cursor-default">
      <Cover url={a.avatarUrl} title={a.name} size="t200x200" round className="mx-auto w-28" />
      <div className="mt-2 truncate text-sm font-semibold">{a.name}</div>
      <div className="text-xs text-ink-3">{compact(a.followers)} подписчиков</div>
    </button>
  );
}

/** Gothic keeps colours out of the art: the same grey tone as the Mac app's Palette.tone. */
export function tone(hex: string, mono: boolean): string {
  if (!mono) return hex;
  const n = parseInt(hex.slice(1), 16);
  const luma = (0.2126 * ((n >> 16) & 255) + 0.7152 * ((n >> 8) & 255) + 0.0722 * (n & 255)) / 255;
  const v = Math.round((0.42 + 0.55 * luma) * 255);
  return `rgb(${v},${v},${v})`;
}

function Fingerprint({ fp }: { fp: NonNullable<NonNullable<LibraryView['snapshot']>['fingerprint']> }) {
  const { preset } = useDesign();
  const color = (i: number, other: boolean) => (other ? (isPlain(preset) ? 'var(--color-line)' : 'rgba(122,99,136,0.5)') : isPlain(preset) ? plainStep(i) : tone(BAR_COLORS[i % BAR_COLORS.length], preset === 'gothic'));
  const shape = (c: string): React.CSSProperties => {
    switch (preset) {
      case 'gothic': case 'glitch': return { background: c, outline: '1px solid #000', outlineOffset: -1 };
      case 'cute': return { background: c, outline: '2px solid var(--color-ornament)', outlineOffset: -2 };
      case 'y2k': return { background: `linear-gradient(180deg, rgba(255,255,255,.55), rgba(255,255,255,0) 55%), ${c}`, borderRadius: 999, outline: '1.5px solid var(--color-ornament)', outlineOffset: -1.5 };
      default: return { background: c, borderRadius: 6 };
    }
  };
  const title = preset === 'gothic' ? '+ SOUND FINGERPRINT · ТВОЙ ЗВУКОВОЙ ОТПЕЧАТОК' : preset === 'cute' ? 'твой звуковой отпечаток' : 'ТВОЙ ЗВУКОВОЙ ОТПЕЧАТОК';
  const counted = fp.totalTracks - fp.unspecified;
  return (
    <div>
      <div className={`mb-3 text-xs font-semibold text-ink-2 ${preset === 'gothic' ? 'font-label' : ''} ${preset === 'cute' ? '' : 'tracking-[0.2em]'}`}>{title}</div>
      <div className={`flex h-[26px] ${shapeOf(preset) === 'classic' ? 'gap-[3px]' : 'gap-0.5'}`} role="img" aria-label={fp.shares.map((x) => `${x.name} ${x.percent}%`).join(', ')}>
        {fp.shares.map((x, i) => <div key={x.name} style={{ flex: Math.max(x.percent, 1), ...shape(color(i, x.isOther)) }} />)}
      </div>
      <ul className="mt-3 flex flex-wrap gap-x-[22px] gap-y-1 text-sm">
        {fp.shares.map((x, i) => (
          <li key={x.name} className="flex items-center gap-[7px]"><span className="size-3" style={shape(color(i, x.isOther))} />
            <span className="font-medium text-ink-2">{x.name}</span><span className="font-label text-xs tabular-nums text-ink">{x.percent}%</span></li>
        ))}
      </ul>
      <p className="mt-2 text-xs text-ink-3">
        По {counted} трекам с жанром (лайки и история).{fp.unspecified > 0 ? ` Ещё ${fp.unspecified} без жанра не считаются.` : ''}
      </p>
    </div>
  );
}

function Fresh({ tracks, loading, now, play, isPlaying }: { tracks: Track[]; loading: boolean; now: number; play: (t: Track) => void; isPlaying: (t: Track) => boolean }) {
  const dateOf = (t: Track) => (t.displayDate !== null && t.displayDate <= now + 3_600_000 ? t.displayDate : t.createdAt ?? t.displayDate);
  if (tracks.length === 0) {
    return <Section title="Свежее от подписок"><p className="text-ink-2">{loading ? 'Ищу новые треки у твоих подписок…' : 'У твоих подписок за 2 месяца новых треков нет.'}</p></Section>;
  }
  const [first, ...rest] = tracks;
  return (
    <Section title="Свежее от подписок" count={tracks.length}>
      <div className="grid gap-5 md:grid-cols-[minmax(0,15rem)_1fr]">
        <MenuButton track={first} onClick={() => play(first)} className="group relative text-left">
          <Cover url={first.artworkUrl ?? first.artistAvatarUrl} title={first.title} size="t500x500" className={`w-full ${isPlaying(first) ? 'ring-2 ring-accent' : ''}`} />
          <span className="absolute top-3 left-3 rounded-md bg-accent px-2 py-0.5 text-[11px] font-bold tracking-wider text-on-accent">НОВОЕ · {ageLabel(dateOf(first), now)}</span>
          <div className="mt-2 truncate text-base font-bold">{first.title}</div>
          <div className="truncate text-sm text-ink-2">{first.artist}</div>
          <span className="absolute right-3 bottom-[4.2rem] grid size-12 place-items-center rounded-full bg-accent text-on-accent opacity-0 shadow-lg transition-opacity group-hover:opacity-100"><I.Play size={20} fill /></span>
        </MenuButton>
        <div className="flex flex-col">
          {rest.slice(0, 6).map((t) => <TrackRow key={t.id} track={t} playing={isPlaying(t)} onPlay={play} right={ageLabel(dateOf(t), now)} />)}
        </div>
      </div>
    </Section>
  );
}

function Month({ s }: { s: NonNullable<LibraryView['snapshot']>['month'] }) {
  const max = Math.max(1, ...s.perDay);
  return (
    <Panel className="flex flex-wrap items-center gap-x-10 gap-y-4 p-6">
      <div className="w-56 shrink-0">
        <div className="text-xs font-semibold tracking-[0.2em] text-ink-2">НЕДАВНО В МУЗЫКЕ</div>
        <div className="mt-1 text-sm text-ink-2">за {s.spanDays} {s.spanDays === 1 ? 'день' : s.spanDays < 5 ? 'дня' : 'дней'}, сколько отдаёт сайт</div>
      </div>
      <div className="flex gap-8">
        <Stat value={String(s.plays)} label={`прослушиван${s.plays % 10 === 1 && s.plays !== 11 ? 'ие' : 'ий'}`} />
        <Stat value={String(s.minutes)} label="минут" />
        {s.topArtist && <Stat value={s.topArtist} label="чаще всего" />}
      </div>
      <div className="ml-auto flex h-12 items-end gap-[3px]" aria-hidden>
        {s.perDay.map((n, i) => <div key={i} className="w-1.5 rounded-sm bg-accent/70" style={{ height: `${Math.max(8, (n / max) * 100)}%`, opacity: n ? 1 : 0.25 }} />)}
      </div>
    </Panel>
  );
}
const Stat = ({ value, label }: { value: string; label: string }) => (
  <div className="min-w-0 shrink-0"><div className="max-w-48 truncate text-2xl font-bold tabular-nums">{value}</div><div className="text-xs whitespace-nowrap text-ink-3">{label}</div></div>
);

function LikesGrid({ tracks, total, play, isPlaying }: { tracks: Track[]; total: number; play: (t: Track) => void; isPlaying: (t: Track) => boolean }) {
  const [shown, setShown] = useState(60);
  return (
    <Section title="Любимые треки" count={total}>
      <Grid>{tracks.slice(0, shown).map((t) => <TrackCard key={t.id} track={t} playing={isPlaying(t)} onPlay={play} />)}</Grid>
      {shown < tracks.length && <button type="button" onClick={() => setShown((n) => n + 60)} className="sq-btn sq-btn-ghost mt-5 px-5 py-2 text-sm">Показать ещё</button>}
      {total > tracks.length && <p className="mt-4 text-xs text-ink-3">Показаны последние {tracks.length} из {total} {plural(total)}. Остальные есть на сайте.</p>}
    </Section>
  );
}

import { listWith } from '../lib/native/queue';
import { memo, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import type { PlayerStore } from '../lib/store';
import { KIND_LABELS, type PlaylistModel, type PlaylistRef } from '../lib/playlist';
import { compact, samePage, type Track } from '../lib/models';
import { formatTime } from '../lib/player';
import { siteOpen } from '../lib/tauri';
import { Cover } from '../ui/art';
import { Panel, plural } from '../ui/common';
import * as I from '../ui/icons';
import { useTrackMenu } from '../ui/QueuePanel';
import { useDesign } from '../ui/design';
import { RibsPlaylist } from '../ribs/pages/Playlist';

const pathOf = (u: string | null) => { try { return u ? new URL(u).pathname : '/'; } catch { return '/'; } };

/** "1 ч 23 мин", "47 мин", "2 мин". */
export function longDuration(ms: number): string {
  const min = Math.max(1, Math.round(ms / 60_000));
  const h = Math.floor(min / 60), m = min % 60;
  return h > 0 ? `${h} ч ${m} мин` : `${min} мин`;
}

const Row = memo(function Row({ index, track, playing, onPlay }: { index: number; track: Track; playing: boolean; onPlay: (t: Track) => void }) {
  const menu = useTrackMenu(track);
  return (
    <button type="button" onClick={() => onPlay(track)} {...menu} aria-current={playing ? 'true' : undefined}
      className={`group flex w-full items-center gap-3 rounded-xl px-3 py-1.5 text-left transition-colors hover:bg-fade/5 ${playing ? 'bg-accent/15' : ''}`}>
      <span className="relative w-8 shrink-0 text-center text-sm tabular-nums text-ink-3">
        <span className="group-hover:invisible">{playing ? <I.Volume size={16} className="mx-auto text-accent-2" /> : index + 1}</span>
        <span className="absolute inset-0 hidden place-items-center text-ink group-hover:grid"><I.Play size={16} fill /></span>
      </span>
      <Cover url={track.artworkUrl ?? track.artistAvatarUrl} title={track.title} size="t120x120" live={playing} className="size-11 shrink-0 !rounded-lg" />
      <div className="min-w-0 flex-1">
        <div className={`truncate text-sm font-semibold ${playing ? 'text-accent-2' : ''}`}>{track.title}</div>
        <div className="truncate text-xs text-ink-2">{track.artist}</div>
      </div>
      {track.playbackCount > 0 && <span className="hidden shrink-0 text-xs tabular-nums text-ink-3 sm:block">{compact(track.playbackCount)}</span>}
      <span className="w-12 shrink-0 text-right text-xs tabular-nums text-ink-3">{formatTime(track.durationMs / 1000)}</span>
    </button>
  );
});

export function PlaylistPage({ model, playlist, player, view, onBack, from = 'Назад' }: {
  model: PlaylistModel; playlist: PlaylistRef; player: PlayerStore; view: ReturnType<PlayerStore['getView']>; onBack: () => void; from?: string;
}) {
  const v = useSyncExternalStore(model.subscribe, model.getView);
  useEffect(() => { void model.open(playlist); }, [model, playlist]);

  // The rest of the tracks load when the end of the list comes into view.
  const end = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = end.current;
    if (!el || typeof IntersectionObserver === 'undefined') return;
    const io = new IntersectionObserver((e) => { if (e.some((x) => x.isIntersecting)) void model.loadMore(); }, { rootMargin: '600px' });
    io.observe(el);
    return () => io.disconnect();
  }, [model, v.state, v.remaining, v.moreError]);

  const info = v.info;
  // While the app's own player plays this playlist, the rest of it is loaded (50 at a time) and added to the queue.
  const [feeding, setFeeding] = useState(false);
  useEffect(() => { setFeeding(false); }, [playlist]);
  useEffect(() => {
    if (!feeding || v.query.trim() || v.state !== 'ready') return;
    player.appendTracks(v.rows.map((r) => r.track));
    if (v.remaining > 0 && !v.loadingMore && !v.moreError) void model.loadMore();
  }, [feeding, v.rows, v.remaining, v.loadingMore, v.moreError, v.state, v.query, model, player]);
  const track = (t: Track) => {
    player.playTracks(t, listWith(t, v.rows.map((r) => r.track)));
    setFeeding(true);
  };
  const playAll = () => { if (v.rows[0]) track(v.rows[0].track); };
  const isPlaying = (t: Track) => view.hasTrack && samePage(t.permalinkUrl, view.track.url);
  const loadedAll = v.remaining === 0 && v.state === 'ready';
  const duration = info?.durationMs ?? (loadedAll ? v.rows.reduce((a, r) => a + r.track.durationMs, 0) : null);
  const searching = v.query.trim().length > 0;
  const { preset } = useDesign();
  const site = () => void siteOpen(pathOf(info?.permalinkUrl ?? playlist.permalinkUrl));
  if (preset === 'ribs') return (
    <RibsPlaylist view={v} playlist={playlist} player={player} from={from} starting={view.starting} duration={duration ? longDuration(duration) : null} isPlaying={isPlaying} onTrack={track} onPlayAll={playAll}
      onSite={site} onBack={onBack} onQuery={(q) => void model.setQuery(q)} onRetry={() => void model.open(playlist)} onMore={() => void model.loadMore()} end={end} />
  );

  return (
    <div className="mx-auto flex max-w-5xl flex-col gap-6 px-8 py-6">
      <div>
        <button type="button" onClick={onBack} className="flex items-center gap-1.5 rounded-full py-1 pr-3 text-sm text-ink-2 hover:text-ink"><I.Back size={16} /> Назад</button>
      </div>
      <Panel className="flex items-center gap-6 p-6">
        <Cover url={info?.artworkUrl ?? null} title={info?.title ?? playlist.title} size="t300x300" className="size-40 shrink-0 shadow-xl shadow-accent/20" />
        <div className="min-w-0 flex-1">
          <div className="text-xs font-semibold tracking-[0.2em] text-ink-2">{(info ? KIND_LABELS[info.kind] : 'Плейлист').toUpperCase()}</div>
          <h1 className="mt-1 truncate text-3xl font-bold tracking-tight" title={info?.title}>{info?.title ?? playlist.title}</h1>
          {info?.owner && <div className="truncate text-ink-2">{info.owner}</div>}
          <div className="mt-1 text-sm text-ink-3">
            {(v.total || playlist.trackCount)} {plural(v.total || playlist.trackCount)}
            {duration ? ` · ${longDuration(duration)}` : ''}
            {info && info.likes > 0 ? ` · ♡ ${compact(info.likes)}` : ''}
          </div>
          <div className="mt-4 flex items-center gap-3">
            <button type="button" onClick={playAll} disabled={view.starting || (v.state !== 'ready' && !info?.permalinkUrl)}
              className="sq-btn sq-btn-primary flex items-center gap-2 px-6 py-2.5 text-sm font-semibold transition-transform disabled:opacity-60">
              <I.Play size={16} fill /> {view.starting ? 'Запускаю…' : 'Играть'}
            </button>
            <button type="button" onClick={site}
              className="sq-btn sq-btn-ghost flex items-center gap-2 px-4 py-2.5 text-sm"><I.External size={16} /> Открыть на сайте</button>
          </div>
        </div>
      </Panel>

      {v.state === 'failed' ? (
        <Panel className="p-6">
          <p className="text-red-300">{v.message ?? 'Не удалось загрузить плейлист.'}</p>
          <button type="button" onClick={() => void model.open(playlist)} className="sq-btn sq-btn-ghost mt-3 px-4 py-1.5 text-sm">Повторить</button>
        </Panel>
      ) : (
        <section>
          <input
            value={v.query} onChange={(e) => void model.setQuery(e.target.value)} spellCheck={false} aria-label="Найти в плейлисте"
            placeholder="Найти в плейлисте: название или артист"
            className="mb-3 w-full max-w-md rounded-full border border-transparent bg-surface px-4 py-2 text-sm text-ink outline-none placeholder:text-ink-3 focus:border-accent/60"
          />
          {v.state === 'loading' && <p className="px-3 py-4 text-ink-2">Загружаю плейлист…</p>}
          <div>
            {v.rows.map((r) => <Row key={`${r.index}-${r.track.id}`} index={r.index} track={r.track} playing={isPlaying(r.track)} onPlay={track} />)}
          </div>
          {searching && v.rows.length === 0 && !v.loadingMore && v.remaining === 0 && <p className="px-3 py-4 text-ink-2">Ничего не нашлось. Попробуй другой запрос.</p>}
          {v.state === 'ready' && v.remaining > 0 && !v.moreError && (
            <div ref={end} className="px-3 py-4 text-sm text-ink-3">{searching ? 'Ищу по всему списку…' : `Загружаю ещё… (осталось ${v.remaining})`}</div>
          )}
          {v.moreError && (
            <div className="px-3 py-4 text-sm text-amber-300">
              Не удалось догрузить: {v.moreError}{' '}
              <button type="button" onClick={() => void model.loadMore()} className="underline">Повторить</button>
            </div>
          )}
        </section>
      )}
    </div>
  );
}

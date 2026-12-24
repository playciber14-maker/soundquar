import { listWith } from '../lib/native/queue';
import { useEffect, useMemo, useSyncExternalStore } from 'react';
import type { LibraryModel } from '../lib/library';
import type { PlayerStore } from '../lib/store';
import { formatTime } from '../lib/player';
import { clockTime, groupHistoryByDay, samePage, type Track } from '../lib/models';
import { siteOpen } from '../lib/tauri';
import { TrackRow } from '../ui/common';
import { PageHeading } from '../ui/PageHead';
import { useDesign } from '../ui/design';
import { pageHead, isPlain } from '../lib/design';
import { BiohazardMark, IronCross, Sparkle, Sprite } from '../ui/ornaments';
import * as I from '../ui/icons';
import { RibsHistory } from '../ribs/pages/History';

const lineColor = { gothic: '#4d4d4d', cute: 'var(--color-ornament)', y2k: 'color-mix(in srgb, var(--color-ornament) 60%, transparent)', glitch: 'color-mix(in srgb, var(--color-accent) 50%, transparent)', ribs: 'var(--color-line)', classic: 'color-mix(in srgb, var(--color-accent) 35%, transparent)', black: 'var(--color-line)', white: 'var(--color-line)', gray: 'var(--color-line)' } as const;

/** The marker of a day on the timeline: a cross (Готика), a pixel x_x face (Creepy cute), a sparkle (Y2K), the biohazard sign (Glitchcore), a dot (Классика). */
function DayMarker() {
  const { preset } = useDesign();
  if (preset === 'gothic') return <IronCross w={18} fill="#fff" />;
  if (preset === 'cute') return <Sprite id="xFace" pixel={2.6} />;
  if (preset === 'y2k') return <Sparkle w={18} h={22} fill="var(--color-ornament)" />;
  if (preset === 'glitch') return <span style={{ filter: 'drop-shadow(0 0 5px var(--color-accent))' }}><BiohazardMark size={18} color="var(--color-accent)" /></span>;
  return <span className="size-3 rounded-full bg-accent" style={isPlain(preset) ? undefined : { boxShadow: '0 0 6px var(--color-accent)' }} />;
}

export function HistoryPage({ model, player, view }: { model: LibraryModel; player: PlayerStore; view: ReturnType<PlayerStore['getView']> }) {
  const v = useSyncExternalStore(model.subscribe, model.getView);
  const { preset } = useDesign();
  useEffect(() => { void model.loadIfNeeded(); }, [model]);
  const history = v.snapshot?.history;
  const days = useMemo(() => (history ? groupHistoryByDay(history, Date.now()) : []), [history]);
  const play = (t: Track) => player.playTracks(t, listWith(t, history?.map((e) => e.track)));
  if (preset === 'ribs') return <RibsHistory model={model} view={v} days={days} isPlaying={(t) => view.hasTrack && samePage(t.permalinkUrl, view.track.url)} onPlay={play} />;

  return (
    <div className="mx-auto flex max-w-[1100px] flex-col gap-6 px-9 py-6" style={{ ['--sq-line-color' as string]: lineColor[preset] }}>
      <div className="flex items-end gap-3">
        <PageHeading head={pageHead('history', preset)}>
          <p className="mt-2 text-ink-2">{history && history.length > 0 ? `${history.length} последних прослушиваний` : 'Что вы слушали недавно'}</p>
        </PageHeading>
        <div className="ml-auto flex gap-1">
          <button type="button" aria-label="Обновить" title="Обновить" onClick={() => void model.refresh()} disabled={v.refreshing || v.state.kind === 'loading'}
            className="grid size-9 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
          <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => siteOpen('/you/history')}
            className="grid size-9 place-items-center rounded-full text-ink-2 hover:bg-fade/5 hover:text-ink"><I.External size={18} /></button>
        </div>
      </div>
      {(v.state.kind === 'idle' || v.state.kind === 'loading') && <p className="text-ink-2">Загружаю историю…</p>}
      {v.state.kind === 'failed' && (
        <div className="flex flex-col items-start gap-3"><p className="text-red-300">{v.state.message}</p>
          <button type="button" onClick={() => void model.refresh()} className="sq-btn sq-btn-ghost px-4 py-2 text-sm">Попробовать снова</button></div>
      )}
      {v.refreshError && <p className="text-sm text-amber-300">Показаны сохранённые данные. {v.refreshError}</p>}
      {v.state.kind === 'ready' && days.length === 0 && <p className="text-ink-2">История пока пуста. Включи любой трек, и он появится здесь.</p>}
      {/* a timeline: a line down the left with a marker for each day */}
      <div>
        {days.map((d) => (
          <section key={d.title} className="flex gap-[18px]">
            <div className="flex w-[30px] shrink-0 flex-col items-center">
              <div className="grid size-[30px] place-items-center"><DayMarker /></div>
              <div className="flex-1" style={{ width: preset === 'cute' ? 3 : 1, background: 'var(--sq-line-color)' }} />
            </div>
            <div className="min-w-0 flex-1 pb-[26px]">
              <div className="flex h-[30px] items-center gap-3">
                <h2 className={`text-ink ${preset === 'gothic' ? 'font-label text-[13px] font-bold tracking-[0.15em] uppercase' : preset === 'cute' ? 'font-title text-xl' : preset === 'y2k' || preset === 'glitch' ? 'font-label text-[13px] font-bold tracking-[0.15em] uppercase' : 'text-[13px] font-semibold tracking-[0.15em] uppercase'}`}>{d.title}</h2>
                <span className="font-label text-xs text-ink-3">{preset === 'gothic' ? `[${d.entries.length}]` : d.entries.length}</span>
              </div>
              <div className="mt-2.5 flex flex-col gap-0.5">
                {d.entries.map((e, i) => (
                  <TrackRow key={`${e.track.id}-${e.playedAt}-${i}`} track={e.track} onPlay={play} playing={view.hasTrack && samePage(e.track.permalinkUrl, view.track.url)}
                    right={<span className="font-label">{clockTime(e.playedAt)}{e.track.genre ? `  ·  ${e.track.genre}` : ''}  ·  {formatTime(e.track.durationMs / 1000)}</span>} />
                ))}
              </div>
            </div>
          </section>
        ))}
      </div>
      {days.length > 0 && <p className="text-xs text-ink-3">Сайт отдаёт историю только за несколько последних дней, поэтому здесь показаны последние {history?.length} прослушиваний.</p>}
    </div>
  );
}

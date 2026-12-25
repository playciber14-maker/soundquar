import type { ReactNode } from 'react';
import { formatTime } from '../lib/player';
import { compact, type Track } from '../lib/models';
import { Cover } from './art';
import { useDesign } from './design';
import { AsciiCorners, Sparkle, Sprite, StitchRow } from './ornaments';
import * as I from './icons';
import { useTrackMenu } from './TrackMenu';
import { RibsTrackCard, RibsTrackRow } from '../ribs/cards';

export function Panel({ children, className = '' }: { children: ReactNode; className?: string }) {
  const { preset } = useDesign();
  return (
    <section className={`sq-panel ${className}`}>
      {preset === 'gothic' && <AsciiCorners />}
      {preset === 'cute' && <StitchRow color="var(--color-ornament)" />}
      {children}
    </section>
  );
}

/** A section title in the look of the preset (Mac: PresetSectionTitle). */
export function SectionTitle({ title, count }: { title: string; count?: number }) {
  const { preset } = useDesign();
  if (preset === 'gothic') return (
    <div className="flex min-w-0 items-baseline gap-2.5 overflow-hidden">
      <span className="font-label shrink-0 text-sm font-bold tracking-[0.14em] uppercase">+ {title}</span>
      {count !== undefined && <span className="font-label shrink-0 text-xs text-ink-3">[{count}]</span>}
      <span aria-hidden className="font-label min-w-0 flex-1 overflow-hidden text-[10px] whitespace-nowrap text-[#4d4d4d]">{'· '.repeat(120)}</span>
    </div>
  );
  if (preset === 'cute') return (
    <div className="flex items-center gap-2.5"><Sprite id="heart" pixel={2.6} /><h2 className="font-title text-[26px] leading-none">{title.toLowerCase()}</h2>{count !== undefined && <span className="font-label text-sm text-accent-2">×{count}</span>}</div>
  );
  if (preset === 'y2k') return (
    <div className="flex items-center gap-2.5"><Sparkle w={18} h={22} fill="var(--color-ornament)" /><h2 className="font-display text-[24px] leading-none text-ornament italic">{title}</h2>{count !== undefined && <span className="font-label text-[13px] text-accent-2">×{count}</span>}<span className="h-0.5 flex-1 bg-ornament" /></div>
  );
  if (preset === 'glitch') return (
    <div className="flex items-center gap-2.5"><span className="font-label text-sm font-bold text-accent">&gt;&gt;</span>
      <h2 className="font-display relative text-[24px] leading-none uppercase" style={{ textShadow: '-2px 0 var(--color-accent-2)' }}>{title}</h2>{count !== undefined && <span className="font-label text-xs text-accent">[{count}]</span>}</div>
  );
  if (preset === 'ribs') return <div className="flex items-baseline gap-2.5"><h2 className="text-[24px] leading-tight font-semibold">{title}</h2>{count !== undefined && <span className="text-[16px] text-ink-3">{count}</span>}</div>;
  return <div className="flex items-baseline gap-2"><h2 className="text-lg font-bold tracking-tight">{title}</h2>{count !== undefined && <span className="text-sm text-ink-3">{count}</span>}</div>;
}

export function Section({ title, subtitle, count, action, extra, children }: { title: string; subtitle?: string; count?: number; action?: { label: string; onClick: () => void }; extra?: ReactNode; children: ReactNode }) {
  return (
    <section>
      <div className="mb-3 flex items-center gap-2">
        <div className="min-w-0 flex-1"><SectionTitle title={title} count={count} /></div>
        {action && <button type="button" onClick={action.onClick} className="shrink-0 text-sm text-ink-2 hover:text-ink">{action.label} ›</button>}
        {extra}
      </div>
      {subtitle && <p className="-mt-1 mb-3 text-sm text-ink-3">{subtitle}</p>}
      {children}
    </section>
  );
}

/** A horizontal strip that scrolls sideways. */
export const Strip = ({ children }: { children: ReactNode }) => (
  <div className="sq-strip -mx-1 flex gap-4 overflow-x-auto px-1 pb-2 [scrollbar-width:thin]">{children}</div>
);

/** A button that plays `track`; right click (or the menu key) opens "Play next" / "Add to queue". */
export function MenuButton({ track, onClick, className, title, children }: { track: Track; onClick: () => void; className?: string; title?: string; children: ReactNode }) {
  const menu = useTrackMenu(track);
  return <button type="button" onClick={onClick} {...menu} className={className} title={title}>{children}</button>;
}

type CardProps = { track: Track; playing?: boolean; onPlay: (t: Track) => void };
export const TrackCard = (p: CardProps) => (useDesign().preset === 'ribs' ? <RibsTrackCard size={160} {...p} /> : <PlainTrackCard {...p} />);
function PlainTrackCard({ track, playing, onPlay }: CardProps) {
  const menu = useTrackMenu(track);
  return (
    <button type="button" onClick={() => onPlay(track)} {...menu} className="group w-40 shrink-0 text-left" title={`${track.title} — ${track.artist}`}>
      <div className="relative">
        <Cover url={track.artworkUrl ?? track.artistAvatarUrl} title={track.title} live={playing} className={`w-full ${playing ? 'ring-2 ring-accent' : ''}`} />
        <span className="absolute bottom-2 left-2 rounded-md bg-black/60 px-1.5 py-0.5 text-[11px] tabular-nums text-white">{formatTime(track.durationMs / 1000)}</span>
        <span className="absolute right-2 bottom-2 grid size-10 translate-y-1 place-items-center rounded-full bg-accent text-on-accent opacity-0 shadow-lg transition-all group-hover:translate-y-0 group-hover:opacity-100">
          <I.Play size={18} fill />
        </span>
      </div>
      <div className="mt-2 truncate text-sm font-semibold">{track.title}</div>
      <div className="truncate text-xs text-ink-2">{track.artist}</div>
    </button>
  );
}

export function PlaylistCard({ item, onOpen, onPlay, hint = 'Открыть' }: { item: { title: string; trackCount: number; artworkUrl: string | null; isAlbum: boolean; isPublic: boolean; ownerName: string }; onOpen: () => void; onPlay?: () => void; hint?: string }) {
  return (
    <div className="group w-40 shrink-0 text-left">
      <div className="relative">
        <button type="button" onClick={onOpen} title={hint} aria-label={`${hint}: ${item.title}`} className="block w-full text-left">
          <Cover url={item.artworkUrl} title={item.title} className="w-full" />
        </button>
        {onPlay && (
          <button type="button" onClick={onPlay} aria-label={`Играть: ${item.title}`} title="Играть"
            className="absolute right-2 bottom-2 grid size-10 translate-y-1 place-items-center rounded-full bg-accent text-on-accent opacity-0 shadow-lg transition-all hover:scale-105 focus-visible:translate-y-0 focus-visible:opacity-100 group-hover:translate-y-0 group-hover:opacity-100">
            <I.Play size={18} fill />
          </button>
        )}
        {item.isAlbum && <span className="pointer-events-none absolute top-2 left-2 rounded-md bg-black/60 px-1.5 py-0.5 text-[10px] font-semibold tracking-wider text-white">АЛЬБОМ</span>}
        {!item.isPublic && <span className="pointer-events-none absolute top-2 right-2 rounded-md bg-black/60 px-1.5 py-0.5 text-[10px] text-white">закрытый</span>}
      </div>
      <button type="button" onClick={onOpen} tabIndex={-1} className="mt-2 block w-full text-left">
        <div className="truncate text-sm font-semibold">{item.title}</div>
        <div className="truncate text-xs text-ink-2">{item.trackCount} {plural(item.trackCount)}{item.ownerName ? ` · ${item.ownerName}` : ''}</div>
      </button>
    </div>
  );
}

export const plural = (n: number) => { const a = n % 10, b = n % 100; return a === 1 && b !== 11 ? 'трек' : a >= 2 && a <= 4 && (b < 10 || b >= 20) ? 'трека' : 'треков'; };

type RowProps = { track: Track; right?: ReactNode; playing?: boolean; onPlay: (t: Track) => void };
export const TrackRow = (p: RowProps) => (useDesign().preset === 'ribs' ? <RibsTrackRow track={p.track} playing={p.playing} onPlay={p.onPlay} trailing={p.right ?? formatTime(p.track.durationMs / 1000)} /> : <PlainTrackRow {...p} />);
function PlainTrackRow({ track, right, playing, onPlay }: RowProps) {
  const menu = useTrackMenu(track);
  return (
    <button type="button" onClick={() => onPlay(track)} {...menu} className={`group flex w-full items-center gap-3 rounded-xl px-2 py-1.5 text-left transition-colors hover:bg-fade/5 ${playing ? 'bg-accent/15' : ''}`}>
      <div className="relative size-12 shrink-0">
        <Cover url={track.artworkUrl ?? track.artistAvatarUrl} title={track.title} size="t120x120" live={playing} className="size-12 !rounded-lg" />
        <span className="absolute inset-0 grid place-items-center rounded-lg bg-black/50 text-white opacity-0 transition-opacity group-hover:opacity-100"><I.Play size={18} fill /></span>
      </div>
      <div className="min-w-0 flex-1">
        <div className="truncate text-sm font-semibold">{track.title}</div>
        <div className="truncate text-xs text-ink-2">{track.artist}{track.playbackCount > 0 ? ` · ${compact(track.playbackCount)}` : ''}</div>
      </div>
      <div className="shrink-0 text-xs tabular-nums text-ink-3">{right ?? formatTime(track.durationMs / 1000)}</div>
    </button>
  );
}

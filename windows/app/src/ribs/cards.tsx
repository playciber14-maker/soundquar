// Cards and rows of "На рёбрах" (Mac: Pages/Ribs/RibsCards.swift). The other looks draw theirs in ui/common.tsx.
import { useState, type ReactNode } from 'react';
import { artworkSized, compact, type Artist, type Track } from '../lib/models';
import { useTrackMenu } from '../ui/QueuePanel';
import { hash } from './disc';
import { form, tracks as tracksWord } from './plural';
import { AlbumFilms, Caption, ChestFilm, DrawnRing, FilmDisc, PaperEnvelope, PlayMark, chestHeight, envelopeHeight } from './things';

/** Under the pointer, or reached with the keyboard. */
export function useHover() {
  const [hover, set] = useState(false);
  return [hover, {
    onPointerEnter: () => set(true), onPointerLeave: () => set(false),
    onFocus: (e: React.FocusEvent<HTMLElement>) => { if (e.target.matches(':focus-visible')) set(true); }, onBlur: () => set(false),
  }] as const;
}
export const ringId = (t: Track) => t.permalinkUrl ?? String(t.id);
const CAPTION = 39;

export const trackCardHeight = (s: number) => s + 9 + CAPTION;
export function RibsTrackCard({ track, size, detail, playing = false, onPlay, className = '' }: { track: Track; size: number; detail?: string; playing?: boolean; onPlay: (t: Track) => void; className?: string }) {
  const menu = useTrackMenu(track), [hover, on] = useHover();
  return (
    <button type="button" onClick={() => onPlay(track)} {...menu} {...on} aria-label={`${track.title || 'Без названия'}, ${detail ?? track.artist}`} aria-current={playing ? 'true' : undefined} className={`block shrink-0 text-left ${className}`} style={{ width: detail === undefined ? size : size + 40 }}>
      <span className="relative block" style={{ width: size, height: size, marginBottom: 9 }}>
        <FilmDisc url={track.artworkUrl ?? track.artistAvatarUrl} seed={track.id} size={size} lit={hover || playing} />
        <PlayMark size={size > 150 ? 46 : 38} className="absolute top-1/2 left-1/2 -translate-1/2 transition-opacity duration-[120ms]" style={{ opacity: hover ? 1 : 0 }} />
      </span>
      <Caption title={track.title} detail={detail ?? track.artist} red={playing} id={ringId(track)} width={detail === undefined ? size : size + 40} />
    </button>
  );
}

export interface ListItem { id: number | string; title: string; by: string; trackCount: number; artworkUrl: string | null; isAlbum: boolean; locked?: boolean }
export const playlistCardHeight = (s: number, album: boolean) => (album ? 10 + s + 14 + CAPTION : envelopeHeight(s));
/** A playlist in its envelope, an album on its clip; "▶" under the pointer plays all of it, the card opens the list. */
export function RibsPlaylistCard({ item: p, size: s, onOpen, onPlay }: { item: ListItem; size: number; onOpen: () => void; onPlay?: () => void }) {
  const [hover, on] = useHover(), seed = typeof p.id === 'number' ? p.id : hash(p.id) % 997, count = p.trackCount > 0 ? `${p.trackCount} ${tracksWord(p.trackCount)}` : '';
  const at = p.isAlbum ? 10 + s / 2 - 22 : s * 0.15 - 22;
  return (
    <div {...on} className="relative shrink-0" style={{ width: s, height: playlistCardHeight(s, p.isAlbum), paddingTop: p.isAlbum ? 10 : 0 }}>
      <button type="button" onClick={onOpen} title={p.title} aria-label={[`${p.isAlbum ? 'Альбом' : 'Плейлист'}: ${p.title || 'Без названия'}`, p.by, count, p.locked ? 'закрытый' : ''].filter(Boolean).join(', ')} className="block text-left">
        {p.isAlbum ? <><AlbumFilms art={p.artworkUrl} seed={seed} size={s} lit={hover} /><span className="mt-3.5 block"><Caption title={p.title} detail={[p.by, count].filter(Boolean).join(', ')} width={s} /></span></>
          : <PaperEnvelope title={p.title} left={p.by} right={count} art={p.artworkUrl} seed={seed} size={s} locked={p.locked} lit={hover} />}
      </button>
      {onPlay && <button type="button" onClick={onPlay} title="Играть весь плейлист" aria-label={`Играть: ${p.title || 'Без названия'}`} className="absolute rounded-full transition-opacity duration-[120ms] focus-visible:opacity-100" style={{ left: s / 2 - 22 + (p.isAlbum ? 0 : s * 0.04), top: at, opacity: hover ? 1 : 0, pointerEvents: hover ? undefined : 'none' }}><PlayMark size={44} /></button>}
    </div>
  );
}

export const artistCardHeight = (s: number) => chestHeight(s) + 9 + CAPTION;
export const followers = (n: number) => `${compact(n)} ${n >= 1000 ? 'подписчиков' : form(n, 'подписчик', 'подписчика', 'подписчиков')}`;
export function RibsArtistCard({ artist: a, size: s, onOpen }: { artist: Artist; size: number; onOpen?: () => void }) {
  const [hover, on] = useHover();
  return (
    <button type="button" onClick={onOpen} disabled={!onOpen} {...on} title={onOpen ? 'Открыть на сайте' : undefined} className="block shrink-0 text-left disabled:cursor-default" style={{ width: s }}>
      <ChestFilm art={artworkSized(a.avatarUrl)} size={s} lit={hover} />
      <span className="mt-[9px] block"><Caption title={a.name} detail={followers(a.followers)} width={s} /></span>
    </button>
  );
}

export const TRACK_ROW = 46;
/** One track in a list: number, date or time, its record, title and artist, a value on the right. */
export function RibsTrackRow({ track: t, lead, leadWidth = 26, trailing, genre, playing = false, ringed = false, disc = 42, onPlay }: { track: Track; lead?: string; leadWidth?: number; trailing?: ReactNode; genre?: string | null; playing?: boolean; ringed?: boolean; disc?: number; onPlay: (t: Track) => void }) {
  const menu = useTrackMenu(t), [hover, on] = useHover(), name = [t.title || 'Без названия', t.artist, genre, lead, typeof trailing === 'string' ? trailing : null].filter(Boolean).join(', ');
  return (
    <button type="button" onClick={() => onPlay(t)} {...menu} {...on} aria-label={name} aria-current={playing ? 'true' : undefined} className="sq-row flex w-full items-center gap-4 px-2.5 text-left" style={{ height: TRACK_ROW }}>
      {lead !== undefined && <span className={`shrink-0 text-right text-[16px] whitespace-nowrap tabular-nums ${playing ? 'text-accent' : 'text-ink'}`} style={{ minWidth: leadWidth }}>{lead}</span>}
      <FilmDisc url={t.artworkUrl ?? t.artistAvatarUrl} seed={t.id} size={disc} lit={hover || playing} />
      <span className="flex min-w-0 flex-1">
        <span className="relative block min-w-0">
          {playing && ringed && <DrawnRing px={18} py={7} width={2.4} seed={21} id={ringId(t)} />}
          <span className={`relative block truncate text-[16.5px] leading-[20px] font-semibold ${playing ? 'text-accent' : 'text-ink'}`}>{t.title || 'Без названия'}</span>
          <span className="relative block truncate text-[15px] leading-[18px] text-ink-2">{t.artist}</span>
        </span>
      </span>
      {genre && <span className="max-w-[30%] shrink-0 truncate text-[16px] text-ink-3">{genre}</span>}
      {trailing !== undefined && <span className="shrink-0 text-[16px] whitespace-nowrap tabular-nums text-ink">{trailing}</span>}
    </button>
  );
}

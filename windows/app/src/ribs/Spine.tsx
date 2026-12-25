// Pieces of the living X-ray for the player bar, the card and the small window: the spine to seek along, the record, the names
// written in pencil (Mac: Design/XRay/XRayView.swift, Shell/MiniPlayer.swift).
import { useMemo, useSyncExternalStore, type CSSProperties } from 'react';
import type { PlayerLike } from '../lib/mini';
import { HAND, PLAIN, canWrite, widthOf } from './hand';
import { RIBS } from './film';
import { useHandFont } from './hand';
import { XRay } from './xray/XRay';
import { NameSwap } from '../ui/flow/NameSwap';

export function SpineSeek({ s, bars, height, className = '' }: { s: PlayerLike; bars: number[]; height: number; className?: string }) {
  const v = useSyncExternalStore(s.subscribeView, s.getView);
  return <XRay kind="strip" clock={s} track={v.track.url} bars={bars} live={v.hasTrack} ground={RIBS.rail} onSeek={(f) => s.seek(f)} className={className} style={{ height }} />;
}

export function RecordView({ s, bars, className = '', style }: { s: PlayerLike; bars: number[]; className?: string; style?: CSSProperties }) {
  const v = useSyncExternalStore(s.subscribeView, s.getView);
  return <XRay kind="record" clock={s} track={v.track.url} bars={bars} live={v.hasTrack} liked={v.track.liked} className={className} style={style} />;
}

/** The title in pencil, as large as fits on one line, and the artist under it. */
export function PencilNames({ s, size, width, center = false }: { s: PlayerLike; size: number; width: number; center?: boolean }) {
  const v = useSyncExternalStore(s.subscribeView, s.getView), ready = useHandFont();
  const title = v.hasTrack ? v.track.title || 'Без названия' : 'Ничего не играет', hand = canWrite(title), full = hand ? size : size * 0.72;
  const fit = useMemo(() => Math.min(full, Math.max(full * 0.6, (width - 3) / Math.max(0.01, widthOf(title, hand)))), [title, hand, full, width, ready]);      // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <div className={`min-w-0 transition-opacity ${v.skipping ? 'opacity-40' : ''} ${center ? 'text-center' : ''}`} style={{ maxWidth: width }}>
      <NameSwap flow={s} id={v.track.url || v.track.title}>
      <div title={title} className="overflow-hidden text-ellipsis whitespace-nowrap text-accent" style={{ fontFamily: hand ? HAND : PLAIN, fontWeight: hand ? 400 : 600, fontSize: fit, letterSpacing: '-.02em', lineHeight: `${size * 1.15}px`, padding: '0 4px', margin: '0 -4px' }}>{title}</div>
      <div className="truncate text-ink-2" style={{ fontSize: size * 0.42 + 1, lineHeight: 1.25 }}>{v.track.artist}</div>
      </NameSwap>
    </div>
  );
}

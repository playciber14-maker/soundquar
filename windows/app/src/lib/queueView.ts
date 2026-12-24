// The queue screen's arithmetic (ui/QueuePanel.tsx), kept apart so it can be tested: the rows it shows, which of them are
// drawn (a list of thousands draws only the ones in sight), and where a dragged row lands.
import type { Track } from './models';
import type { QueueEntry } from './native/queue';
import type { QueueSnapshot } from './native/playback';

export type QueueItem =
  | { kind: 'entry'; entry: QueueEntry<Track>; index: number }    // index: place among the waiting tracks
  | { kind: 'divider' };                                           // "similar tracks after the list" before the first of them

/** The rows after the current track: the waiting tracks, with a divider before the first similar one. */
export function queueItems(q: Pick<QueueSnapshot, 'upcoming'>): QueueItem[] {
  const out: QueueItem[] = [];
  let divided = false;
  q.upcoming.forEach((entry, index) => {
    if (!divided && entry.source === 'related') { divided = true; out.push({ kind: 'divider' }); }
    out.push({ kind: 'entry', entry, index });
  });
  return out;
}

/** Which rows to draw: the ones in sight and `overscan` more on each side. `end` is not included. */
export function visibleRange(scrollTop: number, viewHeight: number, rowHeight: number, count: number, overscan = 6): { start: number; end: number } {
  if (count <= 0 || !(rowHeight > 0)) return { start: 0, end: 0 };
  const first = Math.floor(Math.max(0, scrollTop) / rowHeight);
  const shown = Math.ceil(Math.max(0, viewHeight) / rowHeight) + 1;
  return { start: Math.max(0, Math.min(count, first - overscan)), end: Math.max(0, Math.min(count, first + shown + overscan)) };
}

/**
 * Where the dragged waiting track lands: its new place among the waiting tracks (as PlayQueue.move takes it), from the pointer's
 * height `y` inside the list (scrolling included). It goes after every other row whose middle is above the pointer.
 */
export function dropTarget(items: QueueItem[], fromItem: number, y: number, rowHeight: number): number {
  const n = items.length;
  const k = Math.max(0, Math.min(n, Math.ceil(y / rowHeight - 0.5)));      // rows whose middle is above y
  const divider = items.findIndex((x) => x.kind === 'divider');
  let entries = k - (divider >= 0 && divider < k ? 1 : 0);
  if (fromItem < k) entries -= 1;
  const total = items.length - (divider >= 0 ? 1 : 0) - 1;                // the waiting tracks other than the dragged one
  return Math.max(0, Math.min(total, entries));
}

/** "Далее: 3 трека". */
export function upcomingLabel(n: number): string {
  const a = n % 10, b = n % 100;
  const word = a === 1 && b !== 11 ? 'трек' : a >= 2 && a <= 4 && (b < 10 || b >= 20) ? 'трека' : 'треков';
  return `Далее: ${n} ${word}`;
}

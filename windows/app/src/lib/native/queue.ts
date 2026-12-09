// The queue of the app's own player: the tracks of the list the user pressed Play in, the place in it and the shuffle.
// Pure logic (a port of the Mac PlayQueue). The site used to decide what comes next; now the app does.
export interface Queued { id: number }
export type Back<T> = { kind: 'restart' } | { kind: 'track'; track: T } | { kind: 'none' };

export class PlayQueue<T extends Queued> {
  private tracks: T[] = [];
  private order: number[] = [];           // positions in `tracks`, in playing order
  private cursor = 0;
  shuffle = false;
  constructor(private random: () => number = Math.random) {}

  get isEmpty() { return this.tracks.length === 0; }
  get current(): T | null { return this.order[this.cursor] !== undefined ? this.tracks[this.order[this.cursor]] : null; }
  get hasNext() { return this.cursor + 1 < this.order.length; }
  get upcoming(): T[] { return this.order.slice(this.cursor + 1).map((i) => this.tracks[i]); }

  private mix(a: number[]): number[] {
    const r = [...a];
    for (let i = r.length - 1; i > 0; i--) { const j = Math.floor(this.random() * (i + 1)); [r[i], r[j]] = [r[j], r[i]]; }
    return r;
  }

  /** Starts a list at the track with id `start` (the first one when it is not in the list). A track listed twice plays once. */
  set(list: T[], start?: number, shuffle?: boolean) {
    const seen = new Set<number>();
    this.tracks = list.filter((t) => !seen.has(t.id) && !!seen.add(t.id));
    if (shuffle !== undefined) this.shuffle = shuffle;
    const found = start === undefined ? -1 : this.tracks.findIndex((t) => t.id === start);
    const first = found >= 0 ? found : 0;
    const idx = this.tracks.map((_, i) => i);
    if (this.shuffle) {
      this.order = this.tracks.length ? [first, ...this.mix(idx.filter((i) => i !== first))] : [];
      this.cursor = 0;
    } else {
      this.order = idx;
      this.cursor = first;
    }
  }

  /** More tracks for the end of the queue; those already in it are dropped. Returns how many were added. */
  append(list: T[]): number {
    const seen = new Set(this.tracks.map((t) => t.id));
    const fresh = list.filter((t) => !seen.has(t.id) && !!seen.add(t.id));
    if (fresh.length === 0) return 0;
    const base = this.tracks.length;
    this.tracks = [...this.tracks, ...fresh];
    let added = fresh.map((_, i) => base + i);
    if (this.shuffle) added = this.mix(added);
    this.order = [...this.order, ...added];
    return fresh.length;
  }

  next(): T | null {
    if (!this.hasNext) return null;
    this.cursor++;
    return this.current;
  }

  /** A track that has played for more than 3 seconds starts over; otherwise the one before it. */
  previous(position: number): Back<T> {
    if (position > 3) return { kind: 'restart' };
    if (this.cursor === 0) return this.current ? { kind: 'restart' } : { kind: 'none' };
    this.cursor--;
    const t = this.current;
    return t ? { kind: 'track', track: t } : { kind: 'none' };
  }

  /** Shuffle on or off without changing the current track. */
  setShuffle(on: boolean) {
    if (on === this.shuffle) return;
    this.shuffle = on;
    if (this.order[this.cursor] === undefined) return;
    if (on) {
      this.order = [...this.order.slice(0, this.cursor + 1), ...this.mix(this.order.slice(this.cursor + 1))];
    } else {
      const place = this.order[this.cursor];
      this.order = this.tracks.map((_, i) => i);
      this.cursor = place;
    }
  }
}

/** The list a track was pressed in: the first of `lists` that holds it, else just the track itself. */
export function listWith<T extends Queued>(track: T, ...lists: (readonly T[] | undefined)[]): T[] {
  for (const l of lists) if (l && l.some((x) => x.id === track.id)) return [...l];
  return [track];
}

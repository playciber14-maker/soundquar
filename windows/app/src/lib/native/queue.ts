// The queue of the app's own player: the list the user pressed Play in, what was put in by hand ("Play next", "Add to
// queue"), the similar tracks after the list, the place in it, shuffle and repeat. Pure logic (a port of the Mac PlayQueue,
// 0.9.1): no player inside, so it can be tested.
//
// Repeat of the list plays the round again as the queue shows it: the list tracks of this round (not the ones put in by
// hand, not the similar tracks, not the ones taken out), in the same order, or mixed anew with shuffle on.
export interface Queued { id: number }
export type Back<T> = { kind: 'restart' } | { kind: 'track'; track: T } | { kind: 'none' };
/** What follows when a track ends by itself: another track, the same one again (repeat; no new play report), nothing. */
export type Advance<T> = { kind: 'track'; track: T } | { kind: 'again' } | { kind: 'none' };

/** Repeat in the player bar (0.9.1): off, the whole list, one track. Kept between launches. */
export type RepeatMode = 'off' | 'all' | 'one';
export const REPEAT_MODES: readonly RepeatMode[] = ['off', 'all', 'one'];
/** What is stored ('off', 'all', 'one'); nothing or nonsense is off. */
export const storedRepeat = (v: unknown): RepeatMode => ((REPEAT_MODES as readonly unknown[]).includes(v) ? v as RepeatMode : 'off');
/** The button goes off → list → track → off. */
export const followingRepeat = (m: RepeatMode): RepeatMode => (m === 'off' ? 'all' : m === 'all' ? 'one' : 'off');

/** One place in the queue. The same track can stand in it twice (played, and again later), so every place has its own key:
 *  the queue screen and dragging go by it. */
export interface QueueEntry<T> {
  key: number;
  track: T;
  /** list: from the list Play was pressed in (or more of it); related: similar tracks after it; other: put in by hand, plays once. */
  source: 'list' | 'related' | 'other';
  /** Put here by the user ("Play next" / "Add to queue"). */
  queued: boolean;
}

/** How many played places are kept before the current round (for Previous). */
export const HISTORY_LIMIT = 500;

export class PlayQueue<T extends Queued> {
  private known = new Set<number>();          // every list or similar track the queue has had (more of the list never brings one twice)
  private list: T[] = [];                     // the list in its own order (shuffle off goes back to it)
  private places: QueueEntry<T>[] = [];       // played places, the current one, the ones to come
  private cursor = 0;
  private lapStart = 0;                       // where the current round of the list starts in `places`
  // List tracks of this round that stand before `lapStart` without a place of their own: shuffle was switched off in the
  // middle, so what comes before the current track in the list belongs to the round too.
  private lapHead: T[] = [];
  private serial = 0;
  private removed = new Set<number>();        // list tracks the user took out (neither shuffle off nor the next round brings them back)
  private lapCache: { version: number; lap: T[] } | null = null;
  private version = 0;
  /** "Clear next": the rest of a list that is still loading is not added any more. */
  closed = false;
  shuffle = false;
  repeatMode: RepeatMode = 'off';
  constructor(private random: () => number = Math.random) {}

  get isEmpty() { return this.places.length === 0; }
  get entries(): readonly QueueEntry<T>[] { return this.places; }
  get currentEntry(): QueueEntry<T> | null { return this.places[this.cursor] ?? null; }
  get current(): T | null { return this.currentEntry?.track ?? null; }
  get hasNext() { return this.cursor + 1 < this.places.length; }
  /** The places after the current one, in playing order. */
  get upcomingEntries(): QueueEntry<T>[] { return this.currentEntry ? this.places.slice(this.cursor + 1) : []; }
  get upcoming(): T[] { return this.upcomingEntries.map((e) => e.track); }
  /** Changes with every edit or move of the queue (the queue screen is redrawn only then). */
  get stamp() { return this.version; }

  private changed() { this.version++; }

  private mix<X>(a: X[]): X[] {
    const r = [...a];
    for (let i = r.length - 1; i > 0; i--) { const j = Math.floor(this.random() * (i + 1)); [r[i], r[j]] = [r[j], r[i]]; }
    return r;
  }

  private make(list: T[], source: QueueEntry<T>['source']): QueueEntry<T>[] {
    return list.map((track) => ({ key: ++this.serial, track, source, queued: false }));
  }

  /** Starts a list at the track with id `start` (the first one when it is not in the list). A track listed twice plays once.
   *  Repeat stays as it is. */
  set(list: T[], start?: number, shuffle?: boolean) {
    const seen = new Set<number>();
    this.list = list.filter((t) => !seen.has(t.id) && !!seen.add(t.id));
    this.known = seen;
    this.removed = new Set();
    this.closed = false;
    this.lapStart = 0;
    this.lapHead = [];
    if (shuffle !== undefined) this.shuffle = shuffle;
    const found = start === undefined ? -1 : this.list.findIndex((t) => t.id === start);
    const first = found >= 0 ? found : 0;
    if (this.shuffle && this.list.length > 0) {
      this.places = this.make([this.list[first], ...this.mix(this.list.filter((_, i) => i !== first))], 'list');
      this.cursor = 0;
    } else {
      this.places = this.make(this.list, 'list');
      this.cursor = this.list.length ? first : 0;
    }
    this.changed();
  }

  /** More of the same list for the end of it (before similar tracks that may already wait). Tracks the queue already had are
   *  dropped, so nothing plays twice; with shuffle on the new ones are mixed among themselves. After "Clear next" nothing is
   *  added. Returns how many were added. */
  append(list: T[]): number { return this.add(list, 'list'); }

  /** Similar tracks after the end of the list ("continue after the list"). */
  appendRelated(list: T[]): number { return this.add(list, 'related'); }

  private add(more: T[], source: 'list' | 'related'): number {
    if (source === 'list' && this.closed) return 0;
    const fresh = more.filter((t) => !this.known.has(t.id) && !!this.known.add(t.id));
    if (fresh.length === 0) return 0;
    if (source === 'list') { this.list = [...this.list, ...fresh]; this.keepRound(); }
    const added = this.make(this.shuffle ? this.mix(fresh) : fresh, source);
    let at = this.places.length;
    if (source === 'list') {
      for (let i = this.cursor + 1; i < this.places.length; i++) if (this.places[i].source === 'related') { at = i; break; }
    }
    this.places.splice(at, 0, ...added);
    this.changed();
    return fresh.length;
  }

  setRepeat(m: RepeatMode) { this.repeatMode = m; this.changed(); }

  /** Next pressed by the user: the next place; at the end, with repeat of the list, the list again. Null at the end of the
   *  queue (the current track stays). Repeat of one track does not hold the user back. */
  next(): T | null {
    if (this.hasNext) { this.cursor++; this.trimHistory(); this.changed(); return this.current; }
    if (this.repeatMode !== 'all' || !this.wrap()) return null;
    return this.current;
  }

  /** What Next would play (nothing moves). */
  peekNext(): T | null {
    if (this.hasNext) return this.places[this.cursor + 1].track;
    if (this.repeatMode !== 'all' || !this.current) return null;
    return this.lap()[0] ?? null;
  }

  /** The current track ended by itself. */
  advance(): Advance<T> {
    const was = this.current;
    if (!was) return { kind: 'none' };
    if (this.repeatMode === 'one') return { kind: 'again' };
    if (this.hasNext) { this.cursor++; this.trimHistory(); this.changed(); return { kind: 'track', track: this.current! }; }
    if (this.repeatMode !== 'all' || !this.wrap()) return { kind: 'none' };
    const n = this.current!;
    return n.id === was.id ? { kind: 'again' } : { kind: 'track', track: n };       // a round of one track: the same track again
  }

  /** What `advance` would bring (nothing moves): the crossfade and the address got in advance go by it. */
  peekAdvance(): T | null {
    const was = this.current;
    if (!was) return null;
    if (this.repeatMode === 'one') return was;
    return this.peekNext();
  }

  /** The tracks of the next round: the list tracks of this round, each once, in the order they stand; mixed with shuffle on
   *  (and then not starting with the track that just played). Worked out once per state, so a peek and the wrap agree. */
  private lap(): T[] {
    if (this.lapCache?.version === this.version) return this.lapCache.lap;
    const seen = new Set<number>();
    let lap: T[] = [];
    for (const t of this.lapHead) if (!this.removed.has(t.id) && !seen.has(t.id)) { seen.add(t.id); lap.push(t); }
    for (let i = Math.min(this.lapStart, this.places.length); i < this.places.length; i++) {
      const e = this.places[i];
      if (e.source === 'list' && !seen.has(e.track.id)) { seen.add(e.track.id); lap.push(e.track); }
    }
    if (this.shuffle && lap.length > 1) {
      lap = this.mix(lap);
      if (lap[0].id === this.current?.id) lap.push(lap.shift()!);
    }
    this.lapCache = { version: this.version, lap };
    return lap;
  }

  /** Repeat of the list: the round starts again after the current place. */
  private wrap(): boolean {
    const lap = this.lap();
    if (lap.length === 0) return false;
    this.places = this.places.slice(0, this.cursor + 1);
    this.lapStart = this.places.length;
    this.places.push(...this.make(lap, 'list'));
    this.cursor = this.lapStart;
    this.lapHead = [];
    this.trimHistory();
    this.changed();
    return true;
  }

  /** Before an edit: the user went back past the start of the round, so the round now starts at the current place (an edit
   *  moves the places after it, and a round starting at a stale place would lose a track). */
  private keepRound() { this.lapStart = Math.min(this.lapStart, this.cursor); }

  /** Played places before the current round beyond HISTORY_LIMIT are let go. */
  private trimHistory() {
    const cut = Math.min(this.lapStart, this.cursor) - HISTORY_LIMIT;
    if (cut <= 0) return;
    this.places.splice(0, cut);
    this.cursor -= cut;
    this.lapStart -= cut;
  }

  /** A track that has played for more than 3 seconds starts over; otherwise the one before it. */
  previous(position: number): Back<T> {
    if (position > 3) return { kind: 'restart' };
    if (this.cursor === 0) return this.current ? { kind: 'restart' } : { kind: 'none' };
    this.cursor--;
    this.changed();
    const t = this.current;
    return t ? { kind: 'track', track: t } : { kind: 'none' };
  }

  /** Shuffle on or off without changing the current track. What the user put in stays first. On: what already played stays
   *  behind, the rest is mixed. Off: back to the list's own order after the current track. */
  setShuffle(on: boolean) {
    if (on === this.shuffle) return;
    this.shuffle = on;
    this.changed();
    if (!this.currentEntry) return;
    this.keepRound();
    const up = this.upcomingEntries;
    const queuedFirst = up.filter((e) => e.queued);
    let rest: QueueEntry<T>[];
    if (on) {
      rest = this.mix(up.filter((e) => !e.queued));
    } else {
      let lastListed: QueueEntry<T> | undefined;
      for (let i = this.cursor; i >= 0; i--) if (this.places[i].source === 'list') { lastListed = this.places[i]; break; }
      const place = lastListed ? this.list.findIndex((t) => t.id === lastListed!.track.id) : -1;
      const waiting = new Set(queuedFirst.map((e) => e.track.id));
      const after = this.list.slice(place + 1).filter((t) => !this.removed.has(t.id) && !waiting.has(t.id));
      rest = [...this.make(after, 'list'), ...up.filter((e) => !e.queued && e.source === 'related')];
      // the round is the list in its own order again: up to here without places, the rest waits
      this.lapHead = this.list.slice(0, place + 1).filter((t) => !this.removed.has(t.id) && !waiting.has(t.id));
      this.lapStart = this.cursor + 1;
    }
    this.places = [...this.places.slice(0, this.cursor + 1), ...queuedFirst, ...rest];
  }

  // ---- editing (the queue screen, "Play next", "Add to queue") ----------------------------------------

  /** A click on a place in the queue screen: it becomes current (the ones jumped over count as played). */
  jumpToEntry(key: number): T | null {
    const i = this.places.findIndex((e) => e.key === key);
    if (i < 0) return null;
    this.cursor = i;
    this.trimHistory();
    this.changed();
    return this.current;
  }

  /** "Play next" (`next`: right after the current track) or "Add to queue" (after what the user already put in, before the
   *  rest of the list). The same track waiting further on is moved here, so it does not play twice. False with nothing playing. */
  insert(t: T, next: boolean): boolean {
    if (!this.currentEntry) return false;
    this.keepRound();
    const up = this.upcomingEntries;
    const found = up.find((e) => e.track.id === t.id);
    const rest = up.filter((e) => e.track.id !== t.id);
    const e: QueueEntry<T> = { ...(found ?? this.make([t], 'other')[0]), queued: true };
    let at = 0;
    if (!next) while (at < rest.length && rest[at].queued) at++;
    rest.splice(at, 0, e);
    this.places = [...this.places.slice(0, this.cursor + 1), ...rest];
    this.changed();
    return true;
  }

  /** Takes a waiting place out of the queue (the current and the played ones stay). */
  remove(key: number): boolean {
    const i = this.places.findIndex((e) => e.key === key);
    if (i <= this.cursor) return false;
    this.keepRound();
    const [e] = this.places.splice(i, 1);
    if (e.source === 'list') this.removed.add(e.track.id);
    this.changed();
    return true;
  }

  /** Dragging in the queue screen: the waiting place `from` goes to `to` (both count the waiting places; `to` is where it
   *  stands afterwards). */
  move(from: number, to: number): boolean {
    if (!this.currentEntry || !Number.isInteger(from) || !Number.isInteger(to)) return false;
    const up = this.upcomingEntries;
    if (from < 0 || from >= up.length) return false;
    this.keepRound();
    const [e] = up.splice(from, 1);
    up.splice(Math.min(Math.max(0, to), up.length), 0, e);
    this.places = [...this.places.slice(0, this.cursor + 1), ...up];
    this.changed();
    return true;
  }

  /** "Clear next": nothing waits after the current track; the rest of a list still loading is not added. */
  clearUpcoming() {
    if (!this.currentEntry) return;
    this.keepRound();
    for (const e of this.upcomingEntries) if (e.source === 'list') this.removed.add(e.track.id);
    this.places = this.places.slice(0, this.cursor + 1);
    this.closed = true;
    this.changed();
  }
}

/** What the queue screen says comes after the last waiting track. */
export type QueueTail = 'repeatOne' | 'repeatAll' | 'related' | 'silence';
export function queueTail(repeat: RepeatMode, continues: boolean): QueueTail {
  return repeat === 'one' ? 'repeatOne' : repeat === 'all' ? 'repeatAll' : continues ? 'related' : 'silence';
}
export const QUEUE_TAIL_TEXT: Record<QueueTail, string> = {
  repeatOne: 'Повтор трека: текущий трек будет играть снова',
  repeatAll: 'Повтор списка: дальше список сначала',
  related: 'Потом похожие треки',
  silence: 'Потом тишина',
};

/** The list a track was pressed in: the first of `lists` that holds it, else just the track itself. */
export function listWith<T extends Queued>(track: T, ...lists: (readonly T[] | undefined)[]): T[] {
  for (const l of lists) if (l && l.some((x) => x.id === track.id)) return [...l];
  return [track];
}

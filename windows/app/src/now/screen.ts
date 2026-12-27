// The big "Сейчас играет" screen: opens with a click on the cover in the player bar, only in the plain looks (Mac:
// NowPlaying/NowScreen.swift). This is what it knows and does; the picture is TapeView, the buttons are NowView.
import type { LyricLine, LyricsModel, LyricsState } from '../lib/lyrics';
import { isPiece, type Track } from '../lib/models';
import type { QueueSnapshot } from '../lib/native/playback';
import { displayPosition } from '../lib/player';
import type { ClockState, PlayerView } from '../lib/store';
import { css } from './colour';
import { NowSong, type Paper } from './song';
import { CLOSE, OPEN, type TapeHooks, type TapeView } from './tapeview';

export type Phase = 'closed' | 'opening' | 'open' | 'closing';
export type Tab = 'words' | 'queue';
/** What is to the right of the cover. */
export type Side = 'sound' | 'words' | 'question' | 'loose' | 'queue';
export interface NowState {
  phase: Phase; tab: Tab; side: Side;
  /** The pages under the screen are not drawn. */
  covered: boolean;
  /** The small cover of the player bar has left its place. */
  coverAway: boolean;
  lyrics: LyricsState;
  /** The button "Текст" does something. */
  hasWords: boolean;
  /** The colour of the cover, and what is written on it (CSS colours). */
  accent: string; on: string;
  duration: number;
  /** SoundCloud plays only a piece of this track. */
  piece: boolean;
}
/** What the screen needs of the player. */
export interface NowPlayer {
  getView(): PlayerView; getClock(): ClockState; getQueue(): QueueSnapshot;
  subscribeClock(f: () => void): () => void; subscribeQueue(f: () => void): () => void;
  seek(fraction: number): void; togglePlay(): void; closeQueue(): void;
}

export class NowScreen {
  private state: NowState;
  private subs = new Set<() => void>(); private secondSubs = new Set<() => void>();
  private paper: Paper | null = null;
  private song: NowSong | null = null; private offSong: () => void = () => undefined;
  private entry: { key: number; track: Track } | null = null;
  private ahead = new Set<number>(); private newest = 0; private dir = 1;
  private tape: TapeView | null = null;
  private turn = 0; private second_ = 0;
  private offs: (() => void)[];
  /** The cover in the player bar, set by the bar itself. */
  barCover: HTMLElement | null = null;
  /** Something lies over the screen and has the keys (the mini card, a menu, a new playlist). */
  blocked: () => boolean = () => false;
  /** The equalizer is open over the screen. */
  over: () => boolean = () => false;
  /** Everything changes at once ("Выкл.", less motion, or nobody sees the window). */
  still = false;
  /** Another track: 1 from below, -1 from above, 0 at once (checks). */
  changed: ((dir: number) => void) | null = null;

  constructor(private player: NowPlayer, readonly lyrics: LyricsModel, private samplesFor: (t: Track) => Promise<number[]>) {
    this.state = { phase: 'closed', tab: 'words', side: 'sound', covered: false, coverAway: false, lyrics: lyrics.getState(), hasWords: false, accent: '', on: '', duration: 0, piece: false };
    this.offs = [
      player.subscribeClock(() => this.take()),
      player.subscribeQueue(() => { this.queue(); this.take(); }),
      lyrics.subscribe(() => { if (this.starting) return; this.sides(); this.tape?.wordsChanged(); }),
    ];
    this.queue();
  }
  dispose() { this.offs.forEach((f) => f()); if (this.state.phase !== 'closed') this.finish(); }

  getState = () => this.state;
  subscribe = (f: () => void) => { this.subs.add(f); return () => { this.subs.delete(f); }; };
  /** The second in the numbers under the cover, apart from the rest: only they are drawn anew. */
  getSecond = () => this.second_;
  subscribeSecond = (f: () => void) => { this.secondSubs.add(f); return () => { this.secondSubs.delete(f); }; };
  private set(p: Partial<NowState>) {
    const next = { ...this.state, ...p };
    if ((Object.keys(p) as (keyof NowState)[]).every((k) => next[k] === this.state[k])) return;
    this.state = next;
    this.subs.forEach((f) => f());
  }

  get isShown() { return this.state.phase === 'open' || this.state.phase === 'opening'; }
  /** There is a track, and the look has the screen. */
  get available() { return !!this.paper && !!this.entry && this.player.getView().hasTrack; }

  // ---- the player -----------------------------------------------------------------------------------------------------
  private reported() { const c = this.player.getClock(); return { position: displayPosition(c.position, c.at, Date.now(), c.playing, c.duration), playing: c.playing }; }
  /** The queue tells which way another track comes from: one that was waiting comes from below. */
  private queue() {
    const q = this.player.getQueue(), e = q.current, before = this.entry;
    if (e && e.key !== before?.key) {
      this.newest = Math.max(this.newest, before?.key ?? 0);
      this.dir = !before || this.ahead.has(e.key) || e.key > this.newest ? 1 : -1;
    }
    this.entry = e ? { key: e.key, track: e.track } : null;
    this.ahead = new Set(q.upcoming.map((x) => x.key));
    this.newest = Math.max(this.newest, q.upcoming[q.upcoming.length - 1]?.key ?? 0);
  }
  private mine = false;
  private take() {
    if (this.state.phase === 'closed') return;
    const v = this.player.getView(), c = this.player.getClock(), e = this.entry;
    if (!v.hasTrack) { this.finish(); return; }
    // the queue and the state tell of a new track one after the other: until they agree nothing is shown
    if (!e || (e.track.permalinkUrl && v.track.url && e.track.permalinkUrl !== v.track.url)) return;
    if (this.song?.key === e.key) {
      if (c.duration > 0 && c.duration !== this.song.duration) { this.song.duration = c.duration; this.set({ duration: c.duration }); }
      const r = this.reported();
      if (!this.mine) this.tape?.report(r.position, r.playing);                       // our own seek is on the tape already
      return;
    }
    this.start(this.song ? this.dir : 0);
  }

  /** Another track is on its way to the tape: the words on it belong to the old one, and leave with it. */
  private starting = false;
  private start(dir: number) {
    const e = this.entry, paper = this.paper;
    if (!e || !paper) return;
    const t = e.track, told = this.player.getClock().duration;
    this.dropNudge();
    this.song?.stop(); this.offSong();
    const n = new NowSong(e.key, t, told > 0 ? told : t.durationMs / 1000);
    this.song = n;
    const small = dir === 0 ? this.barCover?.querySelector('img') : null;
    if (small && small.complete && small.naturalWidth > 0) n.quick = small;
    this.offSong = n.subscribe(() => { if (n.look || n.failed) this.colours(); });
    this.set({ duration: n.duration, piece: isPiece(t) });
    if (dir === 0) this.colours();
    this.changed?.(dir);
    n.load(paper, () => this.samplesFor(t));
    this.starting = true;
    this.lyrics.show({ id: t.id, title: t.title, user: t.artist, credit: t.credit ?? null, duration: (t.fullMs ?? t.durationMs) / 1000, piece: isPiece(t) });
    this.starting = false;
    this.tape?.show(n, dir);
    this.sides();
  }
  private colours() {
    const p = this.paper, l = this.song?.look;
    if (p) this.set({ accent: css(l?.accent ?? p.ink), on: css(l?.on ?? p.onAccent) });
  }

  private sides() {
    const s = this.lyrics.getState(), side: Side = this.state.tab === 'queue' ? 'queue' : s.kind === 'undecided' ? 'question' : s.kind === 'ready' ? (s.lyrics.kind === 'timed' ? 'words' : 'loose') : 'sound';
    this.set({ lyrics: s, side, hasWords: s.kind === 'undecided' || s.kind === 'ready' || s.kind === 'off' });
    if (this.tape) { this.tape.showsWords = side === 'words'; this.tape.aside = side !== 'words' && side !== 'sound'; }
  }
  setTab(tab: Tab) { if (tab !== this.state.tab) { this.set({ tab }); this.sides(); } }
  /** The button "Текст". Turned off in Settings, it asks again. */
  openWords() { this.setTab('words'); if (this.lyrics.getState().kind === 'off') this.lyrics.ask(); }

  // ---- opening and closing ---------------------------------------------------------------------------------------------
  toggle() { if (this.isShown) this.close(); else this.open(); }
  open() {
    if (this.state.phase !== 'closed' || !this.available) return;
    this.turn++;
    this.player.closeQueue();
    this.second_ = Math.floor(this.reported().position);
    this.set({ phase: 'opening' });
    this.start(0);
    if (typeof window !== 'undefined') window.addEventListener('keydown', this.key, true);
  }
  hooks: TapeHooks = {
    second: (s) => { this.second_ = s; this.secondSubs.forEach((f) => f()); },
    seek: (t) => this.seekNow(t),
    sung: () => undefined,
    words: (song): LyricLine[] | null => { const s = this.lyrics.getState(); return song === this.song && s.kind === 'ready' && s.lyrics.kind === 'timed' ? s.lyrics.lines : null; },
  };
  tapeReported = () => this.reported();
  /** The view is on the page and has its size: the small cover may start to grow. */
  mounted(v: TapeView) {
    this.tape = v;
    if (this.song) v.show(this.song, 0);
    this.sides();
    if (this.state.phase !== 'opening') return;
    if (this.still) { this.set({ phase: 'open', covered: true }); return; }
    v.open(this.place());
    this.set({ coverAway: true });
    this.later(OPEN + 0.03, () => { if (this.state.phase === 'opening') this.set({ phase: 'open', covered: true }); });
  }
  unmounted(v: TapeView) { if (this.tape === v) this.tape = null; }
  /** Where the small cover is, in the view of the tape. */
  private place(): DOMRect | null {
    const b = this.barCover, v = this.tape;
    if (!b?.isConnected || !v) return null;
    const a = b.getBoundingClientRect(), o = v.el.getBoundingClientRect();
    return a.width > 0 ? new DOMRect(a.x - o.x, a.y - o.y, a.width, a.height) : null;
  }
  /** Does something later, unless the screen was opened or closed meanwhile. */
  private later(seconds: number, f: () => void) { const mine = this.turn; setTimeout(() => { if (this.turn === mine) f(); }, seconds * 1000); }

  close() {
    if (!this.isShown) return;
    this.flushSeek();
    this.turn++;
    if (typeof window !== 'undefined') window.removeEventListener('keydown', this.key, true);
    this.set({ phase: 'closing', covered: false });                                    // what is under it is back before anything moves
    this.later(0.03, () => {
      const to = this.still || this.blocked() ? null : this.place();
      this.tape?.close(to);
      this.later(to ? CLOSE + 0.02 : 0.18, () => this.finish());
    });
  }
  /** Nothing plays any more, or the look has no such screen: gone at once. */
  finish() {
    this.turn++;
    if (typeof window !== 'undefined') window.removeEventListener('keydown', this.key, true);
    this.dropNudge();
    this.song?.stop(); this.song = null; this.offSong();
    this.lyrics.show(null);
    this.set({ phase: 'closed', tab: 'words', covered: false, coverAway: false });
  }
  /** Another look: other colours, or (null) no screen at all. */
  setPaper(p: Paper | null) {
    const was = this.paper;
    this.paper = p;
    if (this.state.phase === 'closed' || was === p) return;
    if (!p) { this.finish(); return; }
    this.tape?.setPaper(p); this.start(0);
  }

  // ---- seeking ----------------------------------------------------------------------------------------------------------
  private wanted: number | null = null; private timer: ReturnType<typeof setTimeout> | undefined;
  private seekNow(t: number) {
    const d = this.song?.duration ?? 0;
    if (d <= 0) return;
    this.mine = true;
    try { this.player.seek(t / d); } finally { this.mine = false; }
  }
  /** ← and →: the tape goes at once, the player when the key is let go. */
  nudge(by: number) {
    const s = this.song, v = this.tape;
    if (!s || !v || s.duration <= 0) return;
    const t = Math.min(Math.max(0, s.duration - 0.2), Math.max(0, (this.wanted ?? this.reported().position) + by));
    this.wanted = t;
    v.go(t);
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.flushSeek(), 160);
  }
  private flushSeek() { const t = this.wanted; this.dropNudge(); if (t !== null) { this.tape?.go(t); this.seekNow(t); } }
  private dropNudge() { clearTimeout(this.timer); this.wanted = null; }

  // ---- keys ---------------------------------------------------------------------------------------------------------------
  /** Before the page's own handlers (capture). What lies over the screen goes first. */
  private key = (e: KeyboardEvent) => {
    if (e.ctrlKey || e.altKey || e.metaKey || e.defaultPrevented || !this.isShown || this.blocked()) return;
    if (this.over() && e.key !== ' ') return;                                           // the equalizer lies over the screen: Esc and the arrows are its own
    const el = e.target instanceof HTMLElement ? e.target : null, tag = el?.tagName ?? '';
    if (e.key === 'Escape') this.close();
    else if (tag === 'INPUT' || tag === 'TEXTAREA' || el?.isContentEditable) return;     // the volume has its own arrows
    else if (e.key === ' ') { if (tag === 'BUTTON') return; if (!e.repeat) this.player.togglePlay(); }
    else if (e.key === 'ArrowLeft') this.nudge(-5);
    else if (e.key === 'ArrowRight') this.nudge(5);
    else return;
    e.preventDefault(); e.stopImmediatePropagation();
  };
}

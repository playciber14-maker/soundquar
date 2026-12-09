// The app's own player, the part that knows about tracks: the queue, which stream to take, what to do when it breaks.
// It drives the Rust engine (one stream at a time) and reports a `SiteState`, so the player bar, the media panel, Discord
// and the live background work unchanged. A port of the Mac NativePlayback/NativePlayer (stages M3, M5, N5).
import { ApiError, type ApiClient } from '../api';
import type { Track } from '../models';
import type { SiteState } from '../player';
import type { EngineEvent, EnginePort } from './engine';
import { PlayQueue } from './queue';
import { errorCode, type Backends, type NativeLog } from './backends';
import { StreamError, resolveStream } from './stream';

/** Pauses before the 1st..4th try to get a stream address and start it (the Mac ladder), and the other numbers of the Mac player. */
export const LADDER_MS = [0, 300, 800, 2000];
export const START_TIMEOUT_MS = 30_000;       // chosen, but not playing after this long: the try failed
export const STALL_TIMEOUT_MS = 30_000;       // buffering this long: loaded again from where it stood
export const STALE_AFTER_MS = 600_000;        // after a pause this long the signed address may have expired
export const MAX_RECOVERIES = 3;              // reloads of a broken stream in a row
const RECOVERY_RESET_S = 10;                  // a stream that played this long after a reload counts as healthy again
export const AHEAD_TTL_MS = 300_000;          // how long the address of the next track, got in advance, is trusted

export interface PlaybackDeps {
  api: Pick<ApiClient, 'json'>;
  engine: EnginePort;
  /** Messages for the player store (a SiteState, or {playResult}). */
  emit(m: unknown): void;
  /** Hands a track to the site's player (the address of its page). */
  fallback(permalink: string): void;
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  random?: () => number;
  /** Account features: likes, play report, more tracks after the queue. Without them the heart is hidden and the queue just ends. */
  account?: Backends;
  /** The log file: how long a start took, why a try failed, why a track went to the site. */
  log?: NativeLog;
}

/** Errors for which asking again cannot help: the track is closed, a preview, in another format, or there is no sound device. */
export function isHopeless(e: unknown): boolean {
  if (e instanceof StreamError) return true;
  if (e instanceof ApiError) return ['http_403', 'http_404', 'http_451', 'path_not_allowed', 'host_not_allowed', 'bad_json'].includes(e.code);
  return true;                                  // the engine refused (no sound device, bad address)
}

export class NativePlayback {
  private queue: PlayQueue<Track>;
  private active = false;
  private gen = 0;
  private track: Track | null = null;
  private status: EngineEvent['status'] = 'idle';
  private position = 0;
  private duration = 0;
  private wantPlaying = false;
  private fresh = false;                        // the engine has reported the stream we loaded (not an old one)
  private recoveries = 0;
  private ahead: { id: number; at: number; url: string | null } | null = null;   // the next track's address
  private usedAhead = false;                    // the stream now loading came from `ahead`
  private timing: { from: number; address: number; attempt: number } | null = null;   // the start that is being measured
  private recoveryBase = 0;
  private pausedAt: number | null = null;
  private reportStart = false;
  private reported: number | null = null;       // the track the play report was sent for
  private moreGen = 0;                          // what the person did last: a late answer for "more tracks" is dropped
  private moreLoading = false;
  private liked = false;
  private likeBusy: number | null = null;
  private startTimer: ReturnType<typeof setTimeout> | undefined;
  private stallTimer: ReturnType<typeof setTimeout> | undefined;
  private volume = 0.6;
  private off: () => void;
  private now: () => number;
  private sleep: (ms: number) => Promise<void>;

  constructor(private d: PlaybackDeps) {
    this.queue = new PlayQueue<Track>(d.random);
    this.now = d.now ?? (() => Date.now());
    this.sleep = d.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms)));
    this.off = d.engine.onEvent((e) => this.onEngine(e));
  }

  dispose() { this.off(); this.clearTimers(); }
  get isActive() { return this.active; }

  // ---- from the app -----------------------------------------------------------------------------
  /** Starts a list at `startId`. */
  playTracks(list: Track[], startId: number, shuffle = false) {
    this.cancelMore();
    this.queue.set(list, startId, shuffle);
    const t = this.queue.current;
    if (!t) return;
    this.active = true;
    this.recoveries = 0;
    this.reportStart = true;
    this.begin(t, 0, true);
  }

  command(name: string) {
    if (!this.active) return;
    switch (name) {
      case 'play': this.play(); break;
      case 'pause': this.pause(); break;
      case 'toggle': if (this.wantPlaying && this.status !== 'ended') this.pause(); else this.play(); break;
      case 'next': this.next(); break;
      case 'previous': this.previous(); break;
    }
  }

  setVolume(v: number, muted: boolean) {
    this.volume = muted ? 0 : Math.min(1, Math.max(0, v));
    if (this.active) void this.d.engine.volume(this.volume).catch(() => undefined);
  }

  setShuffle(on: boolean) {
    this.queue.setShuffle(on);
    if (this.active) this.publish();
  }

  seekFraction(f: number) {
    if (!this.active || !this.track || this.duration <= 0 || !Number.isFinite(f)) return;
    this.cancelMore();
    const secs = Math.min(1, Math.max(0, f)) * this.duration;
    if (this.status === 'ended') { this.begin(this.track, secs, true); return; }
    this.position = secs;
    void this.d.engine.seek(secs).catch(() => undefined);
    this.publish();
  }

  /** Something else (the site's player) takes over: stop the sound and forget the session. */
  stop() { this.deactivate(); }

  republish() { if (this.active) this.publish(); }

  // ---- commands ---------------------------------------------------------------------------------
  private play() {
    if (!this.track) return;
    this.cancelMore();
    if (this.status === 'ended') { this.begin(this.track, 0, true); return; }
    if (this.pausedAt !== null && this.now() - this.pausedAt > STALE_AFTER_MS) {      // the address may be dead: a new one, same place
      this.recoveries = 0;
      this.begin(this.track, this.position, true);
      return;
    }
    this.pausedAt = null;
    this.wantPlaying = true;
    void this.d.engine.play().catch(() => undefined);
    this.publish();
  }

  private pause() {
    this.wantPlaying = false;
    this.pausedAt = this.now();
    this.timing = null;                       // a pause in the middle of a start is not loading time
    if (this.startTimer) { clearTimeout(this.startTimer); this.startTimer = undefined; }
    void this.d.engine.pause().catch(() => undefined);
    this.publish();
  }

  private next() {
    const n = this.queue.next();
    if (!n) { if (this.track) this.continueAfterEnd(this.track); return; }
    this.recoveries = 0;
    this.begin(n, 0, true);
  }

  private previous() {
    if (!this.track) return;
    this.cancelMore();
    const back = this.queue.previous(this.position);
    if (back.kind === 'track') { this.recoveries = 0; this.begin(back.track, 0, true); }
    else if (back.kind === 'restart') this.seekToStart();
  }

  private seekToStart() {
    if (!this.track) return;
    if (this.status === 'ended') { this.begin(this.track, 0, true); return; }
    this.position = 0;
    void this.d.engine.seek(0).catch(() => undefined);
    this.publish();
  }

  // ---- one try to play a track ----------------------------------------------------------------------
  private begin(track: Track, startAt: number, autoplay: boolean) {
    const g = ++this.gen;
    this.cancelMore();
    this.track = track;
    this.reported = null;
    this.liked = false;
    this.wantPlaying = autoplay;
    this.pausedAt = autoplay ? null : this.now();
    this.status = 'loading';
    this.position = startAt;
    this.recoveryBase = startAt;
    this.duration = track.durationMs / 1000;
    this.usedAhead = false;
    this.fresh = false;                       // events of the stream that is still playing do not count any more
    this.clearTimers();
    this.timing = autoplay ? { from: this.now(), address: 0, attempt: 1 } : null;
    void this.d.engine.stop().catch(() => undefined);
    this.publish();
    this.refreshLiked(track);
    if (autoplay) this.startTimer = setTimeout(() => { if (g === this.gen) this.failed(false, 'start_timeout'); }, START_TIMEOUT_MS);
    void this.open(track, startAt, autoplay, g);
  }

  private async open(track: Track, startAt: number, autoplay: boolean, g: number) {
    for (let attempt = 0; attempt < LADDER_MS.length; attempt++) {
      if (LADDER_MS[attempt] > 0) await this.sleep(LADDER_MS[attempt]);
      if (g !== this.gen) return;
      try {
        const early = attempt === 0 ? this.takeAhead(track.id) : null;
        const url = early ?? await resolveStream(this.d.api, track.id);
        if (g !== this.gen) return;
        this.usedAhead = early !== null;
        if (this.timing) { this.timing.address = this.now() - this.timing.from; this.timing.attempt = attempt + 1; }
        await this.d.engine.volume(this.volume);
        await this.d.engine.load(url, startAt, autoplay);
        return;
      } catch (e) {
        if (g !== this.gen) return;
        if (isHopeless(e) || attempt === LADDER_MS.length - 1) { this.handOver(errorCode(e), attempt + 1); return; }
        this.log('engine_retry', errorCode(e), attempt + 1);
      }
    }
  }

  /** The site's player takes this track (its own page address); the queue of the app is dropped. */
  private handOver(reason: string, attempt: number) {
    const t = this.track;
    this.log('engine_site', reason, attempt);
    this.deactivate();
    if (t?.permalinkUrl) this.d.fallback(t.permalinkUrl);
  }

  private deactivate() {
    this.gen++;
    this.cancelMore();
    this.active = false;
    this.ahead = null;
    this.clearTimers();
    this.status = 'idle';
    void this.d.engine.stop().catch(() => undefined);
  }

  /** A try broke: load the same track again from where it stood, up to MAX_RECOVERIES times in a row; then the site. */
  private failed(permanent: boolean, reason: string) {
    if (!this.track) return;
    const at = `${reason} position=${Math.round(this.position)}s`;
    if (this.usedAhead) {                       // the address got in advance may be dead: a new one, not counted against the track
      this.log('engine_retry', `ahead ${at}`, 1);
      this.begin(this.track, this.position, this.wantPlaying);
      return;
    }
    if (permanent || this.recoveries >= MAX_RECOVERIES) { this.handOver(at, this.recoveries + 1); return; }
    this.recoveries++;
    this.log('engine_retry', at, this.recoveries);
    this.begin(this.track, this.position, this.wantPlaying);
  }

  private clearTimers() {
    if (this.startTimer) clearTimeout(this.startTimer);
    if (this.stallTimer) clearTimeout(this.stallTimer);
    this.startTimer = this.stallTimer = undefined;
  }

  // ---- from the engine --------------------------------------------------------------------------------
  private onEngine(e: EngineEvent) {
    if (!this.active || !this.track) return;
    if (!this.fresh) {                          // wait for the first word of the stream we asked for
      if (e.status !== 'loading') return;
      this.fresh = true;
    }
    this.status = e.status;
    this.position = e.position;
    if (e.duration > 0) this.duration = e.duration;
    if (e.status === 'buffering') {
      const g = this.gen;
      this.stallTimer ??= setTimeout(() => { if (g === this.gen) this.failed(false, 'stall'); }, STALL_TIMEOUT_MS);
    } else if (this.stallTimer) { clearTimeout(this.stallTimer); this.stallTimer = undefined; }
    if (e.status === 'playing') {
      if (this.startTimer) { clearTimeout(this.startTimer); this.startTimer = undefined; }
      if (this.timing) {
        this.log('engine_start', `ok address=${this.timing.address}ms total=${this.now() - this.timing.from}ms${this.usedAhead ? ' ahead' : ''}`, this.timing.attempt);
        this.timing = null;
      }
      if (this.reportStart) { this.reportStart = false; this.d.emit({ playResult: 'started' }); }
      if (e.position - this.recoveryBase > RECOVERY_RESET_S) this.recoveries = 0;
      this.prepareNext();
      if (this.reported !== this.track.id) { this.reported = this.track.id; this.d.account?.report(this.track); }
    }
    if (e.status === 'failed') { this.failed(e.error?.permanent ?? false, `engine_failed ${e.error?.message ?? ''}`.trim()); return; }
    if (e.status === 'ended') { this.ended(); return; }
    this.publish();
  }

  /** While a track plays, gets the address of the one after it. A failure is silent: the normal way is still there. */
  private prepareNext() {
    const n = this.queue.upcoming[0];
    if (!n || (this.ahead?.id === n.id && this.now() - this.ahead.at < AHEAD_TTL_MS)) return;
    const entry: NonNullable<NativePlayback['ahead']> = { id: n.id, at: this.now(), url: null };
    this.ahead = entry;
    void resolveStream(this.d.api, n.id, false).then((url) => { entry.url = url; }, () => undefined);
  }

  private takeAhead(id: number): string | null {
    const a = this.ahead;
    if (!a || a.id !== id) return null;
    this.ahead = null;
    return this.now() - a.at < AHEAD_TTL_MS ? a.url : null;
  }

  private ended() {
    const n = this.queue.next();
    if (n) { this.recoveries = 0; this.begin(n, 0, true); return; }
    this.wantPlaying = false;
    this.position = this.duration;
    this.publish();
    if (this.track) this.continueAfterEnd(this.track);
  }

  // ---- more tracks, likes --------------------------------------------------------------------------------
  /** More tracks for the end of the queue (the rest of a playlist that is still loading). Nothing plays twice. */
  append(list: Track[]) { if (this.active) this.queue.append(list); }

  private cancelMore() { this.moreGen++; this.moreLoading = false; }

  /** The queue is used up: asks for tracks that go well after `last` and plays on with the first new one. Dropped when the
   *  person did anything meanwhile, or nothing new came; then the player just stays on the last track. */
  private continueAfterEnd(last: Track) {
    const more = this.d.account?.more;
    if (!more || this.moreLoading) return;
    this.moreLoading = true;
    const gen = this.moreGen;
    void more(last).then((got) => {
      if (!this.active || gen !== this.moreGen) return;
      this.moreLoading = false;
      this.queue.append(got);
      const n = this.queue.next();
      if (n) { this.recoveries = 0; this.begin(n, 0, true); }
    }, () => { if (gen === this.moreGen) this.moreLoading = false; });
  }

  /** Likes or unlikes the current track. The heart changes at once; if the site refuses, it goes back and a message is shown. */
  toggleLike() {
    const t = this.track, likes = this.d.account?.likes;
    if (!this.active || !t || !likes || this.likeBusy === t.id) return;
    const was = this.liked, want = !was;
    this.likeBusy = t.id;
    this.liked = want;
    this.publish();
    likes.set(t, want).then(() => undefined, () => {
      if (this.active && this.track?.id === t.id) { this.liked = was; this.publish(); }
      this.d.emit({ notice: want ? 'Не удалось поставить лайк.' : 'Не удалось убрать лайк.' });
    }).finally(() => { if (this.likeBusy === t.id) this.likeBusy = null; });
  }

  /** Reads whether the new current track is liked and shows it (unless the heart was pressed meanwhile). */
  private refreshLiked(t: Track) {
    const likes = this.d.account?.likes;
    if (!likes) return;
    void likes.isLiked(t.id).then((v) => {
      if (v === null || !this.active || this.track?.id !== t.id || this.likeBusy === t.id || this.liked === v) return;
      this.liked = v;
      this.publish();
    }, () => undefined);
  }

  private log(...args: Parameters<NativeLog>) {
    try { this.d.log?.(...args); } catch { /* the log is a help, never a failure */ }
  }

  // ---- what the bar shows -------------------------------------------------------------------------------
  private publish() {
    const t = this.track;
    if (!t) return;
    // what the person asked for, until the track ended or broke (a paused engine that was just told to play is on its way)
    const playing = this.wantPlaying && this.status !== 'ended' && this.status !== 'failed' && this.status !== 'idle';
    const s: SiteState = {
      title: t.title || 'Без названия', artist: t.artist, artwork: t.artworkUrl ?? '', url: t.permalinkUrl ?? '',
      duration: this.duration, position: Math.min(this.position, this.duration || this.position), playing,
      liked: this.liked, canLike: !!this.d.account?.likes, shuffle: this.queue.shuffle, canShuffle: true,
    };
    this.d.emit(s);
  }
}

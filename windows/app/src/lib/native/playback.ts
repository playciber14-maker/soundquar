// The app's own player, the part that knows about tracks: the queue, which stream to take, what to do when it breaks.
// It drives the Rust engine (one stream at a time) and reports a `SiteState`, so the player bar, the media panel, Discord
// and the live background work unchanged. A port of the Mac NativePlayback/NativePlayer (stages M3, M5, N5).
import { ApiError, type ApiClient } from '../api';
import type { FlowSignal } from '../flow';
import type { Track } from '../models';
import type { SiteState } from '../player';
import type { EngineEvent, EnginePort } from './engine';
import { PlayQueue, type QueueEntry, type RepeatMode } from './queue';
import { errorCode, type Backends, type NativeLog } from './backends';
import { StreamError, resolveStreamInfo, type Stream } from './stream';
import { PREPARE_LEAD_S, widgetTrack } from './widget';

/** Pauses before the 1st..4th try to get a stream address and start it (the Mac ladder), and the other numbers of the Mac player. */
export const LADDER_MS = [0, 300, 800, 2000];
export const START_TIMEOUT_MS = 30_000;       // chosen, but not playing after this long: the try failed
export const STALL_TIMEOUT_MS = 30_000;       // buffering this long: loaded again from where it stood
export const STALE_AFTER_MS = 600_000;        // after a pause this long the signed address may have expired
export const MAX_RECOVERIES = 3;              // reloads of a broken stream in a row
const RECOVERY_RESET_S = 10;                  // a stream that played this long after a reload counts as healthy again
export const AHEAD_TTL_MS = 300_000;          // how long the address of the next track, got in advance, is trusted
/** The next track is started this many seconds before the fade is due, because it takes a moment to make its first sound (2-3.5 s on a real PC). */
export const CROSSFADE_LEAD_S = 4;
const CROSSFADE_LAST_S = 1;                   // closer to the end than this, the track just ends
/** The current track is over and the next one is still not heard for this long: the next one is shown while it loads. */
export const COMING_GRACE_S = 1;
const COMING_CHECK_MS = 250;
/** Tracks skipped in a row (could not be played) before the player stops and says so, instead of running through a whole list. */
export const MAX_SKIPS = 5;

export const NOTICE_PREVIEW = 'Трек Go+: играет 30-секундный отрывок.';
export const NOTICE_NO_DEVICE = 'Нет устройства вывода звука. Подключи наушники или колонки и нажми «Играть».';
export const NOTICE_TOO_MANY = `Подряд не удалось сыграть ${MAX_SKIPS} треков. Проверь интернет и нажми «Играть» или выбери другой трек.`;

/** Why a track could not be played, in words for the person. */
export function skipReason(code: string): string {
  if (/refused/.test(code)) return 'трек защищён, SoundCloud не дал его сыграть';
  if (/no_format|unsupported/.test(code)) return 'этот формат звука не поддерживается';
  if (/no_media/.test(code)) return 'у трека нет звука';
  if (/http_404/.test(code)) return 'трек удалён';
  if (/http_403|http_451/.test(code)) return 'трек закрыт или недоступен в твоей стране';
  return 'не загрузился';
}
const isDeviceError = (code: string) => code.includes('no_sound_device');

export interface PlaybackDeps {
  api: Pick<ApiClient, 'json'>;
  engine: EnginePort;
  /** Messages for the player store (a SiteState, or {playResult}). */
  emit(m: unknown): void;
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  random?: () => number;
  /** Account features: likes, play report, more tracks after the queue. Without them the heart is hidden and the queue just ends. */
  account?: Backends;
  /** The log file: how long a start took, why a try failed, why a track was skipped. */
  log?: NativeLog;
  /** Seconds of smooth transition between tracks (a crossfade); 0 or missing = off. Read while a track plays, so a change counts at once. */
  crossfade?: () => number;
  /** The sleep timer stops at the end of this track ("until the end of the track"): the track is not started again by repeat,
   *  the next one is not faded in and is only loaded, paused. Read at the end of every track. */
  stopAtEnd?: () => boolean;
}

/** What the queue screen shows (sent as `{ queue }` whenever the queue changes, not on every position report). */
export interface QueueSnapshot {
  current: QueueEntry<Track> | null;
  upcoming: QueueEntry<Track>[];
  repeat: RepeatMode;
  /** After the list similar tracks follow (the account can find them). */
  continues: boolean;
}
export const EMPTY_QUEUE: QueueSnapshot = { current: null, upcoming: [], repeat: 'off', continues: false };

/** Errors for which asking again cannot help: the track is closed, a preview, in another format, or there is no sound device. */
export function isHopeless(e: unknown): boolean {
  if (e instanceof StreamError) return true;
  if (e instanceof ApiError) return ['http_403', 'http_404', 'http_451', 'path_not_allowed', 'host_not_allowed', 'bad_json'].includes(e.code);
  return true;                                  // the engine refused (no sound device, bad address)
}

/** The next track of a crossfade while it is loading: the current one is still heard and shown, and every button is about it. */
interface Coming {
  track: Track;
  stream: Stream;
  at: number;                                   // when its address was got
  seconds: number;
  liked: boolean | null;                        // asked for in advance, so that the heart is right from the start
  loading: boolean;                             // the engine has begun with it: its events are not the current track's any more
  leaving: boolean;                             // it is being called off, the engine has not answered yet
  then: (() => void) | null;                    // what to do with the current track once it is called off
  word: EngineEvent | null;                     // the last event that came meanwhile
  timing: NativePlayback['timing'];
}

export class NativePlayback {
  private queue: PlayQueue<Track>;
  private active = false;
  private gen = 0;
  private track: Track | null = null;
  private status: EngineEvent['status'] = 'idle';
  private position = 0;
  private positionAt = 0;                       // when `position` was set
  private duration = 0;
  private wantPlaying = false;
  private fresh = false;                        // the engine has reported the stream we loaded (not an old one)
  private recoveries = 0;
  private ahead: { id: number; at: number; stream: Stream | null } | null = null;   // the next track's stream
  private skips = 0;                            // tracks skipped in a row (could not be played)
  private failedIds = new Set<number>();        // tracks that could not be played in this run of skips (repeat must not go round them forever)
  private sentStamp = -1;                       // the queue the screen was last told about
  private heardId: number | null = null;        // the track that has really made sound (a 403 after that is an expired address)
  private previewNoticed: number | null = null; // the track the "Go+ preview" message was shown for
  private usedAhead = false;                    // the stream now loading came from `ahead`
  private timing: { from: number; address: number; attempt: number; fade: boolean } | null = null;   // the start that is being measured
  private recoveryBase = 0;
  private pausedAt: number | null = null;
  private reportStart = false;
  private reported: number | null = null;       // the track the play report was sent for
  private moreGen = 0;                          // what the person did last: a late answer for "more tracks" is dropped
  private moreLoading = false;
  private liked = false;
  private likeBusy: number | null = null;
  private coming: Coming | null = null;
  private comingTimer: ReturnType<typeof setInterval> | undefined;
  private embedded = false;                     // SoundCloud's own player plays this track (widget.ts): no crossfade, no equalizer
  private noFade = false;                       // a crossfade out of this track has failed: it just ends
  private settling = false;                     // a next track was called off: its last events may still arrive
  private mixing = 0;                           // seconds of the transition whose picture still moves, 0: none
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

  dispose() { this.off(); this.dropComing(); this.clearTimers(); }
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
    this.skips = 0;
    this.failedIds.clear();
    this.reportStart = true;
    this.begin(t, 0, true);
  }

  // ---- repeat and the queue screen (0.9.1) --------------------------------------------------------
  setRepeat(m: RepeatMode) {
    if (this.queue.repeatMode === m) return;
    this.queue.setRepeat(m);
    this.ahead = null;                          // the next track may be another one now
    if (this.active) { this.checkComing(); this.prepareNext(); this.queueChanged(); }
  }
  get repeatMode(): RepeatMode { return this.queue.repeatMode; }

  /** "Play next" / "Add to queue". False when nothing plays (the caller starts the track instead). */
  enqueue(t: Track, next: boolean): boolean {
    if (!this.active || !this.queue.insert(t, next)) return false;
    this.checkComing();
    this.queueChanged();
    return true;
  }

  /** A click on a place in the queue screen: that track plays now (the current place is left alone). */
  playQueued(key: number) {
    if (!this.active || key === this.queue.currentEntry?.key) return;
    const t = this.queue.jumpToEntry(key);
    if (!t) return;
    this.recoveries = 0;
    this.skips = 0;
    this.failedIds.clear();
    this.begin(t, 0, true);
  }

  removeQueued(key: number) { if (this.active && this.queue.remove(key)) { this.checkComing(); this.queueChanged(); } }
  moveQueued(from: number, to: number) { if (this.active && this.queue.move(from, to)) { this.checkComing(); this.queueChanged(); } }
  /** "Clear next": after the current track nothing of this list plays (repeat of the list plays what has played). */
  clearUpcoming() {
    if (!this.active) return;
    this.queue.clearUpcoming();
    this.checkComing();
    this.queueChanged();
  }

  /** The queue screen is told when the queue changed since the last time. */
  private queueChanged() {
    if (this.queue.stamp === this.sentStamp) return;
    this.sentStamp = this.queue.stamp;
    this.d.emit({ queue: this.snapshot() });
  }
  snapshot(): QueueSnapshot {
    if (!this.active) return EMPTY_QUEUE;
    return { current: this.queue.currentEntry, upcoming: this.queue.upcomingEntries, repeat: this.queue.repeatMode, continues: !!this.d.account?.more };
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
    this.ahead = null;                          // the next track may be another one now
    if (this.active) { this.checkComing(); this.prepareNext(); this.publish(); }
  }

  seekFraction(f: number) {
    if (!this.active || !this.track || this.duration <= 0 || !Number.isFinite(f)) return;
    this.cancelMore();
    const secs = Math.min(1, Math.max(0, f)) * this.duration;
    if (this.status === 'ended') { this.begin(this.track, secs, true); return; }
    this.moveTo(secs);
  }

  /** Stops the sound and forgets the session. */
  stop() { this.deactivate(); }

  republish() { if (this.active) this.publish(); }

  // ---- commands ---------------------------------------------------------------------------------
  private play() {
    if (!this.track) return;
    this.cancelMore();
    if (this.status === 'ended') { this.begin(this.track, 0, true); return; }
    if (this.status === 'failed') { this.recoveries = 0; this.skips = 0; this.failedIds.clear(); this.begin(this.track, this.position, true); return; }     // stopped after a failure: try again
    if (this.pausedAt !== null && this.now() - this.pausedAt > STALE_AFTER_MS) {      // the address may be dead: a new one, same place
      this.recoveries = 0;
      this.begin(this.track, this.position, true);
      return;
    }
    this.pausedAt = null;
    this.wantPlaying = true;
    this.positionAt = this.now();
    void this.d.engine.play().catch(() => undefined);
    this.publish();
  }

  private pause() {
    this.place(this.here());
    this.wantPlaying = false;
    this.pausedAt = this.now();
    this.timing = null;                       // a pause in the middle of a start is not loading time
    if (this.coming) this.coming.timing = null;
    if (this.startTimer) { clearTimeout(this.startTimer); this.startTimer = undefined; }
    if (this.mixing) this.flow({ kind: 'hold' });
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
    const back = this.queue.previous(this.here());
    if (back.kind === 'track') { this.recoveries = 0; this.begin(back.track, 0, true); }
    else if (back.kind === 'restart') this.seekToStart();
  }

  private seekToStart() {
    if (!this.track) return;
    if (this.status === 'ended') { this.begin(this.track, 0, true); return; }
    this.moveTo(0);
  }

  /** To another place of the current track. A next track that is still loading is called off: this one plays on from there. */
  private moveTo(secs: number) {
    this.place(secs);
    this.cutMixing();
    const go = () => { void this.d.engine.seek(secs).catch(() => undefined); };
    if (this.coming) this.stay(go); else go();
    this.publish();
  }

  // ---- where the current track is -------------------------------------------------------------------
  private place(seconds: number) { this.position = seconds; this.positionAt = this.now(); }
  /** The engine reports the position of the track it was told last. While that one is still loading, the current one goes on by the clock. */
  private here(): number {
    if (!this.coming || !this.wantPlaying) return this.position;
    const p = this.position + Math.max(0, this.now() - this.positionAt) / 1000;
    return this.duration > 0 ? Math.min(this.duration, p) : p;
  }
  /** Seconds since the current track must have ended. */
  private overdue(): number { return this.position + Math.max(0, this.now() - this.positionAt) / 1000 - this.duration; }

  // ---- the change of track for the screen (lib/flow.ts) ------------------------------------------------
  private flow(m: FlowSignal) { this.d.emit({ flow: m }); }
  private cutMixing() { if (this.mixing) { this.mixing = 0; this.flow({ kind: 'ended' }); } }

  // ---- one try to play a track ----------------------------------------------------------------------
  private begin(track: Track, startAt: number, autoplay: boolean, keepReport = false) {
    const g = ++this.gen;
    const left = this.dropComing();
    if (left?.track.id === track.id) this.ahead = { id: track.id, at: left.at, stream: left.stream };      // it was on its way already
    this.noFade = this.settling = false;
    if (this.track && this.track.id !== track.id) { this.mixing = 0; this.flow({ kind: 'began', seconds: 0, tail: 0 }); } else this.cutMixing();
    if (this.track?.id !== track.id) this.heardId = null;
    this.cancelMore();
    const same = this.track?.id === track.id;
    this.track = track;
    if (!(keepReport && same)) this.reported = null;
    this.liked = false;
    this.wantPlaying = autoplay;
    this.pausedAt = autoplay ? null : this.now();
    this.status = 'loading';
    this.place(startAt);
    this.recoveryBase = startAt;
    this.duration = track.durationMs / 1000;
    this.usedAhead = this.embedded = false;
    this.fresh = false;                       // events of the stream that is still playing do not count any more
    this.clearTimers();
    this.timing = autoplay ? { from: this.now(), address: 0, attempt: 1, fade: false } : null;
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
        const stream = early ?? await resolveStreamInfo(this.d.api, track.id);
        if (g !== this.gen) return;
        const url = stream.url;
        this.usedAhead = early !== null;
        this.embedded = widgetTrack(url) !== null;
        this.tellPreview(track, stream);
        if (this.timing) { this.timing.address = this.now() - this.timing.from; this.timing.attempt = attempt + 1; }
        await this.d.engine.volume(this.volume);
        await this.d.engine.load(url, startAt, autoplay);
        return;
      } catch (e) {
        if (g !== this.gen) return;
        if (isHopeless(e) || attempt === LADDER_MS.length - 1) { this.skip(errorCode(e), attempt + 1); return; }
        this.log('engine_retry', errorCode(e), attempt + 1);
      }
    }
  }

  private tellPreview(t: Track, s: Stream) {
    if (!s.preview || this.previewNoticed === t.id) return;
    this.previewNoticed = t.id;
    this.d.emit({ notice: NOTICE_PREVIEW });
  }

  /**
   * This track cannot be played (0.8.0: the site no longer plays anything): a message and the next track of the queue.
   * With no sound device, after MAX_SKIPS skips in a row, or at the end of the queue the player stops on this track instead:
   * the bar shows it paused, and "Play" tries it again.
   */
  private skip(reason: string, attempt: number) {
    const t = this.track;
    if (!t) return;
    this.log('engine_skip', reason, attempt);
    if (isDeviceError(reason)) { this.halt(NOTICE_NO_DEVICE); return; }
    this.skips++;
    this.failedIds.add(t.id);
    const what = `Не удалось сыграть «${t.title || 'без названия'}»: ${skipReason(reason)}.`;
    if (this.skips >= MAX_SKIPS) { this.failedIds.clear(); this.halt(NOTICE_TOO_MANY); return; }
    // repeat can bring back a track that has just failed: then the player stops instead of going round
    const peek = this.queue.peekNext();
    const n = peek && !this.failedIds.has(peek.id) ? this.queue.next() : null;
    if (!n) { this.halt(what); return; }
    this.d.emit({ notice: `${what} Включаю следующий.` });
    this.recoveries = 0;
    this.begin(n, 0, true);
  }

  /** Stops on the current track with a message (the session stays: "Play" tries the track again). */
  private halt(notice: string) {
    this.gen++;
    this.dropComing();
    this.cutMixing();
    this.cancelMore();
    this.clearTimers();
    this.timing = null;
    this.status = 'failed';
    this.fresh = false;                       // the engine's "idle" after the stop must not replace this state
    this.wantPlaying = false;
    this.ahead = null;
    if (this.reportStart) { this.reportStart = false; this.d.emit({ playResult: 'started' }); }   // the start is over (the bar stops waiting)
    void this.d.engine.stop().catch(() => undefined);
    this.d.emit({ notice });
    this.publish();
  }

  private deactivate() {
    this.gen++;
    this.dropComing();
    this.cutMixing();
    this.cancelMore();
    this.active = false;
    this.ahead = null;
    this.failedIds.clear();
    this.clearTimers();
    this.status = 'idle';
    void this.d.engine.stop().catch(() => undefined);
    this.sentStamp = -1;
    this.d.emit({ queue: EMPTY_QUEUE });
  }

  /** A try broke: load the same track again from where it stood, up to MAX_RECOVERIES times in a row; then the track is skipped.
   *  A 403/404 after the track has already sounded is an expired signed address (long mixes): a new one, same place. */
  private failed(permanent: boolean, reason: string) {
    if (!this.track) return;
    const at = `${reason} position=${Math.round(this.position)}s`;
    if (this.usedAhead) {                       // the address got in advance may be dead: a new one, not counted against the track
      this.log('engine_retry', `ahead ${at}`, 1);
      this.begin(this.track, this.position, this.wantPlaying, true);
      return;
    }
    const expired = permanent && this.heardId === this.track.id && /http_40[34]/.test(reason);
    if ((permanent && !expired) || this.recoveries >= MAX_RECOVERIES) { this.skip(at, this.recoveries + 1); return; }
    this.recoveries++;
    this.log('engine_retry', at, this.recoveries);
    this.begin(this.track, this.position, this.wantPlaying, true);    // the same listening: not reported again
  }

  private clearTimers() {
    if (this.startTimer) clearTimeout(this.startTimer);
    if (this.stallTimer) clearTimeout(this.stallTimer);
    this.startTimer = this.stallTimer = undefined;
  }

  // ---- from the engine --------------------------------------------------------------------------------
  private onEngine(e: EngineEvent) {
    if (!this.active || !this.track) return;
    if (this.coming && !this.ofCurrent(this.coming, e)) return;
    if (!this.fresh) {                          // wait for the first word of the stream we asked for
      if (e.status !== 'loading') return;
      this.fresh = true;
    }
    if (this.settling) {                        // the current track is far from its start: a word from 0 is the called off one's
      if (e.position <= 0 && e.status !== 'playing') return;
      this.settling = false;
    }
    this.status = e.status;
    this.place(e.position);
    if (this.mixing) {
      this.flow({ kind: 'at', elapsed: e.position, running: e.status === 'playing' && this.wantPlaying });
      if (e.position >= this.mixing) this.mixing = 0;
    }
    if (e.duration > 0) this.duration = e.duration;
    if (e.status === 'buffering') {
      const g = this.gen;
      this.stallTimer ??= setTimeout(() => { if (g === this.gen) this.failed(false, 'stall'); }, STALL_TIMEOUT_MS);
    } else if (this.stallTimer) { clearTimeout(this.stallTimer); this.stallTimer = undefined; }
    if (e.status === 'playing') {
      if (this.startTimer) { clearTimeout(this.startTimer); this.startTimer = undefined; }
      if (this.timing) {
        this.log('engine_start', `ok address=${this.timing.address}ms total=${this.now() - this.timing.from}ms${this.usedAhead ? ' ahead' : ''}${this.timing.fade ? ' fade' : ''}${this.embedded ? ' embedded' : ''}`, this.timing.attempt);
        this.timing = null;
      }
      if (this.reportStart) { this.reportStart = false; this.d.emit({ playResult: 'started' }); }
      if (e.position - this.recoveryBase > RECOVERY_RESET_S) this.recoveries = 0;
      this.heardId = this.track.id;
      this.skips = 0;
      this.failedIds.clear();
      this.prepareNext();
      this.prepareEmbedded();
      this.maybeCrossfade();
      if (this.reported !== this.track.id) { this.reported = this.track.id; this.d.account?.report(this.track); }
    }
    if (e.status === 'failed') { this.failed(e.error?.permanent ?? false, `engine_failed ${e.error?.message ?? ''}`.trim()); return; }
    if (e.status === 'ended') { this.ended(); return; }
    this.publish();
  }

  /** While a track plays, gets the address of the one after it. A failure is silent: the normal way is still there. */
  private prepareNext() {
    const n = this.queue.peekAdvance();
    // repeat of one track starts it again in place: no new address
    if (!n || n.id === this.track?.id || this.coming?.track.id === n.id || (this.ahead?.id === n.id && this.now() - this.ahead.at < AHEAD_TTL_MS)) return;
    const entry: NonNullable<NativePlayback['ahead']> = { id: n.id, at: this.now(), stream: null };
    this.ahead = entry;
    this.d.emit({ coming: { artwork: n.artworkUrl ?? '', url: n.permalinkUrl ?? '' } });       // its pictures are got ready too
    void resolveStreamInfo(this.d.api, n.id, false).then((s) => { entry.stream = s; }, () => undefined);
  }

  /** The next track is one for SoundCloud's own player, which takes longer to start: it is opened in time. */
  private prepareEmbedded() {
    const a = this.ahead;
    if (!a?.stream || widgetTrack(a.stream.url) === null || this.duration - this.position > PREPARE_LEAD_S || this.queue.peekAdvance()?.id !== a.id) return;
    this.d.engine.prepare?.(a.stream.url);
  }

  /** For the sleep timer: how many seconds before the end of this track the next one will start (the same conditions as
   *  maybeCrossfade, without the address check: that one is fetched in the background); 0 when the track simply ends. */
  crossfadeLead(): number {
    const seconds = this.d.crossfade?.() ?? 0;
    if (!(seconds >= 0.5) || !this.track || this.embedded || this.duration < seconds * 2 + CROSSFADE_LEAD_S || this.d.stopAtEnd?.()) return 0;
    const n = this.queue.peekAdvance(), a = this.ahead;
    if (a?.id === n?.id && a?.stream && widgetTrack(a.stream.url) !== null) return 0;
    if (!n || n.id === this.track.id) return 0;          // repeat of one track (or a round of one): it just ends and starts again
    return seconds + CROSSFADE_LEAD_S;
  }

  /** Near the end of a track, with the next one's address known: starts the next one under it (the engine does the fade). */
  private maybeCrossfade() {
    const seconds = this.d.crossfade?.() ?? 0;
    if (!(seconds >= 0.5) || !this.wantPlaying || !this.track || this.embedded || this.coming || this.noFade || this.duration < seconds * 2 + CROSSFADE_LEAD_S) return;
    const left = this.duration - this.position;
    if (left > seconds + CROSSFADE_LEAD_S || left < CROSSFADE_LAST_S) return;
    if (this.d.stopAtEnd?.()) return;          // the sleep timer stops at the end of this track: nothing is faded in
    const n = this.queue.peekAdvance(), a = this.ahead;
    if (!n || n.id === this.track.id) return;  // repeat of one track: no crossfade into itself, it starts again at the end
    if (!a || a.id !== n.id || !a.stream || this.now() - a.at >= AHEAD_TTL_MS) return;       // without the address ready, the track just ends
    if (widgetTrack(a.stream.url) !== null) return;      // there is no fading into SoundCloud's own player
    this.ahead = null;
    void this.bring({
      track: n, stream: a.stream, at: a.at, seconds, liked: null, loading: false, leaving: false, then: null, word: null,
      timing: { from: this.now(), address: 0, attempt: 1, fade: true },
    });
  }

  // ---- the next track of a crossfade, until it is heard (0.14.0) ---------------------------------------------
  // It takes 2-4 s to make its first sound. Until then the current track is the one that is heard, so it stays on the screen, with
  // its heart, pause and seek; the queue has not moved either. With the first sound the next one takes its place (`arrive`).

  private async bring(c: Coming) {
    this.coming = c;
    if (this.stallTimer) { clearTimeout(this.stallTimer); this.stallTimer = undefined; }
    this.comingTimer = setInterval(() => this.watchComing(), COMING_CHECK_MS);
    void this.d.account?.likes.isLiked(c.track.id).then((v) => { c.liked = v; }, () => undefined);
    try {
      await this.d.engine.volume(this.volume);
      if (this.coming !== c) return;
      await this.d.engine.crossfade(c.stream.url, c.seconds);
    } catch (e) {                               // no second sound output or the like: the current track is untouched and just ends
      if (this.coming !== c) return;
      this.log('engine_retry', `fade ${errorCode(e)}`, 1);
      this.dropComing();
      this.ahead = { id: c.track.id, at: c.at, stream: c.stream };
      this.noFade = true;
    }
  }

  /** Forgets it on this side only (the engine is told something else anyway). */
  private dropComing(): Coming | null {
    const c = this.coming;
    if (this.comingTimer) { clearInterval(this.comingTimer); this.comingTimer = undefined; }
    if (c) { this.place(this.here()); this.coming = null; }
    return c;
  }

  /** Whether an event is about the current track; the next one's are dealt with here. */
  private ofCurrent(c: Coming, e: EngineEvent): boolean {
    if (!c.loading) {
      if (e.status !== 'loading') return true;   // still on its way from before the crossfade
      c.loading = true;
    }
    if (c.leaving) { if (e.position > 0 || e.status === 'playing') c.word = e; return false; }
    if (e.status === 'playing') this.arrive(c, e);
    else if (e.status === 'failed') {            // the current track plays on to its end, the next one is then started the plain way
      this.log('engine_retry', `fade engine_failed ${e.error?.message ?? ''}`.trim(), 1);
      this.noFade = true;
      this.stay();
    }
    return false;
  }

  /** The next one is not wanted after all: the current track plays on (and does `then`). */
  private stay(then?: () => void) {
    const c = this.coming;
    if (!c) { then?.(); return; }
    if (then) c.then = then;
    if (c.leaving) return;
    c.leaving = true;
    void this.d.engine.stay().then((ok) => ok, () => false).then((ok) => {
      if (this.coming !== c) return;            // something else was started meanwhile
      if (ok) {
        this.dropComing();
        this.settling = true;
        if (!this.noFade && this.queue.peekAdvance()?.id === c.track.id) this.ahead = { id: c.track.id, at: c.at, stream: c.stream };
        c.then?.();
        if (c.word && c.word.position > 0) this.onEngine(c.word); else this.publish();
        return;
      }
      c.leaving = false;                        // too late: it is heard
      if (c.word?.status === 'playing') this.arrive(c, c.word);
      else if (this.noFade) { this.take(c, 0); this.failed(false, 'fade'); }       // it broke right after its first sound
    });
  }

  /** The queue has changed: is it still the next one? */
  private checkComing() {
    if (this.coming && this.queue.peekAdvance()?.id !== this.coming.track.id) this.stay();
  }

  private watchComing() {
    const c = this.coming;
    if (!c || c.leaving || !this.wantPlaying) return;
    if (this.d.stopAtEnd?.()) { this.stay(); return; }           // the sleep timer now ends with this track
    if (this.overdue() < COMING_GRACE_S) return;
    // the current track is over and the next one is still not heard: it is shown as any track that is loading
    this.take(c, 0);
    this.status = 'loading';
    this.fresh = c.loading;
    const g = this.gen;
    this.startTimer = setTimeout(() => { if (g === this.gen) this.failed(false, 'start_timeout'); }, START_TIMEOUT_MS);
    this.publish();
  }

  /** The first sound of the next track: from now on it is the current one. */
  private arrive(c: Coming, e: EngineEvent) {
    this.take(c, c.seconds);
    this.fresh = true;
    this.onEngine(e);
  }

  private take(c: Coming, mixing: number) {
    const tail = Math.min(c.seconds, Math.max(0, this.duration - this.here()));
    this.dropComing();
    this.gen++;
    this.clearTimers();
    this.queue.advance();
    this.mixing = mixing;
    this.flow({ kind: 'began', seconds: mixing, tail: mixing ? tail : 0 });
    this.track = c.track;
    this.reported = null;
    this.heardId = null;
    this.recoveries = 0;
    this.recoveryBase = 0;
    this.place(0);
    this.duration = c.track.durationMs / 1000;
    this.usedAhead = true;
    this.noFade = this.settling = false;
    this.timing = c.timing;
    this.liked = c.liked ?? false;
    if (c.liked === null) this.refreshLiked(c.track);
    this.tellPreview(c.track, c.stream);
  }

  private takeAhead(id: number): Stream | null {
    const a = this.ahead;
    if (!a || a.id !== id) return null;
    this.ahead = null;
    return this.now() - a.at < AHEAD_TTL_MS ? a.stream : null;
  }

  private ended() {
    const hold = this.d.stopAtEnd?.() ?? false;          // the sleep timer ends with this track: nothing starts
    const a = this.queue.advance();
    if (a.kind === 'again' && !hold) { this.again(); return; }
    if (a.kind === 'track') { this.recoveries = 0; this.begin(a.track, 0, !hold); this.queueChanged(); return; }
    this.wantPlaying = false;
    this.place(this.duration);
    this.publish();
    if (!hold && this.queue.repeatMode === 'off' && this.track) this.continueAfterEnd(this.track);
  }

  /** Repeat: the track that just ended plays again from the start, in place (the engine plays an ended stream from the start:
   *  no new address, no new play report, no fade into itself). */
  private again() {
    if (!this.track) return;
    this.clearTimers();
    this.timing = null;
    this.recoveries = 0;
    this.recoveryBase = 0;
    this.place(0);
    this.noFade = false;
    this.cutMixing();
    this.wantPlaying = true;
    this.pausedAt = null;
    this.status = 'buffering';
    const g = this.gen;
    this.startTimer = setTimeout(() => { if (g === this.gen) this.failed(false, 'start_timeout'); }, START_TIMEOUT_MS);
    void this.d.engine.play().catch(() => undefined);
    this.publish();
  }

  // ---- more tracks, likes --------------------------------------------------------------------------------
  /** More tracks for the end of the queue (the rest of a playlist that is still loading). Nothing plays twice. */
  append(list: Track[]) { if (this.active && this.queue.append(list) > 0) this.queueChanged(); }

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
      this.queue.appendRelated(got);
      this.queueChanged();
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
      duration: this.duration, position: Math.min(this.here(), this.duration || this.here()), playing,
      liked: this.liked, canLike: !!this.d.account?.likes, shuffle: this.queue.shuffle, canShuffle: true, asIs: this.embedded,
    };
    this.d.emit(s);
    this.queueChanged();
  }
}

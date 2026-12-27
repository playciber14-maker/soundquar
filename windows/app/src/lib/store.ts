import {
  EMPTY_STATE, OPTIMISTIC, clampVolume, displayPosition, hasTrack, isSiteState, mergePlaying, normalizeInput, sameExceptPosition, type Expect, type SiteState,
} from './player';
import type { Track } from './models';
import { batchesAfter, leadingKnown, type Opened, type Resolver } from './native/open';
import { SleepTimer, type SleepEffect, type SleepMode, type SleepPlayback } from './sleep';
import { routeSystemKey, type SystemKey } from './keys';
import { followingRepeat, storedRepeat, type RepeatMode } from './native/queue';
import type { QueueSnapshot } from './native/playback';
import { TrackFlow, isFlowSignal, type FlowComing } from './flow';

/** The queue screen with nothing in it. */
export const NO_QUEUE: QueueSnapshot = { current: null, upcoming: [], repeat: 'off', continues: false };

/** One line of the failed-start log (the Rust side adds the versions and writes the file). */
export interface PlayDiag {
  code: string;                     // the page's full result, "not_started {...}"
  attempt: number;                  // the try number (the own player's ladder)
  outcome: 'timeout' | 'history' | 'like' | 'engine_start' | 'engine_retry' | 'engine_skip' | 'ready';
  signedIn: boolean | null;
}

/** How the app talks to the player and the site window (the own player in front of Tauri in the real app, a fake in tests and previews). */
export interface Transport {
  call(name: string, args?: unknown[]): Promise<void>;
  onMessage(cb: (m: unknown) => void): () => void;
  /** Writes a failed start to the log file (the real app only). */
  diag?(d: PlayDiag): void;
  /** Present with the app's own player (native/transport.ts). */
  native?: { endLead?(): number; /** The own player has a session (playing or paused). */ active?(): boolean };
}
export interface KeyValue { get(k: string): string | null; set(k: string, v: string): void }

export interface PlayerView {
  track: Omit<SiteState, 'position'>;
  hasTrack: boolean;
  skipping: boolean;
  starting: boolean;          // a start is in progress (a list being opened, the first sound not there yet)
  notice: string | null;
  volume: number;             // 0...1, the app's own volume
  muted: boolean;
  shuffleWanted: boolean;
  repeatWanted: RepeatMode;   // repeat in the player bar (sq.repeat), kept between launches
  queueOpen: boolean;         // the queue screen is open
}
export interface ClockState { position: number; at: number; duration: number; playing: boolean }

const START_TIMEOUT_MS = 38_000;     // the own player gives up on a track after 30 s and skips it; this is the bar's last word
const SHUFFLE_MAX_TRIES = 3;

export function webStorage(): KeyValue {
  return {
    get: (k) => { try { return localStorage.getItem(k); } catch { return null; } },
    set: (k, v) => { try { localStorage.setItem(k, v); } catch { /* storage may be blocked */ } },
  };
}

export class PlayerStore {
  private shown: SiteState = { ...EMPTY_STATE };       // what the bar shows (optimistic parts included)
  private expect: Expect = { playing: null, until: 0 };
  private skipUntil = 0;
  private view!: PlayerView;
  private clock: ClockState = { position: 0, at: 0, duration: 0, playing: false };
  private viewSubs = new Set<() => void>();
  private clockSubs = new Set<() => void>();
  private shuffleExpectUntil = 0;
  private shuffleRetryAfter = 0;
  private shuffleTries = 0;
  private resyncTimer: ReturnType<typeof setTimeout> | undefined;
  private noticeTimer: ReturnType<typeof setTimeout> | undefined;
  private startTimer: ReturnType<typeof setTimeout> | undefined;
  private openGen = 0;               // what the person started last: the rest of an older list is not added to the queue
  private resolver: Resolver | null = null;
  private lastTitle = '';
  private off: () => void;
  /** The sleep timer's part of the loudness (1: none). The person's own volume (slider, sq.volume) is not touched by the fade. */
  private fadeGain = 1;
  readonly sleep: SleepTimer;
  private queue: QueueSnapshot = NO_QUEUE;
  private queueSubs = new Set<() => void>();
  /** The change of one track into another, for the pictures (flow.ts). */
  private flow: TrackFlow;

  constructor(private t: Transport, private store: KeyValue = webStorage(), private now: () => number = () => Date.now()) {
    this.flow = new TrackFlow(this.now);
    const savedVol = Number(store.get('sq.volume'));
    this.view = {
      track: this.trackOf(this.shown), hasTrack: false, skipping: false, starting: false, notice: null,
      volume: store.get('sq.volume') !== null && Number.isFinite(savedVol) ? clampVolume(savedVol) : 0.6,
      muted: store.get('sq.muted') === '1',
      shuffleWanted: store.get('sq.shuffle') === '1',        // off unless the user turned it on
      repeatWanted: storedRepeat(store.get('sq.repeat')),     // off unless the user turned it on
      queueOpen: false,
    };
    this.sleep = new SleepTimer({ playback: () => this.sleepPlayback(), perform: (e) => this.sleepEffect(e), now: () => this.now() });
    this.off = t.onMessage((m) => this.onMessage(m));
    this.pushVolume();
    this.t.call('setRepeat', [this.view.repeatWanted]).catch(() => undefined);
  }

  dispose() {
    this.off();
    this.sleep.dispose();
    [this.resyncTimer, this.noticeTimer, this.startTimer].forEach((x) => x && clearTimeout(x));
  }

  // ---- subscriptions (useSyncExternalStore) -------------------------------------------------
  getView = () => this.view;
  getClock = () => this.clock;
  subscribeView = (cb: () => void) => { this.viewSubs.add(cb); return () => { this.viewSubs.delete(cb); }; };
  subscribeClock = (cb: () => void) => { this.clockSubs.add(cb); return () => { this.clockSubs.delete(cb); }; };
  getQueue = () => this.queue;
  subscribeQueue = (cb: () => void) => { this.queueSubs.add(cb); return () => { this.queueSubs.delete(cb); }; };
  getFlow = () => this.flow.getFlow();
  subscribeFlow = (cb: () => void) => this.flow.subscribeFlow(cb);

  private trackOf(s: SiteState): Omit<SiteState, 'position'> {
    const { position: _p, ...rest } = s;
    void _p;
    return rest;
  }
  private setView(patch: Partial<PlayerView>) {
    const next = { ...this.view, ...patch };
    const changed = (Object.keys(next) as (keyof PlayerView)[]).some((k) => k !== 'track' && next[k] !== this.view[k]);
    const trackChanged = patch.track !== undefined && patch.track !== this.view.track;
    if (!changed && !trackChanged) return;
    this.view = next;
    this.viewSubs.forEach((f) => f());
  }
  private setClock(c: ClockState) {
    this.clock = c;
    this.clockSubs.forEach((f) => f());
  }
  /** `told`: the position is news (the player reports it, or the person chose it). Otherwise it goes on from the last report: a
   *  like or a pause must not throw the time back to that report. */
  private publishShown(told = false) {
    const c = this.clock, now = this.now();
    if (!told) this.shown = { ...this.shown, position: displayPosition(c.position, c.at, now, c.playing, c.duration) };
    const t = this.trackOf(this.shown);
    const same = sameExceptPosition({ ...(t as SiteState), position: 0 }, { ...(this.view.track as SiteState), position: 0 });
    const has = hasTrack(this.shown);
    this.setView({ track: same ? this.view.track : t, hasTrack: has, queueOpen: this.view.queueOpen && has });
    this.setClock({ position: this.shown.position, at: now, duration: this.shown.duration, playing: this.shown.playing });
  }

  // ---- from the site ------------------------------------------------------------------------
  private onMessage(m: unknown) {
    if (isSiteState(m)) return this.onState(m);
    if (m && typeof m === 'object' && 'flow' in m) {           // told before the state that changes the track
      const f = (m as { flow: unknown }).flow;
      if (isFlowSignal(f)) this.flow.take(f);
      return;
    }
    if (m && typeof m === 'object' && 'coming' in m) { this.flow.coming((m as { coming: FlowComing | null }).coming); return; }
    if (m && typeof m === 'object' && 'queue' in m) {          // the own player's queue changed (the queue screen)
      const q = (m as { queue: QueueSnapshot | null }).queue;
      this.queue = q && Array.isArray(q.upcoming) ? q : NO_QUEUE;
      this.queueSubs.forEach((f) => f());
      return;
    }
    if (m && typeof m === 'object' && typeof (m as { playResult?: unknown }).playResult === 'string') {
      this.onPlayResult((m as { playResult: string }).playResult);
    } else if (m && typeof m === 'object' && typeof (m as { notice?: unknown }).notice === 'string') {
      this.showNotice((m as { notice: string }).notice);       // a message from the own player (a like that failed)
    }
  }

  private onState(s: SiteState) {
    const now = this.now();
    const merged = mergePlaying(s.playing, this.expect, now);
    this.expect = merged.expect;
    const next: SiteState = { ...s, playing: merged.playing };
    if (this.view.skipping && (s.title !== this.shown.title || now >= this.skipUntil)) this.setView({ skipping: false });
    this.keepShuffle(next, now);
    this.shown = next;
    if (s.title && s.title !== this.lastTitle) { this.lastTitle = s.title; this.pushVolume(); }
    this.publishShown(true);
  }

  /** The own player reports that a start is over (the first sound, or a stop with a message). */
  private onPlayResult(code: string) {
    if (code.split(' ')[0] !== 'started') return;
    if (this.startTimer) clearTimeout(this.startTimer);
    this.setView({ starting: false });
  }

  private logDiag(code: string, outcome: PlayDiag['outcome']) {
    try { this.t.diag?.({ code, attempt: 1, outcome, signedIn: null }); } catch { /* the log is a help, never a failure */ }
  }

  // ---- notices ------------------------------------------------------------------------------
  showNotice(text: string, seconds = 5) {
    if (this.noticeTimer) clearTimeout(this.noticeTimer);
    this.setView({ notice: text });
    this.noticeTimer = setTimeout(() => this.setView({ notice: null }), seconds * 1000);
  }
  private send(name: string, args?: unknown[], failText = 'Не удалось выполнить команду.') {
    this.t.call(name, args).catch(() => this.showNotice(failText));
  }

  // ---- commands from the UI -----------------------------------------------------------------
  togglePlay() {
    if (!this.view.hasTrack) return;
    const target = !this.shown.playing;
    if (target) this.sleep.userPlays();
    this.expect = { playing: target, until: this.now() + OPTIMISTIC.window * 1000 };
    this.shown = { ...this.shown, playing: target };
    this.publishShown();
    this.send('command', [target ? 'play' : 'pause']);
    this.resync(OPTIMISTIC.window + 0.1);
  }

  next() { this.skip('next'); }
  previous() { this.skip('previous'); }
  private skip(name: 'next' | 'previous') {
    if (!this.view.hasTrack) return;
    this.sleep.userPlays();
    this.sleep.userChangesTrack(5);
    this.skipUntil = this.now() + OPTIMISTIC.skipWindow * 1000;
    this.setView({ skipping: true });
    this.send('command', [name]);
    this.resync(OPTIMISTIC.skipWindow + 0.1);
  }

  /**
   * A tray entry or a media key (lib/keys.ts). While the app's own player has a session, it is the player bar's button; otherwise
   * it is passed on as a plain command, silently (the own player's transport ignores it while nothing was started).
   */
  systemKey(key: SystemKey) {
    const r = routeSystemKey(key, !!this.t.native?.active?.(), this.shown.playing);
    if (r.to === 'own') this[r.action]();
    else if (r.to === 'site') this.t.call('command', [r.name]).catch(() => undefined);
  }

  /** When the page has not confirmed in time, asks it again for its real state (the bar rolls back). */
  private resync(seconds: number) {
    if (this.resyncTimer) clearTimeout(this.resyncTimer);
    this.resyncTimer = setTimeout(() => {
      this.expect = { playing: null, until: 0 };
      if (this.view.skipping) this.setView({ skipping: false });
      this.send('resend', undefined, 'Нет ответа от сайта.');
    }, seconds * 1000);
  }

  seek(fraction: number) {
    if (this.shown.duration <= 0) return;
    const f = Math.min(1, Math.max(0, fraction));
    this.shown = { ...this.shown, position: f * this.shown.duration };
    this.publishShown(true);
    this.send('seekTo', [f], 'Не удалось перемотать.');
  }

  toggleLike() {
    if (!this.view.hasTrack || !this.shown.canLike) return;
    this.shown = { ...this.shown, liked: !this.shown.liked };
    this.publishShown();
    this.send('toggleLike', undefined, 'Не удалось поставить лайк.');
  }

  setVolume(v: number) {
    const volume = clampVolume(v);
    this.store.set('sq.volume', String(volume));
    this.setView({ volume, muted: volume === 0 ? this.view.muted : false });
    if (volume > 0) this.store.set('sq.muted', '0');
    this.pushVolume();
  }
  toggleMute() {
    const muted = !this.view.muted;
    this.store.set('sq.muted', muted ? '1' : '0');
    this.setView({ muted });
    this.pushVolume();
  }
  private pushVolume() {
    this.send('setVolume', [this.view.volume * this.fadeGain, this.view.muted], 'Не удалось изменить громкость.');
  }

  // ---- the sleep timer (sleep.ts) -------------------------------------------------------------
  getSleep = () => this.sleep.getView();
  subscribeSleep = (cb: () => void) => this.sleep.subscribe(cb);
  sleepStart(m: SleepMode) { this.sleep.start(m); }
  sleepCancel() { this.sleep.cancel(); }
  canSleepWithTrack() { return this.sleep.canEndWithTrack(); }

  /** What plays, for the timer. With the own player's smooth transition the next track starts `endLead` seconds before the end,
   *  so "until the end of the track" ends there. */
  private sleepPlayback(): SleepPlayback {
    const s = this.shown, lead = this.t.native?.endLead?.() ?? 0;
    const duration = lead > 0 && s.duration > lead ? s.duration - lead : s.duration;
    return { id: s.url || s.title, position: s.position, duration, playing: s.playing, starting: this.view.starting, reportedAt: this.clock.at };
  }
  private sleepEffect(e: SleepEffect) {
    switch (e.kind) {
      case 'gain': this.fadeGain = e.gain; this.pushVolume(); break;
      case 'pause':
        this.expect = { playing: false, until: this.now() + OPTIMISTIC.window * 1000 };
        if (this.shown.playing) { this.shown = { ...this.shown, playing: false }; this.publishShown(); }
        this.send('command', ['pause']);
        break;
      case 'stuck': this.showNotice('Не получается поставить на паузу. Звук выключен, пробую ещё раз.', 8); break;
      case 'finished': break;
    }
  }
  /** The person starts something: a finishing timer lets go, "end of track" means the new track (the site needs up to 38 s). */
  private userStarts() { this.sleep.userPlays(); this.sleep.userChangesTrack(START_TIMEOUT_MS / 1000); }

  // ---- repeat and the queue screen (0.9.1) -----------------------------------------------------
  setRepeat(m: RepeatMode) {
    this.store.set('sq.repeat', m);
    this.setView({ repeatWanted: m });
    this.send('setRepeat', [m], 'Не удалось переключить повтор.');
  }
  /** The repeat button: off → list → track → off. */
  cycleRepeat() { this.setRepeat(followingRepeat(this.view.repeatWanted)); }

  toggleQueue() { this.setView({ queueOpen: !this.view.queueOpen && this.view.hasTrack }); }
  closeQueue() { this.setView({ queueOpen: false }); }

  /** "Play next" (`next`) or "Add to queue". With nothing playing the track just starts. */
  enqueue(track: Track, next: boolean) {
    if (!this.t.native?.active?.()) { this.playTracks(track, [track]); return; }
    this.send('enqueue', [track, next, this.view.shuffleWanted], 'Не удалось добавить трек в очередь.');
    this.showNotice(`${next ? 'Следующим' : 'В очереди'}: «${track.title || 'без названия'}»`, 3);
  }
  /** A click on a track in the queue screen: it plays now. */
  playQueued(key: number) {
    this.userStarts();
    this.skipUntil = this.now() + OPTIMISTIC.skipWindow * 1000;
    this.setView({ skipping: true });
    this.send('playQueued', [key], 'Не удалось включить трек.');
    this.resync(OPTIMISTIC.skipWindow + 0.1);
  }
  removeQueued(key: number) { this.send('removeQueued', [key], 'Не удалось убрать трек из очереди.'); }
  /** Dragging: the waiting track `from` goes to place `to` (both count the waiting tracks). */
  moveQueued(from: number, to: number) { if (from !== to) this.send('moveQueued', [from, to], 'Не удалось переставить трек.'); }
  /** "Clear next": the rest of a list that is still loading is not added either. */
  clearUpcoming() {
    this.openGen++;
    this.send('clearUpcoming', undefined, 'Не удалось очистить очередь.');
  }
  /** The sleep timer ends with this track: the own player must not start it again (repeat) or fade in the next one. */
  sleepHoldsEnd() { return this.sleep.getView().mode?.kind === 'endOfTrack'; }

  // ---- shuffle: off unless chosen; the site is brought back to the choice (at most 3 tries) --------
  setShuffle(on: boolean) {
    this.store.set('sq.shuffle', on ? '1' : '0');
    this.setView({ shuffleWanted: on });
    this.shuffleTries = 0;
    this.applyShuffle();
  }
  private applyShuffle() {
    const now = this.now();
    this.shuffleExpectUntil = now + 2000;
    this.shuffleRetryAfter = now + 4000;
    this.shuffleTries++;
    if (this.shown.shuffle !== this.view.shuffleWanted) { this.shown = { ...this.shown, shuffle: this.view.shuffleWanted }; this.publishShown(); }
    this.send('setShuffle', [this.view.shuffleWanted], 'Не удалось переключить перемешивание.');
  }
  private keepShuffle(s: SiteState, now: number) {
    if (!s.canShuffle) return;
    const want = this.view.shuffleWanted;
    if (s.shuffle === want) { this.shuffleTries = 0; return; }
    if (now < this.shuffleExpectUntil) { s.shuffle = want; return; }
    if (this.shuffleTries < SHUFFLE_MAX_TRIES && now >= this.shuffleRetryAfter) queueMicrotask(() => this.applyShuffle());
    s.shuffle = want;
  }

  // ---- starts (0.8.0: the app's own player plays everything) --------------------------------------
  /** How addresses and playlist cards are turned into tracks (the site's API, native/open.ts). Without it they cannot be opened. */
  useResolver(r: Resolver) { this.resolver = r; }

  /** A pasted address: the track or the list it points to. False when it is not a SoundCloud address. */
  playInput(text: string): boolean {
    const url = normalizeInput(text);
    if (!url) { this.showNotice('Это не адрес трека или плейлиста SoundCloud.'); return false; }
    this.playAddress(url);
    return true;
  }
  /** A soundcloud.com address of a track or a list. */
  playAddress(url: string) {
    const r = this.resolver;
    this.openList(r ? () => r.byUrl(url) : null, 'По этому адресу нет трека или плейлиста.');
  }
  /** A playlist, album, chart or mix card's Play button. */
  playList(ref: { id: string; isSystem: boolean }) {
    const r = this.resolver;
    this.openList(r ? () => r.playlist(ref.id, ref.isSystem) : null, 'В этом плейлисте нет треков.');
  }

  /** Starts `track` inside `list` (the list the person pressed Play in): the app's own player plays it and the next ones. */
  playTracks(track: Track, list: Track[]) {
    this.openGen++;
    this.userStarts();
    if (this.startTimer) clearTimeout(this.startTimer);
    this.setView({ starting: true });
    const items = list.some((x) => x.id === track.id) ? list : [track, ...list];
    this.send('playTracks', [items, track.id, this.view.shuffleWanted], 'Не удалось запустить трек.');
    this.startTimer = setTimeout(() => {
      if (!this.view.starting) return;
      this.setView({ starting: false });
      this.logDiag('timeout', 'timeout');
      this.showNotice(`Не удалось запустить трек за ${Math.round(START_TIMEOUT_MS / 1000)} секунд.`);
    }, START_TIMEOUT_MS);
  }

  /** More tracks for the end of the own player's queue (the rest of a playlist that was still loading). */
  appendTracks(list: Track[]) {
    if (list.length > 0) this.send('appendTracks', [list], 'Не удалось добавить треки в очередь.');
  }

  /** A playlist or mix: `tracks` when they are known, otherwise the list behind the address `url`. */
  playCollection(url: string, tracks: Track[]) {
    if (tracks.length > 0) this.playTracks(tracks[0], tracks);
    else this.playAddress(url);
  }

  /**
   * Opens a list and plays it from the top: the tracks known in full start at once (or the first 50 are loaded first),
   * the rest is loaded 50 at a time and added to the queue, unless the person has started something else meanwhile.
   */
  private openList(get: (() => Promise<Opened | null>) | null, emptyText: string) {
    const gen = ++this.openGen;
    if (!get || !this.resolver) { this.showNotice('Открыть это можно только в приложении.'); return; }
    const r = this.resolver;
    this.userStarts();
    this.setView({ starting: true });
    void (async () => {
      let opened: Opened | null = null;
      try { opened = await get(); } catch { opened = null; }
      if (gen !== this.openGen) return;
      let first = opened ? leadingKnown(opened) : [];
      let batches = opened ? batchesAfter(opened, first) : [];
      if (opened && first.length === 0 && batches.length > 0) {
        try { first = await r.tracks(batches[0]); } catch { first = []; }
        if (gen !== this.openGen) return;
        batches = batches.slice(1);
      }
      if (first.length === 0) { this.setView({ starting: false }); this.showNotice(opened ? 'Не удалось загрузить треки.' : emptyText); return; }
      this.playTracks(first[0], first);
      const mine = this.openGen;
      for (const ids of batches) {
        let more: Track[] = [];
        try { more = await r.tracks(ids); } catch { return; }          // the queue just ends earlier
        if (mine !== this.openGen) return;
        this.appendTracks(more);
      }
    })();
  }
}

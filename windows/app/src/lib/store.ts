import {
  EMPTY_STATE, OPTIMISTIC, RETRY_NOTICE, clampVolume, hasTrack, isRetryable, isSiteState, isSuccess, mergePlaying, normalizeInput,
  parseSignedIn, playFailMessage, sameExceptPosition, type Expect, type SiteState,
} from './player';
import type { Track } from './models';

/** One line of the failed-start log (the Rust side adds the versions and writes the file). */
export interface PlayDiag {
  code: string;                     // the page's full result, "not_started {...}"
  attempt: number;                  // 1 = first try, 2 = the try after the page reload
  outcome: 'retry' | 'failed' | 'retry_ok' | 'timeout' | 'history' | 'like' | 'engine_start' | 'engine_retry' | 'engine_site' | 'ready';
  signedIn: boolean | null;
}

/** How the app talks to the site window (Tauri in the real app, a fake in tests and previews). */
export interface Transport {
  call(name: string, args?: unknown[]): Promise<void>;
  onMessage(cb: (m: unknown) => void): () => void;
  /** Writes a failed start to the log file (the real app only). */
  diag?(d: PlayDiag): void;
  /** Present when the app's own player may be used (native/transport.ts); `enabled()` is the "Play in the app (beta)" setting. */
  native?: { enabled(): boolean };
}
export interface KeyValue { get(k: string): string | null; set(k: string, v: string): void }

export interface PlayerView {
  track: Omit<SiteState, 'position'>;
  hasTrack: boolean;
  skipping: boolean;
  starting: boolean;          // a start-by-address request is in progress
  notice: string | null;
  volume: number;             // 0...1, the app's own volume
  muted: boolean;
  shuffleWanted: boolean;
}
export interface ClockState { position: number; at: number; duration: number; playing: boolean }

const START_TIMEOUT_MS = 38_000;     // the site can take 10+ seconds to open a page (checked on Windows)
const RELOAD_TIMEOUT_MS = 45_000;    // the same after the page was reloaded: the load comes first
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
  private fallbacks: string[] = [];
  private current = '';              // the address being started
  private attempt = 1;               // 1 = first try, 2 = after the page reload
  private retryLeft = 0;             // one reload and a second try per request
  private lastTitle = '';
  private off: () => void;

  constructor(private t: Transport, private store: KeyValue = webStorage(), private now: () => number = () => Date.now()) {
    const savedVol = Number(store.get('sq.volume'));
    this.view = {
      track: this.trackOf(this.shown), hasTrack: false, skipping: false, starting: false, notice: null,
      volume: store.get('sq.volume') !== null && Number.isFinite(savedVol) ? clampVolume(savedVol) : 0.6,
      muted: store.get('sq.muted') === '1',
      shuffleWanted: store.get('sq.shuffle') === '1',        // off unless the user turned it on
    };
    this.off = t.onMessage((m) => this.onMessage(m));
    this.pushVolume();
  }

  dispose() {
    this.off();
    [this.resyncTimer, this.noticeTimer, this.startTimer].forEach((x) => x && clearTimeout(x));
  }

  // ---- subscriptions (useSyncExternalStore) -------------------------------------------------
  getView = () => this.view;
  getClock = () => this.clock;
  subscribeView = (cb: () => void) => { this.viewSubs.add(cb); return () => { this.viewSubs.delete(cb); }; };
  subscribeClock = (cb: () => void) => { this.clockSubs.add(cb); return () => { this.clockSubs.delete(cb); }; };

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
  private publishShown() {
    const t = this.trackOf(this.shown);
    const same = sameExceptPosition({ ...(t as SiteState), position: 0 }, { ...(this.view.track as SiteState), position: 0 });
    this.setView({ track: same ? this.view.track : t, hasTrack: hasTrack(this.shown) });
    this.setClock({ position: this.shown.position, at: this.now(), duration: this.shown.duration, playing: this.shown.playing });
  }

  // ---- from the site ------------------------------------------------------------------------
  private onMessage(m: unknown) {
    if (isSiteState(m)) return this.onState(m);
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
    this.publishShown();
  }

  private onPlayResult(code: string) {
    if (this.startTimer) clearTimeout(this.startTimer);
    const c = code.split(' ')[0];
    if ((c === 'no_row' || c === 'no_navigation') && this.fallbacks.length > 0) {       // that address did not work: the next one
      this.logDiag(code, 'retry');
      const [next, ...rest] = this.fallbacks;
      this.begin(next, rest, 'playUrl');
      return;
    }
    // 0.6.2: a start that did not work (no button / no navigation / the player never started) gets ONE more
    // try after the hidden site page is reloaded: the page may have got stuck, and it stays stuck otherwise.
    if (this.view.starting && this.current && isRetryable(code) && this.retryLeft > 0) {
      this.retryLeft--;
      this.logDiag(code, 'retry');
      this.attempt = 2;
      this.showNotice(RETRY_NOTICE, 10);
      this.begin(this.current, this.fallbacks, 'reloadPlay');
      return;
    }
    this.fallbacks = [];
    this.setView({ starting: false });
    if (isSuccess(code)) {
      if (this.attempt === 2) this.logDiag(code, 'retry_ok');       // the reload helped: worth knowing
      this.retryLeft = 0;
      return;
    }
    this.logDiag(code, 'failed');
    this.showNotice(playFailMessage(code, this.attempt === 2), isRetryable(code) ? 9 : 5);
    this.retryLeft = 0;
  }

  private logDiag(code: string, outcome: PlayDiag['outcome']) {
    try { this.t.diag?.({ code, attempt: this.attempt, outcome, signedIn: parseSignedIn(code) }); } catch { /* the log is a help, never a failure */ }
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
    this.skipUntil = this.now() + OPTIMISTIC.skipWindow * 1000;
    this.setView({ skipping: true });
    this.send('command', [name]);
    this.resync(OPTIMISTIC.skipWindow + 0.1);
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
    this.publishShown();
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
    this.send('setVolume', [this.view.volume, this.view.muted], 'Не удалось изменить громкость.');
  }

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

  // ---- start by address ---------------------------------------------------------------------
  playInput(text: string): boolean {
    const url = normalizeInput(text);
    if (!url) { this.showNotice('Это не адрес трека или плейлиста SoundCloud.'); return false; }
    this.playUrl(url);
    return true;
  }
  /** Starts a track or playlist by address; `fallbacks` are tried in turn when the site cannot start the first one. */
  playUrl(url: string, fallbacks: string[] = []) {
    this.attempt = 1;
    this.retryLeft = 1;
    this.begin(url, fallbacks, 'playUrl');
  }
  /**
   * Starts `track` inside `list` (the list the person pressed Play in). With the setting "Play in the app (beta)" on, the app's
   * own player plays it and the next ones; otherwise (or when it cannot) the site starts the track by its address, as before.
   */
  playTracks(track: Track, list: Track[], siteUrls: string[] = []) {
    const url = track.permalinkUrl;
    if (!this.t.native?.enabled()) {                         // the site plays it: the first address, the rest when that does not work
      const [first, ...rest] = siteUrls.length > 0 ? siteUrls : url ? [url] : [];
      if (first) this.playUrl(first, rest);
      return;
    }
    const fallbacks = siteUrls.length > 0 ? siteUrls.slice(1) : [];
    this.attempt = 1;
    this.retryLeft = 1;
    this.current = url ?? '';
    this.fallbacks = fallbacks;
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

  /** True when the app's own player is switched on ("Play in the app (beta)"). */
  nativeOn(): boolean { return !!this.t.native?.enabled(); }

  /** More tracks for the end of the own player's queue (the rest of a playlist that was still loading). */
  appendTracks(list: Track[]) {
    if (this.t.native?.enabled() && list.length > 0) this.send('appendTracks', [list], 'Не удалось добавить треки в очередь.');
  }

  /** A playlist or mix: the app's own player plays `tracks` when it is on and they are known, otherwise the site plays the page `url`. */
  playCollection(url: string, tracks: Track[]) {
    if (this.t.native?.enabled() && tracks.length > 0) this.playTracks(tracks[0], tracks, [url]);
    else this.playUrl(url);
  }

  /** One try. "reloadPlay" is the same command after the site page was reloaded (see the Rust side). */
  private begin(url: string, fallbacks: string[], call: 'playUrl' | 'reloadPlay') {
    this.current = url;
    this.fallbacks = fallbacks;
    if (this.startTimer) clearTimeout(this.startTimer);
    this.setView({ starting: true });
    this.send(call, [url], 'Не удалось запустить трек.');
    const ms = call === 'reloadPlay' ? RELOAD_TIMEOUT_MS : START_TIMEOUT_MS;
    this.startTimer = setTimeout(() => {
      if (!this.view.starting) return;
      this.setView({ starting: false });
      this.logDiag('timeout', 'timeout');
      this.showNotice(`Сайт не ответил за ${Math.round(ms / 1000)} секунд.`);
    }, ms);
  }
}

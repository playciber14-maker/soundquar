// The app's own player in front of the site transport (0.8.0: the only player). Player commands go to the own player; the
// hidden site page is only the way to the site's API (the signed-in session: the library, likes, stream addresses). The site
// never plays music: its sound is kept at zero, and when it reports playing (someone pressed Play in the site window shown for
// signing in) it is paused at once. Its player state and start results never reach the player bar.
import type { ApiClient } from '../api';
import { makeBackends, type NativeLog } from './backends';
import { isSiteState } from '../player';
import type { PlayDiag, Transport } from '../store';
import type { EnginePort } from './engine';
import { NativePlayback } from './playback';
import { storedRepeat, type RepeatMode } from './queue';
import type { Track } from '../models';

export interface NativeOptions {
  crossfade?: () => number;                     // seconds of smooth transition between tracks, 0 = off; read while a track plays
  engine: EnginePort;
  api: () => Pick<ApiClient, 'json' | 'write'>;
  now?: () => number;
  /** The sleep timer ends with the current track (see PlaybackDeps.stopAtEnd). */
  stopAtEnd?: () => boolean;
}

/** The player calls only the own player answers; the site is never asked to play, seek, like or shuffle. */
const PLAYER_CALLS = new Set(['playTracks', 'appendTracks', 'command', 'seekTo', 'setShuffle', 'resend', 'toggleLike', 'setVolume',
  'setRepeat', 'enqueue', 'playQueued', 'removeQueued', 'moveQueued', 'clearUpcoming']);
/** How often at most the site is told to pause when it keeps reporting that it plays. */
const SITE_PAUSE_EVERY_MS = 2000;

export class NativeTransport implements Transport {
  private subs = new Set<(m: unknown) => void>();
  private pb: NativePlayback | null = null;
  private volume = 0.6;
  private muted = false;
  private repeat: RepeatMode = 'off';
  private lastSitePause = -Infinity;
  private offInner: () => void;
  private now: () => number;
  readonly native = {
    /** Seconds before the end of the track at which the own player starts the next one (a smooth transition), 0 = at the end. */
    endLead: () => (this.pb?.isActive ? this.pb.crossfadeLead() : 0),
    /** The own player has a session (playing or paused): the tray and the media keys go to it (lib/keys.ts). */
    active: () => !!this.pb?.isActive,
  };

  constructor(private inner: Transport, private opts: NativeOptions) {
    this.now = opts.now ?? (() => Date.now());
    this.offInner = inner.onMessage((m) => this.fromSite(m));
    this.silenceSite();
  }

  dispose() { this.offInner(); this.pb?.dispose(); }

  diag(d: PlayDiag) { this.inner.diag?.(d); }

  onMessage(cb: (m: unknown) => void) {
    this.subs.add(cb);
    return () => { this.subs.delete(cb); };
  }

  private emit = (m: unknown) => this.subs.forEach((f) => f(m));

  private log: NativeLog = (outcome, code, attempt) => {
    try { this.inner.diag?.({ code, attempt, outcome, signedIn: null }); } catch { /* the log is a help, never a failure */ }
  };

  /** The site's own sound stays at zero (its volume hook), whatever the person's volume is. */
  private silenceSite() { void this.inner.call('setVolume', [0, true]).catch(() => undefined); }

  private fromSite(m: unknown) {
    if (isSiteState(m)) {
      if (m.playing && this.now() - this.lastSitePause >= SITE_PAUSE_EVERY_MS) {
        this.lastSitePause = this.now();
        void this.inner.call('command', ['pause']).catch(() => undefined);
        this.silenceSite();
      }
      return;                                   // the site is never the player: its state does not reach the bar
    }
    if (m && typeof m === 'object' && 'playResult' in m) return;      // only the own player reports starts
    this.emit(m);                               // API answers and the like
  }

  private playback(): NativePlayback {
    if (!this.pb) {
      this.pb = new NativePlayback({
        api: this.opts.api(), crossfade: this.opts.crossfade, account: makeBackends(this.opts.api(), this.log), log: this.log, engine: this.opts.engine, emit: this.emit,
        stopAtEnd: this.opts.stopAtEnd,
      });
      this.pb.setVolume(this.volume, this.muted);
      this.pb.setRepeat(this.repeat);
    }
    return this.pb;
  }

  call(name: string, args?: unknown[]): Promise<void> {
    if (!PLAYER_CALLS.has(name)) return this.inner.call(name, args);          // the site's API and other non-player calls
    const pb = this.pb;
    switch (name) {
      case 'playTracks': {
        const [list, startId, shuffle] = (args ?? []) as [never[], number, boolean | undefined];
        this.playback().playTracks(list, startId, shuffle === true);
        break;
      }
      case 'setVolume': {
        const [v, muted] = (args ?? []) as [number, boolean];
        this.volume = typeof v === 'number' ? v : this.volume;
        this.muted = muted === true;
        pb?.setVolume(this.volume, this.muted);  // the site's own sound stays at zero (set at the start and when it tries to play)
        break;
      }
      case 'command': pb?.command(String(args?.[0])); break;
      case 'seekTo': pb?.seekFraction(Number(args?.[0])); break;
      case 'setShuffle': pb?.setShuffle(args?.[0] === true); break;
      case 'resend': pb?.republish(); break;
      case 'toggleLike': pb?.toggleLike(); break;
      case 'appendTracks': pb?.append((args?.[0] ?? []) as never[]); break;
      case 'setRepeat': this.repeat = storedRepeat(args?.[0]); pb?.setRepeat(this.repeat); break;
      case 'enqueue': {
        const [t, next, shuffle] = (args ?? []) as [Track | undefined, boolean, boolean | undefined];
        if (!t || typeof t.id !== 'number') break;
        if (!pb?.enqueue(t, next === true)) this.playback().playTracks([t], t.id, shuffle === true);   // nothing plays: it starts
        break;
      }
      case 'playQueued': pb?.playQueued(Number(args?.[0])); break;
      case 'removeQueued': pb?.removeQueued(Number(args?.[0])); break;
      case 'moveQueued': pb?.moveQueued(Number(args?.[0]), Number(args?.[1])); break;
      case 'clearUpcoming': pb?.clearUpcoming(); break;
    }
    return Promise.resolve();
  }
}

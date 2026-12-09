// The switch between the site's player and the app's own one. It stands in front of the real transport: every command
// goes to the own player while it is active, and to the site otherwise. When the own player cannot play a track it hands
// it to the site (a normal playUrl), so the person only ever sees music or a message, never a dead end.
import type { ApiClient } from '../api';
import { makeBackends, type NativeLog } from './backends';
import { isSiteState } from '../player';
import type { PlayDiag, Transport } from '../store';
import type { EnginePort } from './engine';
import { NativePlayback } from './playback';

export interface NativeOptions {
  enabled: () => boolean;                       // the "Play in the app (beta)" setting, read at every start
  engine: EnginePort;
  api: () => Pick<ApiClient, 'json' | 'write'>;
}

export class NativeTransport implements Transport {
  private subs = new Set<(m: unknown) => void>();
  private pb: NativePlayback | null = null;
  private volume = 0.6;
  private muted = false;
  private siteIsPlaying = false;
  private offInner: () => void;
  readonly native = { enabled: () => this.opts.enabled() };

  constructor(private inner: Transport, private opts: NativeOptions) {
    this.offInner = inner.onMessage((m) => this.fromSite(m));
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

  private fromSite(m: unknown) {
    if (isSiteState(m)) {
      this.siteIsPlaying = m.playing;
      if (this.pb?.isActive) return;            // the site is not the player now: its state must not replace ours
    }
    this.emit(m);
  }

  private playback(): NativePlayback {
    if (!this.pb) {
      this.pb = new NativePlayback({
        api: this.opts.api(), account: makeBackends(this.opts.api(), this.log), log: this.log, engine: this.opts.engine, emit: this.emit,
        fallback: (url) => { void this.inner.call('playUrl', [url]).catch(() => undefined); },
      });
      this.pb.setVolume(this.volume, this.muted);
    }
    return this.pb;
  }

  call(name: string, args?: unknown[]): Promise<void> {
    const pb = this.pb;
    const own = !!pb?.isActive;
    switch (name) {
      case 'playTracks': {
        const [list, startId, shuffle] = (args ?? []) as [never[], number, boolean | undefined];
        if (this.siteIsPlaying) { this.siteIsPlaying = false; void this.inner.call('command', ['pause']).catch(() => undefined); }
        this.playback().playTracks(list, startId, shuffle === true);
        return Promise.resolve();
      }
      case 'setVolume': {
        const [v, muted] = (args ?? []) as [number, boolean];
        this.volume = typeof v === 'number' ? v : this.volume;
        this.muted = muted === true;
        pb?.setVolume(this.volume, this.muted);
        return this.inner.call(name, args);
      }
      case 'command': if (own) { pb!.command(String(args?.[0])); return Promise.resolve(); } break;
      case 'seekTo': if (own) { pb!.seekFraction(Number(args?.[0])); return Promise.resolve(); } break;
      case 'setShuffle': if (own) { pb!.setShuffle(args?.[0] === true); return Promise.resolve(); } break;
      case 'resend': if (own) { pb!.republish(); return Promise.resolve(); } break;
      case 'toggleLike': if (own) { pb!.toggleLike(); return Promise.resolve(); } break;
      case 'appendTracks': pb?.append((args?.[0] ?? []) as never[]); return Promise.resolve();
      case 'playUrl': case 'reloadPlay': if (own) pb!.stop(); break;             // an address was asked for: the site plays it
    }
    return this.inner.call(name, args);
  }
}

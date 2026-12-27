// The link to the Rust engine (src-tauri/src/engine.rs): commands go out, "engine-event" comes back.
export interface EngineEvent {
  status: 'idle' | 'loading' | 'playing' | 'paused' | 'buffering' | 'ended' | 'failed';
  position: number;
  duration: number;
  error: { message: string; permanent: boolean } | null;
}

export interface EnginePort {
  load(url: string, startAt: number, autoplay: boolean): Promise<void>;
  /** The next track starts under the end of the current one and the current one fades out (the engine decides when). Rejects when it cannot: the current track is then untouched. */
  crossfade(url: string, seconds: number): Promise<void>;
  /** The next track of a crossfade is not wanted after all: the current one plays on. False: the next one is already heard, nothing changed. */
  stay(): Promise<boolean>;
  /** The track of this address will be needed soon (only SoundCloud's embedded player has something to get ready, widget.ts). */
  prepare?(url: string): void;
  play(): Promise<void>;
  pause(): Promise<void>;
  seek(seconds: number): Promise<void>;
  volume(v: number): Promise<void>;
  stop(): Promise<void>;
  onEvent(cb: (e: EngineEvent) => void): () => void;
}

const STATUSES = ['idle', 'loading', 'playing', 'paused', 'buffering', 'ended', 'failed'];
export function isEngineEvent(x: unknown): x is EngineEvent {
  if (!x || typeof x !== 'object') return false;
  const o = x as Record<string, unknown>;
  return typeof o.status === 'string' && STATUSES.includes(o.status) && typeof o.position === 'number' && typeof o.duration === 'number';
}

export function tauriEngine(): EnginePort {
  const ask = async (name: string, args: Record<string, unknown> = {}) => {
    const { invoke } = await import('@tauri-apps/api/core');
    return invoke(name, args);
  };
  const call = async (name: string, args: Record<string, unknown> = {}) => { await ask(name, args); };
  return {
    load: (url, startAt, autoplay) => call('engine_load', { url, startAt, autoplay }),
    crossfade: (url, seconds) => call('engine_crossfade', { url, seconds }),
    stay: async () => (await ask('engine_stay')) === true,
    play: () => call('engine_play'),
    pause: () => call('engine_pause'),
    seek: (seconds) => call('engine_seek', { seconds }),
    volume: (volume) => call('engine_volume', { volume }),
    stop: () => call('engine_stop'),
    onEvent(cb) {
      let un: (() => void) | undefined, dead = false;
      import('@tauri-apps/api/event').then(({ listen }) =>
        listen('engine-event', (e) => { if (isEngineEvent(e.payload)) cb(e.payload); }).then((f) => { if (dead) f(); else un = f; }));
      return () => { dead = true; un?.(); };
    },
  };
}

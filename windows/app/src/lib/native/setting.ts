// The app's own player has no on/off setting since 0.8.0 (the old key `sq.native` is no longer read).
import type { KeyValue } from '../store';

// "Smooth transition between tracks" (a crossfade): the number of seconds, 0 = off (the default).
const FADE_KEY = 'sq.crossfade';
export const CROSSFADE_MIN = 1;
export const CROSSFADE_MAX = 12;
export const CROSSFADE_DEFAULT = 5;          // what the switch turns on

export function loadCrossfade(kv: KeyValue): number {
  try {
    const n = Number(kv.get(FADE_KEY));
    if (!Number.isFinite(n) || n < CROSSFADE_MIN) return 0;
    return Math.min(CROSSFADE_MAX, Math.round(n));
  } catch { return 0; }
}
export function saveCrossfade(kv: KeyValue, seconds: number) {
  const n = Number.isFinite(seconds) && seconds >= CROSSFADE_MIN ? Math.min(CROSSFADE_MAX, Math.round(seconds)) : 0;
  try { kv.set(FADE_KEY, String(n)); } catch { /* storage may be unavailable */ }
}

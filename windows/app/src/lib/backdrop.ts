// The numbers behind the living background (Mac: Backdrop.swift, LiveBackdrop.swift, Motion.swift).
import type { EffectsLevel, PresetId } from './design';

/** A deterministic pseudo-random value 0...1 for particle `i`, channel `k` (the same one the Mac drawings use). */
export function rnd(i: number, k: number): number {
  let x = (BigInt(Math.imul(i, 73_856_093) ^ Math.imul(k, 19_349_663)) & 0xffff_ffff_ffff_ffffn) + 0x9e37_79b9_7f4a_7c15n;
  const M = 0xffff_ffff_ffff_ffffn;
  x &= M;
  x = ((x ^ (x >> 30n)) * 0xbf58_476d_1ce4_e5b9n) & M;
  x = ((x ^ (x >> 27n)) * 0x94d0_49bb_1331_11ebn) & M;
  x ^= x >> 31n;
  return Number(x % 10_000n) / 10_000;
}

export type Motion = 'run' | 'paused' | 'still';
/** Animations run only when the person wants them, the system does not ask for less motion, and the window is visible. */
export function motionMode(effects: EffectsLevel, reduceMotion: boolean, hidden: boolean): Motion {
  if (effects === 'off' || reduceMotion) return 'still';
  return hidden ? 'paused' : 'run';
}

/** How many of each kind of piece a look draws; the calm level draws fewer and moves slower. */
export function counts(preset: PresetId, calm: boolean) {
  switch (preset) {
    case 'gothic': return { glyphs: calm ? 6 : 13 };
    case 'cute': return { rising: calm ? 4 : 9 };
    case 'y2k': return { clouds: calm ? 3 : 5, blobs: calm ? 3 : 6, sparkles: calm ? 10 : 22, butterfly: !calm };
    default: return {};
  }
}
export const slowFactor = (calm: boolean) => (calm ? 1.6 : 1);

/** The loudness of the track right now, 0...1: the waveform around the playing position. */
export function pulseLevel(bars: number[], position: number, duration: number): number {
  if (bars.length === 0 || !(duration > 0)) return 0;
  const at = Math.min(bars.length - 1, Math.max(0, Math.floor((position / duration) * bars.length)));
  const around = [bars[Math.max(0, at - 1)], bars[at], bars[Math.min(bars.length - 1, at + 1)]];
  const v = around.reduce((a, b) => a + b, 0) / around.length;
  return Math.min(1, Math.max(0, v));
}

/** How far the gothic and glitch corner flashes light up: only on the loud parts. */
export const flashLevel = (level: number) => Math.max(0, (level - 0.55) / 0.45);

/** The average colour of a small picture (RGBA pixels), for the Classic glow; null if it is all transparent. */
export function averageColor(rgba: Uint8ClampedArray | number[]): [number, number, number] | null {
  let r = 0, g = 0, b = 0, n = 0;
  for (let i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 8) continue;
    r += rgba[i]; g += rgba[i + 1]; b += rgba[i + 2]; n++;
  }
  return n === 0 ? null : [Math.round(r / n), Math.round(g / n), Math.round(b / n)];
}

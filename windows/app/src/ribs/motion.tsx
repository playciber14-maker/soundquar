// What moves on the pages of "На рёбрах" (Mac: Design/Ribs/RibsMotion.swift). Everything endless is a CSS animation of opacity or
// transform: the page is not drawn again, a window that cannot be seen or a page under the player's card moves nothing.
import { useEffect, useState, useSyncExternalStore, type CSSProperties } from 'react';
import { motionMode } from '../lib/backdrop';
import type { PlayerStore } from '../lib/store';
import { hex } from '../lib/design';
import { useHidden, useReduceMotion } from '../ui/LiveBackdrop';
import { useDesign } from '../ui/design';
import { AMBER_LAMP, GREEN_LAMP, RIBS } from './film';
import { seeded } from './pencil';
import { FilmDisc, FilmPicture, useUrl } from './things';
import { kept, place } from './still';

/** `on`: things may move at all. `play`: they move now. `calm`: only the small ones. */
export function useMoves() {
  const { effects } = useDesign(), m = motionMode(effects, useReduceMotion(), useHidden());
  return { on: m !== 'still', play: m === 'run', calm: effects === 'calm' };
}
const state = (play: boolean): CSSProperties => ({ animationPlayState: play ? undefined : 'paused' });

// ---- the garland ----
const mix = (a: number, b: number, t: number) => [16, 8, 0].reduce((o, s) => o | (Math.round(((a >> s) & 255) * (1 - t) + ((b >> s) & 255) * t) << s), 0);
const LAMPS = [RIBS.pencil, AMBER_LAMP, GREEN_LAMP];
const svg = (body: string) => `url("data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="-24 -24 48 48">${body}</svg>`)}")`;
const GLASS = LAMPS.map((c) => svg(`<path d="M-2.200-7.500h4.400v3.500h-4.400z" fill="#071220"/><ellipse rx="3.700" ry="5" fill="${hex(mix(c, 0, 0.45))}"/>`));
const GLOW = LAMPS.map((c) => svg(`<radialGradient id="g"><stop offset="0" stop-color="${hex(c)}" stop-opacity=".75"/><stop offset=".45" stop-color="${hex(c)}" stop-opacity=".24"/><stop offset="1" stop-color="${hex(c)}" stop-opacity="0"/></radialGradient><circle r="19" fill="url(#g)"/><ellipse rx="3.700" ry="5" fill="${hex(mix(c, 0xffffff, 0.25))}"/><ellipse cx="-1" cy="-1.500" rx="1.100" ry="1.800" fill="#fff" fill-opacity=".8"/>`));
/** How deep bulb `i` goes down, how long its turn is and where in it the bulb starts: every bulb in its own time. */
export function twinkle(i: number): { low: number; mid: number; seconds: number; from: number } {
  const r = seeded(i * 7 + 1), low = 0.12 + 0.2 * r(), seconds = 2.4 + 2.4 * r();
  return { low, mid: 0.55 + 0.3 * r(), seconds, from: seconds * r() };
}
/** A bulb of the garland, 48 points with its light; `x`, `y`: its middle. */
export function Bulb({ index, x, y }: { index: number; x: number; y: number }) {
  const { on, play } = useMoves(), t = twinkle(index), n = ((index % 3) + 3) % 3;
  return (
    <span aria-hidden className="pointer-events-none absolute size-12" style={{ left: x - 24, top: y - 24, backgroundImage: GLASS[n] }}>
      <span className={`absolute inset-0 ${on ? 'sq-bulb' : ''}`} style={{ backgroundImage: GLOW[n], ['--low' as string]: t.low.toFixed(2), ['--mid' as string]: t.mid.toFixed(2), animationDuration: `${t.seconds.toFixed(2)}s`, animationDelay: `${(-t.from).toFixed(2)}s`, ...state(play) }} />
    </span>
  );
}

// ---- the raised arm of the Catalog's skeleton ----
const ELBOW = [74, 220] as const, SPARKLER = [102, 14] as const, FRAMES = 8;
function burn(x: CanvasRenderingContext2D, turn: number) {
  const g = x.createRadialGradient(40, 40, 0, 40, 40, 36);
  g.addColorStop(0, 'rgba(255,179,71,.62)'); g.addColorStop(0.5, 'rgba(240,162,28,.2)'); g.addColorStop(1, 'rgba(240,162,28,0)');
  x.fillStyle = g; x.beginPath(); x.arc(40, 40, 36, 0, 2 * Math.PI); x.fill();
  x.lineWidth = 1.5; x.lineCap = 'round';
  for (let i = 0; i < 22; i++) {
    const a = ((i + turn * 0.37) / 22) * 2 * Math.PI, l = 7 + (((i + turn * 3) * 7) % 5) * 4;
    x.strokeStyle = i % 3 === 0 ? '#ffe9b0' : hex(RIBS.amber);
    x.beginPath(); x.moveTo(40 + 4 * Math.cos(a), 40 + 4 * Math.sin(a)); x.lineTo(40 + (4 + l) * Math.cos(a), 40 + (4 + l) * Math.sin(a)); x.stroke();
  }
  x.fillStyle = '#fff6dc'; x.beginPath(); x.arc(40, 40, 3, 0, 2 * Math.PI); x.fill();
}
/** The burning end of a sparkler: eight pictures in a row, made once, ten of them in a second. */
function Sparkler({ k }: { k: number }) {
  const { on, play, calm } = useMoves(), s = 80 * k;
  const url = useUrl('sparkler', () => kept('sparkler', async () => {
    const c = document.createElement('canvas'); c.width = 160 * FRAMES; c.height = 160;
    const x = c.getContext('2d')!;
    for (let n = 0; n < FRAMES; n++) { x.setTransform(2, 0, 0, 2, 160 * n, 0); burn(x, n); }
    return c;
  }));
  return (
    <span className="absolute block overflow-hidden" style={{ left: (SPARKLER[0] - 40) * k, top: (SPARKLER[1] - 40) * k, width: s, height: s }}>
      {url && <span className={`block h-full ${on && !calm ? 'sq-burn' : ''}`} style={{ width: s * FRAMES, background: `url(${url}) 0 0 / 100% 100%`, ...state(play) }} />}
    </span>
  );
}
let waved = -1e9;
/** It waves when the page is opened, but not every time one passes by. `k`: points of the page for one of the film. */
export function WavingArm({ dressed, k }: { dressed: boolean; k: number }) {
  const { play, calm } = useMoves(), [wave, setWave] = useState(false), a = place('skeleton-arm'), w = place('skeleton-spark');
  useEffect(() => {
    if (!play || calm || performance.now() - waved < 60_000) return;
    waved = performance.now(); setWave(true);
  }, []);                                                                     // eslint-disable-line react-hooks/exhaustive-deps
  const at = (b: typeof a): CSSProperties => ({ position: 'absolute', left: b.x * k, top: b.y * k, width: b.w * k, height: b.h * k });
  return (
    <span aria-hidden className={`pointer-events-none absolute inset-0 ${wave ? 'sq-wave' : ''}`} style={{ transformOrigin: `${ELBOW[0] * k}px ${ELBOW[1] * k}px`, ...state(play) }}>
      <FilmPicture names={['skeleton-arm']} look="light" at={a.w * k} style={at(a)} />
      {dressed && <><FilmPicture names={['skeleton-spark']} look="light" at={w.w * k} style={at(w)} /><Sparkler k={k} /></>}
    </span>
  );
}

// ---- the playlist's record ----
/** The record in the big envelope: while its playlist plays it is in colour and turns with the music, 12 seconds a turn. */
export function PlaylistRecord({ url, seed, size, lit, clock }: { url: string | null; seed: number; size: number; lit: boolean; clock: PlayerStore }) {
  const { on, play, calm } = useMoves(), playing = useSyncExternalStore(clock.subscribeClock, () => clock.getClock().playing);
  return <span className={`block ${lit && on && !calm ? 'sq-record-turns' : ''}`} style={{ width: size, height: size, ...state(play && playing) }}><FilmDisc url={url} seed={seed} size={size} lit={lit} /></span>;
}

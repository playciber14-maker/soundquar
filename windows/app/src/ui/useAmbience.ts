import { useEffect, useState } from 'react';
import { averageColor, flashLevel, motionMode, pulseLevel } from '../lib/backdrop';
import type { PlayerStore } from '../lib/store';
import { artworkSized } from '../lib/models';
import { useDesign } from './design';
import { useHidden, useReduceMotion } from './LiveBackdrop';
import { isPlain } from '../lib/design';

/** Writes the loudness of the playing track into --sq-pulse (and --sq-flash for the corner flashes) about 10 times a second.
 *  The page itself is not redrawn: only CSS variables change. */
export function useMusicPulse(store: PlayerStore, waveformFor: (trackUrl: string) => Promise<number[]>) {
  const { effects, preset } = useDesign();
  const reduce = useReduceMotion(), hidden = useHidden();
  const mode = preset === 'ribs' || isPlain(preset) ? 'off' : motionMode(effects, reduce, hidden);      // nothing glows on the light table and on a plain colour
  useEffect(() => {
    const root = document.documentElement;
    const set = (level: number) => { root.style.setProperty('--sq-pulse', level.toFixed(3)); root.style.setProperty('--sq-flash', flashLevel(level).toFixed(3)); };
    if (mode !== 'run') { set(0); return; }
    let bars: number[] = [], url = '', dead = false;
    const sync = () => {
      const v = store.getView();
      const u = v.hasTrack ? v.track.url : '';
      if (u === url) return;
      url = u; bars = [];
      if (u) waveformFor(u).then((b) => { if (!dead && url === u) bars = b; }).catch(() => undefined);
    };
    sync();
    const off = store.subscribeView(sync);
    const timer = setInterval(() => {
      const c = store.getClock();
      if (!c.playing) { set(0); return; }
      const pos = c.position + Math.max(0, (Date.now() - c.at) / 1000);
      set(pulseLevel(bars, pos, c.duration));
    }, 100);
    return () => { dead = true; off(); clearInterval(timer); set(0); };
  }, [store, waveformFor, mode]);
}

/** The playing cover's average colour as "r,g,b" for the Classic glow. Null when the picture cannot be read (no CORS). */
export function useCoverTint(artwork: string): string | null {
  const [tint, setTint] = useState<string | null>(null);
  useEffect(() => {
    setTint(null);
    const src = artworkSized(artwork || null, 't200x200');
    if (!src) return;
    let dead = false;
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      try {
        const c = document.createElement('canvas'); c.width = c.height = 16;
        const g = c.getContext('2d');
        if (!g) return;
        g.drawImage(img, 0, 0, 16, 16);
        const avg = averageColor(g.getImageData(0, 0, 16, 16).data);
        if (!dead && avg) setTint(avg.join(','));
      } catch { /* a picture without CORS cannot be read: the glow keeps its own colour */ }
    };
    img.src = src;
    return () => { dead = true; };
  }, [artwork]);
  return tint;
}

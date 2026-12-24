import { useEffect, useRef, useState } from 'react';

/** The track's waveform as bars; the played part is in the accent colour. */
export function WaveBars({ bars, progress, height = 32 }: { bars: number[]; progress: number; height?: number }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const [w, setW] = useState(0);
  useEffect(() => {
    const el = ref.current?.parentElement;
    if (!el) return;
    const ro = new ResizeObserver(() => setW(el.clientWidth));
    ro.observe(el); setW(el.clientWidth);
    return () => ro.disconnect();
  }, []);
  useEffect(() => {
    const c = ref.current;
    if (!c || w <= 0) return;
    const dpr = window.devicePixelRatio || 1, h = height;
    if (c.width !== Math.round(w * dpr) || c.height !== Math.round(h * dpr)) { c.width = Math.round(w * dpr); c.height = Math.round(h * dpr); }
    const g = c.getContext('2d');
    if (!g) return;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.clearRect(0, 0, w, h);
    const n = bars.length, step = w / n, bw = Math.max(1, step - 1.5);
    const style = getComputedStyle(c);
    const on = style.getPropertyValue('--color-accent').trim() || '#b44cf0', rest = style.getPropertyValue('--color-fade').trim() || '#ffffff';
    for (let i = 0; i < n; i++) {
      const bh = Math.max(3, bars[i] * (h - 2));
      const played = (i + 0.5) / n <= progress;
      g.fillStyle = played ? on : rest; g.globalAlpha = played ? 1 : 0.22;       // black on the light looks, white on the dark ones
      g.beginPath();
      g.roundRect(i * step, (h - bh) / 2, bw, bh, Math.min(1.5, bw / 2));
      g.fill();
    }
  }, [bars, progress, w, height]);
  return <canvas ref={ref} aria-hidden className="absolute inset-0 w-full" style={{ width: '100%', height }} />;
}

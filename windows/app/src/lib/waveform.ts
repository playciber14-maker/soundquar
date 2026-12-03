// A track's waveform from SoundCloud (wave.sndcdn.com JSON: width, height, samples), reduced to a number
// of bars between 0 and 1 for drawing (Mac: Waveform.swift).
import type { ApiClient } from './api';
import { parseTrack } from './models';

/** `bars` values in 0...1. Each bar is the loudest sample of its slice, divided by the file's height. */
export function reduceWaveform(samples: number[], height: number, bars: number): number[] {
  if (bars <= 0 || samples.length === 0) return [];
  const h = height > 0 ? height : Math.max(...samples, 1);
  const out: number[] = [];
  for (let i = 0; i < bars; i++) {
    const a = Math.floor((i * samples.length) / bars);
    const b = Math.max(a + 1, Math.floor(((i + 1) * samples.length) / bars));
    let peak = 0;
    for (let k = a; k < Math.min(b, samples.length); k++) if (samples[k] > peak) peak = samples[k];
    out.push(Math.min(1, Math.max(0, peak / Math.max(1, h))));
  }
  return out;
}

/** Reads a wave file's JSON text into bars; [] when it is not what we expect. */
export function parseWaveform(text: string, bars: number): number[] {
  try {
    const j = JSON.parse(text) as { samples?: unknown; height?: unknown };
    if (!Array.isArray(j.samples) || j.samples.length === 0 || !j.samples.every((x) => typeof x === 'number' && Number.isFinite(x))) return [];
    return reduceWaveform(j.samples as number[], typeof j.height === 'number' ? j.height : 0, bars);
  } catch { return []; }
}

/** Finds the playing track's waveform: address of the track page → track → waveform file. Remembered for the session. */
export class WaveformService {
  private cache = new Map<string, number[]>();
  private inflight = new Map<string, Promise<number[]>>();
  constructor(private api: ApiClient, private bars = 180) {}

  get(trackUrl: string): Promise<number[]> {
    const c = this.cache.get(trackUrl);
    if (c) return Promise.resolve(c);
    const running = this.inflight.get(trackUrl);
    if (running) return running;
    const p = this.fetch(trackUrl).then((r) => { if (r.length) this.cache.set(trackUrl, r); return r; }, () => [] as number[])
      .finally(() => this.inflight.delete(trackUrl));
    this.inflight.set(trackUrl, p);
    return p;
  }

  private async fetch(trackUrl: string): Promise<number[]> {
    const q = encodeURIComponent(trackUrl);
    const json = await this.api.json<unknown>(`/resolve?url=${q}`);
    const t = parseTrack(json);
    if (!t || !t.waveformUrl) return [];
    return parseWaveform(await this.api.get(t.waveformUrl), this.bars);
  }
}

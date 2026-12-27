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

export interface WaveFile { samples: number[]; height: number }
/** Reads a wave file's JSON text; null when it is not what we expect. */
export function readWaveFile(text: string): WaveFile | null {
  try {
    const j = JSON.parse(text) as { samples?: unknown; height?: unknown };
    if (!Array.isArray(j.samples) || j.samples.length === 0 || !j.samples.every((x) => typeof x === 'number' && Number.isFinite(x))) return null;
    return { samples: j.samples as number[], height: typeof j.height === 'number' ? j.height : 0 };
  } catch { return null; }
}
/** The same as bars; [] when it is not what we expect. */
export function parseWaveform(text: string, bars: number): number[] {
  const f = readWaveFile(text);
  return f ? reduceWaveform(f.samples, f.height, bars) : [];
}

/** Finds the playing track's waveform: address of the track page → track → waveform file. Remembered for the session. */
export class WaveformService {
  private files = new Map<string, WaveFile>();
  private bars_ = new Map<string, number[]>();
  private inflight = new Map<string, Promise<WaveFile | null>>();
  constructor(private api: ApiClient, private bars = 180) {}

  /** `bars` values, for the small waves of the app. */
  async get(trackUrl: string): Promise<number[]> {
    const c = this.bars_.get(trackUrl);
    if (c) return c;
    const f = await this.file(trackUrl);
    if (!f) return [];
    const r = this.bars_.get(trackUrl) ?? reduceWaveform(f.samples, f.height, this.bars);
    this.bars_.set(trackUrl, r);
    return r;
  }
  /** Every value SoundCloud has (usually 1800), 0...1: the tape of the big screen. `known`: the address of the wave file, when the track's data has it. */
  async all(trackUrl: string, known: string | null = null): Promise<number[]> {
    const f = await this.file(trackUrl, known);
    return f ? reduceWaveform(f.samples, f.height, f.samples.length) : [];
  }

  private file(trackUrl: string, known: string | null = null): Promise<WaveFile | null> {
    const c = this.files.get(trackUrl);
    if (c) return Promise.resolve(c);
    const running = this.inflight.get(trackUrl);
    if (running) return running;
    const p = this.fetch(trackUrl, known).then((f) => { if (f) this.files.set(trackUrl, f); return f; }, () => null)
      .finally(() => this.inflight.delete(trackUrl));
    this.inflight.set(trackUrl, p);
    return p;
  }

  private async fetch(trackUrl: string, known: string | null): Promise<WaveFile | null> {
    const url = known ?? parseTrack(await this.api.json<unknown>(`/resolve?url=${encodeURIComponent(trackUrl)}`))?.waveformUrl;
    return url ? readWaveFile(await this.api.get(url)) : null;
  }
}

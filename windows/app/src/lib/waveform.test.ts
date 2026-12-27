import { describe, expect, test } from 'vitest';
import { ApiClient } from './api';
import { WaveformService, parseWaveform, reduceWaveform } from './waveform';
import type { Transport } from './store';

describe('reduce', () => {
  test('peak of each slice divided by the height', () => {
    expect(reduceWaveform([10, 20, 30, 40], 40, 2)).toEqual([0.5, 1]);
    expect(reduceWaveform([5, 0, 0, 0], 10, 4)).toEqual([0.5, 0, 0, 0]);
  });
  test('more bars than samples repeats samples; empty input gives nothing', () => {
    expect(reduceWaveform([10, 20], 20, 4)).toEqual([0.5, 0.5, 1, 1]);
    expect(reduceWaveform([], 10, 5)).toEqual([]);
    expect(reduceWaveform([1], 10, 0)).toEqual([]);
  });
  test('values stay in 0...1; a missing height uses the loudest sample', () => {
    expect(reduceWaveform([100, 200], 50, 2)).toEqual([1, 1]);
    expect(reduceWaveform([-5, 10], 0, 2)).toEqual([0, 1]);
  });
  test('1800 samples to 180 bars', () => {
    const r = reduceWaveform(Array.from({ length: 1800 }, (_, i) => i % 140), 140, 180);
    expect(r.length).toBe(180);
    expect(r.every((x) => x >= 0 && x <= 1)).toBe(true);
  });
});

describe('parse', () => {
  test('reads the wave file', () => {
    expect(parseWaveform(JSON.stringify({ width: 4, height: 10, samples: [10, 5, 0, 10] }), 2)).toEqual([1, 1]);
  });
  test('anything else is empty', () => {
    for (const bad of ['', 'x', '{}', '{"samples":[]}', '{"samples":["a"]}', '{"samples":null}', 'null', '[1,2]']) expect(parseWaveform(bad, 4), bad).toEqual([]);
  });
});

class Fake implements Transport {
  calls: string[] = [];
  private cbs = new Set<(m: unknown) => void>();
  constructor(private answer: (t: string) => string | { error: string }) {}
  call(_n: string, a?: unknown[]) {
    const [id, t] = a as [string, string]; this.calls.push(t);
    queueMicrotask(() => { const r = this.answer(t); this.cbs.forEach((c) => c(typeof r === 'string' ? { apiResult: id, i: 0, n: 1, data: r } : { apiResult: id, error: r.error })); });
    return Promise.resolve();
  }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
}

describe('service', () => {
  const answer = (t: string) => t.startsWith('/resolve')
    ? JSON.stringify({ id: 1, kind: 'track', waveform_url: 'https://wave.sndcdn.com/abc.json' })
    : JSON.stringify({ height: 10, samples: [10, 5, 10, 5] });
  test('resolves the track, loads the wave once, and remembers it', async () => {
    const f = new Fake(answer);
    const w = new WaveformService(new ApiClient(f, { sleep: () => Promise.resolve() }), 2);
    const [a, b] = await Promise.all([w.get('https://soundcloud.com/a/b'), w.get('https://soundcloud.com/a/b')]);
    expect(a).toEqual([1, 1]);
    expect(b).toEqual(a);
    expect(await w.get('https://soundcloud.com/a/b')).toEqual([1, 1]);
    expect(f.calls.length).toBe(2);
    expect(f.calls[0]).toBe('/resolve?url=https%3A%2F%2Fsoundcloud.com%2Fa%2Fb');
    expect(f.calls[1]).toBe('https://wave.sndcdn.com/abc.json');
  });
  test('the tape gets every value, from the same file as the small waves; a known address saves the first question', async () => {
    const f = new Fake(answer), w = new WaveformService(new ApiClient(f, { sleep: () => Promise.resolve() }), 2);
    const [a, b] = await Promise.all([w.all('https://soundcloud.com/a/b', 'https://wave.sndcdn.com/abc.json'), w.get('https://soundcloud.com/a/b')]);
    expect(a).toEqual([1, 0.5, 1, 0.5]); expect(b).toEqual([1, 1]);
    expect(f.calls).toEqual(['https://wave.sndcdn.com/abc.json']);
    expect(await w.all('https://soundcloud.com/a/b')).toEqual(a); expect(f.calls).toHaveLength(1);
  });
  test('a failure gives no bars and is not remembered', async () => {
    let fail = true;
    const f = new Fake((t) => (fail ? { error: 'http_500' } : answer(t)));
    const w = new WaveformService(new ApiClient(f, { sleep: () => Promise.resolve() }), 2);
    expect(await w.get('https://soundcloud.com/x/y')).toEqual([]);
    fail = false;
    expect(await w.get('https://soundcloud.com/x/y')).toEqual([1, 1]);
  });
  test('a track without a waveform gives no bars', async () => {
    const w = new WaveformService(new ApiClient(new Fake(() => JSON.stringify({ id: 1 })), { sleep: () => Promise.resolve() }), 2);
    expect(await w.get('https://soundcloud.com/x/y')).toEqual([]);
  });
});

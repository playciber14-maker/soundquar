import { describe, expect, test } from 'vitest';
import { mediaInfoOf, mediaKey, type MediaInfo } from './media';
import type { ClockState, PlayerView } from './store';
import { EMPTY_STATE } from './player';

const view = (o: Partial<PlayerView['track']> = {}, has = true): PlayerView => {
  const { position: _p, ...rest } = EMPTY_STATE;
  return { track: { ...rest, title: 'Song', artist: 'Art', artwork: 'https://i1.sndcdn.com/artworks-x-large.jpg', duration: 200, playing: true, ...o }, hasTrack: has, skipping: false, starting: false, notice: null, volume: 1, muted: false, shuffleWanted: false, repeatWanted: 'off', queueOpen: false };
};
const clock = (o: Partial<ClockState> = {}): ClockState => ({ position: 30, at: 10_000, duration: 200, playing: true, ...o });

describe('mediaInfoOf', () => {
  test('carries the track, a bigger cover, and the position counted up to now', () => {
    const i = mediaInfoOf(view(), clock(), 15_000);
    expect(i).toMatchObject({ title: 'Song', artist: 'Art', duration: 200, playing: true });
    expect(i.cover).toContain('t500x500');
    expect(i.position).toBe(35);
  });
  test('paused time does not run; the position stays inside the track', () => {
    expect(mediaInfoOf(view({ playing: false }), clock({ playing: false }), 99_000).position).toBe(30);
    expect(mediaInfoOf(view(), clock({ position: 199 }), 90_000).position).toBe(200);
  });
  test('no track gives an empty panel', () => {
    expect(mediaInfoOf(view({}, false), clock(), 0)).toEqual({ title: '', artist: '', cover: '', duration: 0, position: 0, playing: false });
  });
});

describe('mediaKey', () => {
  const base: MediaInfo = { title: 'S', artist: 'A', cover: 'c', duration: 100, position: 1, playing: true };
  test('ignores the passing time, notices a new track or a pause', () => {
    expect(mediaKey({ ...base, position: 50 })).toBe(mediaKey(base));
    expect(mediaKey({ ...base, title: 'T' })).not.toBe(mediaKey(base));
    expect(mediaKey({ ...base, playing: false })).not.toBe(mediaKey(base));
  });
});

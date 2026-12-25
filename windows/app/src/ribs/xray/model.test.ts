import { describe, expect, test } from 'vitest';
import { XRayModel, filmPlaces, heights, stretch, sweepFraction, vertebrae } from './model';
import parts from './parts.json';
import { SCENE, SCENES, recordPose, scenePose, sceneSet, PART_FLOATS } from './pose';

const atlas = parts.parts;
const run = (m: XRayModel, s: number) => { for (let i = 0; i < Math.round(s * 60); i++) m.step(1 / 60); };
const table = () => { const m = new XRayModel(true, true); m.setDuration(217); return m; };
const bars = Array.from({ length: 200 }, (_, i) => 0.6 + 0.4 * Math.sin(i / 9));

describe('the spine', () => {
  test('one vertebra is four seconds, never fewer than 24 or more than 72', () => {
    expect(vertebrae(217)).toBe(54); expect(vertebrae(60)).toBe(24); expect(vertebrae(5)).toBe(24); expect(vertebrae(5400)).toBe(72); expect(vertebrae(0)).toBe(54);
  });
  test('heights: the loudest is 1, unknown loudness is an even low spine', () => {
    const h = heights(bars, 54);
    expect(h).toHaveLength(54); expect(Math.max(...h)).toBe(1);
    expect(heights([], 10)).toEqual(new Array(10).fill(0.3)); expect(heights([0, 0, 0], 4)).toEqual([0.3, 0.3, 0.3, 0.3]); expect(heights([1, 1], 40)).toHaveLength(40);
  });
  test('stretching keeps the order and the range', () => {
    const s = stretch(bars);
    expect(Math.max(...s)).toBeCloseTo(1); expect(Math.min(...s)).toBeGreaterThanOrEqual(0.07); expect(stretch([1, 2])).toEqual([1, 2]); expect(stretch(new Array(20).fill(0))).toEqual(new Array(20).fill(0));
  });
  test('the played part is lit, a new track puts it out', () => {
    const m = table(); m.report(108.5); run(m, 1);
    expect(m.spine.lit.filter((v) => v > 0.9)).toHaveLength(27);
    m.newTrack(); run(m, 1.5);
    expect(m.spine.lit.filter((v) => v > 0.1)).toHaveLength(0);
  });
  test('small differences are made up smoothly, a jump moves at once', () => {
    const m = table(); m.report(50); expect(m.t).toBe(50);
    m.report(50.4); expect(m.t).toBeCloseTo(50.08); m.report(120); expect(m.t).toBe(120);
  });
  test('seeking stays inside the track', () => { const m = table(); m.scrub(2); expect(m.t).toBeCloseTo(216.95); m.scrub(-1); expect(m.t).toBe(0); expect(m.fraction).toBe(0); });
  test('a press sends a wave that dies out; not in the calm and still modes', () => {
    const m = table(); run(m, 2); m.strike(0.5, -420); expect(m.quick).toBe(true);
    run(m, 0.1); expect(m.spine.y.some((v) => Math.abs(v) > 0.5)).toBe(true);
    run(m, 6); expect(m.spine.y.every((v) => Math.abs(v) < 0.05)).toBe(true);
    m.motion = 'calm'; m.strike(0.5, -420); expect(m.spine.vy.every((v) => Math.abs(v) < 1)).toBe(true);
  });
  test('another number of vertebrae keeps the place', () => { const m = table(); m.report(108.5); run(m, 1); m.fixedVertebrae = 30; run(m, 0.5); expect(m.spine.n).toBe(30); expect(m.spine.lit.filter((v) => v > 0.9)).toHaveLength(15); });
  test('the song stops at its end and does not run on pause', () => {
    const m = table(); m.report(216); m.setPlaying(true); run(m, 3); expect(m.t).toBe(217);
    m.setPlaying(false); m.report(10); run(m, 2); expect(m.t).toBe(10);
  });
  test('the numbers for the shader: 8 per vertebra, all finite', () => {
    const m = table(); m.setBars(bars); m.setPlaying(true); run(m, 2);
    const d = new Float32Array(m.spine.n * 8); m.spineData(d); expect([...d].every(Number.isFinite)).toBe(true);
  });
});

describe('the record and the garland', () => {
  test('lamps come on with the music and go out on pause; the ribs breathe only while it plays', () => {
    const m = table(); m.setBars(bars); m.setPlaying(true); run(m, 3);
    expect(m.lamps).toHaveLength(18); expect(m.lamps.filter((l) => l.b > 0.05).length).toBe(18); expect(m.ribs.some((r) => Math.abs(r) > 0.002)).toBe(true);
    m.setPlaying(false); run(m, 6);
    expect(m.lamps.every((l) => l.b < 0.01)).toBe(true); expect(m.ribs.every((r) => Math.abs(r) < 0.001)).toBe(true);
  });
  test('still: nothing moves, the lamps shine evenly', () => {
    const m = table(); m.motion = 'still'; m.setPlaying(true); m.settle(5);
    expect(m.ribs.every((r) => Math.abs(r) === 0)).toBe(true); expect(m.toys.every((r) => r === 0)).toBe(true); expect(m.lamps.every((l) => Math.abs(l.b - 0.8) < 0.02)).toBe(true); expect(m.t).toBe(0);
  });
  test('a liked track has a beating heart', () => { const m = table(); m.setPlaying(true); run(m, 2); expect(m.heart).toBeCloseTo(0); m.liked = true; run(m, 2); expect(m.heart).toBeGreaterThan(0.3); });
});

describe('films', () => {
  test('they never leave the table, whatever pictures come together', () => {
    for (const ny of [true, false]) { const s = sceneSet(ny); for (let i = 0; i < s.length; i++) { const four = [0, 1, 2, 3].map((k) => s[(i + k) % s.length]), x = filmPlaces(four); expect(x[0]).toBe(476); expect(x[3] + SCENE[four[3]].w).toBeLessThanOrEqual(1256.001); } }
    expect(filmPlaces([])).toEqual([]);
  });
  test('the next track moves over and keeps its picture, the played one flies away, a new one drops in', () => {
    const m = table(); run(m, 2); m.setFilms(['a', 'b', 'c', 'd']); run(m, 3);
    const b = m.films.find((f) => f.key === 'b')!.scene;
    expect(new Set(m.films.map((f) => f.scene)).size).toBe(4);
    m.setFilms(['b', 'c', 'd', 'e']); expect(m.films.find((f) => f.key === 'a')!.gone).toBe(true); run(m, 3);
    expect(m.films.map((f) => f.key).sort()).toEqual(['b', 'c', 'd', 'e']); expect(m.films.find((f) => f.key === 'b')!.scene).toBe(b); expect(m.films.every((f) => Math.abs(f.y) < 1 && f.op > 0.9)).toBe(true);
  });
  test('the same track twice in the queue is two films (their keys differ), an empty queue is no films', () => { const m = table(); run(m, 2); m.setFilms(['q1', 'q2']); run(m, 2); expect(m.films).toHaveLength(2); m.setFilms([]); run(m, 3); expect(m.films).toHaveLength(0); });
  test('without the outfit the skate is not there', () => { const m = table(); m.newYear = false; run(m, 2); m.setFilms(['a', 'b', 'c', 'd']); expect(m.films.map((f) => f.scene)).not.toContain('skate'); });
  test('a hovered film makes its gesture and the table comes to rest later', () => { const m = table(); run(m, 2); m.setFilms(['a', 'b']); run(m, 3); m.hoverFilm('a'); expect(m.quick).toBe(true); expect(m.scenes.hand.g).toBe(0); m.hoverFilm(null); run(m, 12); expect(m.quick).toBe(false); });
});

describe('skeletons', () => {
  test('every bone is in the atlas, and a gesture ends exactly where it began', () => {
    for (const ny of [true, false]) {
      const r = recordPose(atlas, new Array(9).fill(0.02), new Array(10).fill(0.1), 0.5, ny);
      expect(r.missing).toEqual([]); expect(r.data.length % PART_FLOATS).toBe(0); expect(r.data.every(Number.isFinite)).toBe(true);
      for (const s of SCENES) {
        const a = scenePose(s, atlas, 0, 0, ny), b = scenePose(s, atlas, SCENE[s].dur, 0, ny);
        const moves = [0.2, 0.3, 0.5].some((k) => scenePose(s, atlas, SCENE[s].dur * k, 0, ny).data.some((v, i) => Math.abs(v - a.data[i]) > 0.01));
        expect(a.missing).toEqual([]); a.data.forEach((v, i) => expect(b.data[i]).toBeCloseTo(v, 3)); expect(moves).toBe(true);
      }
    }
  });
});

describe('another track comes', () => {
  const lit = (m: XRayModel, a: number, b: number) => { const n = m.spine.n; return m.spine.lit.filter((v, j) => (j + 0.5) / n > a && (j + 0.5) / n < b && v > 0.5).length; };
  test('behind the beam the new song, before it the end of the old one', () => {
    const m = table(); m.setBars(bars); m.report(200); run(m, 1);
    const old = [...m.spine.amp];
    m.beginSweep(); m.newTrack(); m.setBars(bars.map((v) => 1.2 - v)); m.report(0);
    m.sweepTo(0.5, 3); run(m, 1.2);
    expect(lit(m, 0.08, 0.5)).toBe(0);
    expect(lit(m, 0.5, 0.9)).toBeGreaterThan(20);
    const n = m.spine.n, k = Math.floor(n * 0.8);
    expect(m.spine.amp[k]).toBeCloseTo(old[k], 2);
    expect(Math.abs(m.spine.amp.slice(2, n >> 1).reduce((x, v, i) => x + Math.abs(v - old[i + 2]), 0))).toBeGreaterThan(1);
    expect(m.quick).toBe(true);
    m.sweepTo(1, 6); run(m, 1.2);
    expect(m.sweep).toBe(null); expect(lit(m, 0.08, 1)).toBe(0);
  });
  test('the old song goes on to its end meanwhile', () => {
    const m = table(); m.report(205); run(m, 1);
    m.beginSweep(); m.newTrack();
    expect(sweepFraction(m.sweep!)).toBeCloseTo(205 / 217, 3);
    m.sweepTo(0.4, 6); expect(sweepFraction(m.sweep!)).toBeCloseTo(211 / 217, 3);
    m.sweepTo(0.9, 40); expect(sweepFraction(m.sweep!)).toBe(1);
  });
  test('a still table and an unknown song have no beam', () => {
    const m = table(); m.motion = 'still'; m.beginSweep(); expect(m.sweep).toBe(null);
    const e = new XRayModel(true, true); e.beginSweep(); expect(e.sweep).toBe(null);
  });
});

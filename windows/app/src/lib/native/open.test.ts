import { describe, expect, test } from 'vitest';
import { batchesAfter, leadingKnown, makeResolver, openedFromList, openedFromResolve, resolvePath } from './open';

const trackJson = (id: number) => ({ id, kind: 'track', title: `Song ${id}`, duration: 1000, permalink_url: `https://soundcloud.com/a/s${id}`, user: { id: 5, username: 'A' } });

describe('opening an address or a playlist (0.8.0)', () => {
  test('a resolved track is a list of one', () => {
    const o = openedFromResolve(trackJson(7));
    expect(o?.ids).toEqual([7]);
    expect(o?.full.map((t) => t.title)).toEqual(['Song 7']);
  });
  test('a resolved playlist keeps its order; bare ids are kept to load later; repeats are dropped', () => {
    const o = openedFromResolve({ kind: 'playlist', tracks: [trackJson(1), { id: 2 }, trackJson(3), { id: 1 }, { nope: true }] });
    expect(o?.ids).toEqual([1, 2, 3]);
    expect(o?.full.map((t) => t.id)).toEqual([1, 3]);
  });
  test('a profile, a page or garbage is not playable', () => {
    for (const j of [{ kind: 'user', id: 1 }, { kind: 'playlist', tracks: [] }, null, 'x', [], { kind: 'track' }]) expect(openedFromResolve(j)).toBeNull();
    expect(openedFromList({ title: 'no tracks' })).toBeNull();
  });
  test('the start is the known tracks from the top, up to the first unknown one', () => {
    const o = openedFromList({ tracks: [trackJson(1), trackJson(2), { id: 3 }, trackJson(4)] })!;
    expect(leadingKnown(o).map((t) => t.id)).toEqual([1, 2]);
    expect(batchesAfter(o, leadingKnown(o))).toEqual([[3, 4]]);
    expect(batchesAfter({ ids: Array.from({ length: 101 }, (_, i) => i), full: [] }, []).map((b) => b.length)).toEqual([50, 50, 1]);
  });
  test('the address goes to /resolve encoded, so nothing of it can change the request', () => {
    expect(resolvePath('https://soundcloud.com/a/b?in=x&y=1#z')).toBe('/resolve?url=https%3A%2F%2Fsoundcloud.com%2Fa%2Fb%3Fin%3Dx%26y%3D1%23z');
  });
  test('the real resolver asks the site API and the data calls', async () => {
    const asked: string[] = [];
    const r = makeResolver(
      { json: async <T,>(p: string) => { asked.push(p); return trackJson(9) as T; } },
      { playlist: async (id, sys) => { asked.push(`playlist ${id} ${sys}`); return { tracks: [{ id: 4 }] }; }, tracks: async (ids) => { asked.push(`tracks ${ids}`); return []; } },
    );
    expect((await r.byUrl('https://soundcloud.com/a/s9'))?.ids).toEqual([9]);
    expect((await r.playlist('77', false))?.ids).toEqual([4]);
    await r.tracks([4]);
    expect(asked).toEqual([resolvePath('https://soundcloud.com/a/s9'), 'playlist 77 false', 'tracks 4']);
  });
});

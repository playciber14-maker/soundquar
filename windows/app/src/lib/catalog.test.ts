import { describe, expect, test } from 'vitest';
import {
  chartFor, deeperPick, parseCatalogPlaylist, parseMixedSelections, personalMixes, pickShowcase, shuffled, tasteMatches,
} from './catalog';
import { genreKey, OTHER_NAME, type GenreFingerprint } from './genres';
import { parseTrack } from './models';

const chartJSON = (genre: string, ids: number[]) => ({
  kind: 'system-playlist', urn: `soundcloud:system-playlists:trending-by-genre:${genreKey(genre)}`, title: genre, short_title: genre,
  tracks: ids.map((id) => ({ id, kind: 'track' })), permalink_url: 'https://soundcloud.com/discover/sets/x',
});
const selections = [
  { title: 'Curated by SoundCloud', urn: 's1', items: { collection: [
    { kind: 'playlist', id: 11, title: 'Late night', track_count: 20, likes_count: 67, user: { username: 'SoundCloud' }, permalink_url: 'https://soundcloud.com/a/sets/b' },
    { kind: 'playlist', title: 'no id, skipped' }] } },
  { title: 'Editors Picks', urn: 's2', items: { collection: [{ kind: 'playlist', id: 12, title: 'Pick', set_type: 'album' }] } },
  { title: 'Empty', urn: 's3', items: { collection: [] } },
  { title: 'Trending by genre', urn: 's4', items: { collection: [
    chartJSON('Hip Hop', [1, 2, 3]), chartJSON('R&B', [4]), chartJSON('Dubstep', [5, 6]), chartJSON('All Genres', [7]), chartJSON('Hip Hop', [9])] } },
];

describe('/mixed-selections', () => {
  const parsed = parseMixedSelections(selections);
  test('shelves keep the site order; empty ones and items without id are dropped', () => {
    expect(parsed.sections.map((s) => s.title)).toEqual(['Curated by SoundCloud', 'Editors Picks']);
    expect(parsed.sections[0].items.length).toBe(1);
    expect(parsed.sections[0].items[0]).toMatchObject({ likes: 67, trackCount: 20, subtitle: 'SoundCloud', id: '11' });
    expect(parsed.sections[1].items[0].isAlbum).toBe(true);
  });
  test('genre charts are pulled out, duplicates dropped', () => {
    expect(parsed.charts.map((c) => c.genre)).toEqual(['Hip Hop', 'R&B', 'Dubstep', 'All Genres']);
    expect(parsed.charts[0].trackIds).toEqual([1, 2, 3]);
    expect(parsed.charts[0].isSystem).toBe(true);
  });
  test('showcase: Editors Picks, else the first shelf', () => {
    expect(pickShowcase(parsed.sections)?.title).toBe('Pick');
    expect(pickShowcase([parsed.sections[0]])?.title).toBe('Late night');
    expect(pickShowcase([])).toBe(null);
  });
  test('tolerates garbage', () => {
    expect(parseMixedSelections([null, 'x', 5, {}, { items: 5 }, { items: { collection: 'no' } }])).toEqual({ sections: [], charts: [] });
    expect(parseCatalogPlaylist({ kind: 'system-playlist' })).toBe(null);
    expect(parseCatalogPlaylist(null)).toBe(null);
  });
  test('a chart named by title when it has no short title; artwork prefers calculated', () => {
    const c = parseCatalogPlaylist({ kind: 'system-playlist', urn: 'x:trending-by-genre:y', title: 'Title', short_title: '  ', calculated_artwork_url: 'https://i1.sndcdn.com/c.jpg', artwork_url: 'https://i1.sndcdn.com/a.jpg' })!;
    expect(c.genre).toBe('Title');
    expect(c.artworkUrl).toBe('https://i1.sndcdn.com/c.jpg');
  });
});

describe('your genres → site charts', () => {
  const { charts } = parseMixedSelections(selections);
  const g = (genre: string) => { const m = chartFor(genre, charts); return m ? `${m.chart.genre}${m.related}` : null; };
  test('exact and related charts', () => {
    expect(g('Hip-Hop & Rap')).toBe('Hip Hopfalse');
    expect(g('R&B & Soul')).toBe('R&Bfalse');
    expect(g('Drum & Bass')).toBe('Dubsteptrue');
    expect(g('Speech')).toBe(null);
    expect(g('All Genres')).toBe(null);
    expect(g('')).toBe(null);
  });
  test('taste rows: used charts are not repeated, skipped genres are listed', () => {
    const fp: GenreFingerprint = {
      shares: [
        { name: 'Hip-Hop & Rap', count: 5, percent: 50, isOther: false }, { name: 'Drum & Bass', count: 2, percent: 20, isOther: false },
        { name: 'Speech', count: 1, percent: 10, isOther: false }, { name: 'Phonk', count: 1, percent: 10, isOther: false },
        { name: OTHER_NAME, count: 1, percent: 10, isOther: true },
      ], totalTracks: 10, unspecified: 0,
    };
    const m = tasteMatches(fp, charts);
    expect(m.rows.map((r) => r.chart.genre)).toEqual(['Hip Hop', 'Dubstep']);          // Phonk → Trap (absent) → Hip-Hop (already used)
    expect(m.skipped).toEqual(['Speech']);
    expect(tasteMatches(null, charts).rows).toEqual([]);
  });
});

const ht = (id: number, plays: number, link = true) => parseTrack({ id, title: 't', playback_count: plays, ...(link ? { permalink_url: `https://soundcloud.com/a/t${id}` } : {}), user: { id: 1, username: 'a' } })!;

describe('home helpers', () => {
  test('"deeper" keeps little-known tracks, once, with a link', () => {
    expect(deeperPick([ht(1, 1_000_000), ht(2, 900), ht(3, 0), ht(2, 900), ht(4, 49_999), ht(5, 10, false)], 50_000, 10).map((t) => t.id)).toEqual([2, 4]);
    expect(deeperPick(Array.from({ length: 30 }, (_, i) => ht(i + 1, 100)), 50_000, 10).length).toBe(10);
  });
  test('personal mixes: "Your Mix" first, then other mixes, charts never', () => {
    const sp = (urn: string, title: string, chart = false) => ({ kind: 'system-playlist', urn: chart ? `soundcloud:system-playlists:trending-by-genre:${urn}` : urn, title, short_title: title });
    const sections = parseMixedSelections([
      { title: 'More of what you like', urn: 'm1', items: { collection: [sp('soundcloud:system-playlists:daily:1', 'Daily Drops'), { kind: 'playlist', id: 3, title: 'user list' }] } },
      { title: 'Made for you', urn: 'm2', items: { collection: [sp('soundcloud:system-playlists:personalized-tracks:1', 'Your Mix 1'), sp('soundcloud:system-playlists:personalized-tracks:2', 'Your Mix 2')] } },
      { title: 'Trending by genre', urn: 'm3', items: { collection: [sp('rock', 'Rock', true)] } },
    ]).sections;
    expect(personalMixes(sections).map((p) => p.title)).toEqual(['Your Mix 1', 'Your Mix 2', 'Daily Drops']);
  });
  test('shuffled keeps every item and is repeatable with a fixed random source', () => {
    let s = 7; const rnd = () => (s = (s * 16807) % 2147483647) / 2147483647;
    const a = shuffled([1, 2, 3, 4, 5, 6], rnd);
    expect([...a].sort()).toEqual([1, 2, 3, 4, 5, 6]);
    let s2 = 7; const rnd2 = () => (s2 = (s2 * 16807) % 2147483647) / 2147483647;
    expect(shuffled([1, 2, 3, 4, 5, 6], rnd2)).toEqual(a);
  });
});

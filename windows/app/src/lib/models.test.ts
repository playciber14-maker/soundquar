import { describe, expect, test } from 'vitest';
import {
  ageLabel, artistOrder, artworkBase, artworkSized, buildFresh, compact, favoriteArtists, greeting, groupHistoryByDay,
  monthStats, parseArtist, parseHistory, parseLibraryPlaylists, parseLikes, parsePlaylistItem, parseProfile, parseTrack,
  pickPlaylistCover, playlistsNeedingCover, releaseDate, shelves, type HistoryEntry, type Track,
} from './models';

const DAY = 86_400_000;
const NOW = 1_800_000_000_000;
const iso = (daysAgo: number) => new Date(NOW - daysAgo * DAY).toISOString();

describe('track parsing', () => {
  test('reads the fields the site sends', () => {
    const t = parseTrack({
      id: 7, title: 'Т', genre: ' Rap ', tag_list: 'a b', duration: 120000, artwork_url: 'https://i1.sndcdn.com/a-large.jpg',
      permalink_url: 'https://soundcloud.com/x/y', playback_count: 5, user: { id: 3, username: 'U', avatar_url: 'https://i1.sndcdn.com/av.jpg' },
      created_at: '2026-11-24T10:00:00Z', waveform_url: 'https://wave.sndcdn.com/w.json',
    })!;
    expect(t).toMatchObject({ id: 7, title: 'Т', genre: 'Rap', durationMs: 120000, artist: 'U', artistId: 3, playbackCount: 5 });
    expect(t.createdAt).toBe(Date.parse('2026-11-24T10:00:00Z'));
    expect(t.waveformUrl).toBe('https://wave.sndcdn.com/w.json');
  });
  test('tolerates missing and oddly typed fields', () => {
    expect(parseTrack({ id: 1 })).toMatchObject({ title: '', genre: null, durationMs: 0, artist: '', artistId: 0, createdAt: null });
    expect(parseTrack({ id: 1, genre: '   ', title: 5, duration: 'x', user: 'nope', created_at: 'garbage' }))
      .toMatchObject({ title: '', genre: null, durationMs: 0, artist: '', createdAt: null });
    expect(parseTrack({ id: 1, user_id: 9 })?.artistId).toBe(9);
    for (const bad of [null, undefined, 'x', 5, [], {}, { id: 'a' }, { title: 'no id' }]) expect(parseTrack(bad)).toBe(null);
  });
  test('profile, artist', () => {
    expect(parseProfile({ id: 1, full_name: 'N' })).toEqual({ id: 1, username: 'N', avatarUrl: null });
    expect(parseProfile({ username: 'x' })).toBe(null);
    expect(parseArtist({ id: 5, username: 'ROCKET', followers_count: 138500 })?.followers).toBe(138500);
    expect(parseArtist({ username: 'no id' })).toBe(null);
  });
  test('likes and history skip broken items', () => {
    const likes = parseLikes([{ created_at: iso(1), track: { id: 1 } }, { track: null }, 'x', { track: { id: 2 } }]);
    expect(likes.map((l) => l.track.id)).toEqual([1, 2]);
    expect(likes[0].likedAt).toBe(Date.parse(iso(1)));
    const h = parseHistory([{ played_at: 1700000000000, track: { id: 3 } }, { played_at: 5 }, { track: { id: 4 } }]);
    expect(h.map((e) => [e.track.id, e.playedAt])).toEqual([[3, 1700000000000], [4, 0]]);
  });
});

const ft = (id: number, created: number | null, display: number | null, link = true): Track =>
  parseTrack({ id, title: `t${id}`, user: { id: id * 10, username: `a${id}` }, ...(created !== null ? { created_at: iso(created) } : {}),
    ...(display !== null ? { display_date: iso(display) } : {}), ...(link ? { permalink_url: `https://soundcloud.com/a/t${id}` } : {}) })!;

describe('release date and fresh feed', () => {
  test('prefers display_date; a future one falls back to created_at', () => {
    expect(releaseDate(ft(1, 10, 3), NOW)).toBeCloseTo(NOW - 3 * DAY, -3);
    expect(releaseDate(ft(2, 4, -20), NOW)).toBeCloseTo(NOW - 4 * DAY, -3);
    expect(releaseDate(ft(3, 5, null), NOW)).not.toBe(null);
    expect(releaseDate(ft(4, null, null), NOW)).toBe(null);
  });
  test('window of 60 days, newest first, no repeats, no tracks without a link', () => {
    const feed = buildFresh([ft(10, 70, null), ft(11, 2, null), ft(12, 1, null), ft(11, 2, null), ft(13, 5, null, false), ft(14, 59, null), ft(15, null, null)], NOW);
    expect(feed.map((t) => t.id)).toEqual([12, 11, 14]);
  });
  test('at most 20', () => {
    expect(buildFresh(Array.from({ length: 30 }, (_, i) => ft(100 + i, i, null)), NOW).length).toBe(20);
  });
  test('artist order: unread first, no repeats, capped', () => {
    expect(artistOrder([5, 2], [1, 2, 3, 4, 5], 60)).toEqual([5, 2, 1, 3, 4]);
    expect(artistOrder([], Array.from({ length: 100 }, (_, i) => i + 1), 60).length).toBe(60);
  });
  test('age labels', () => {
    expect([0.01, 0.5, 3, 15, 45].map((d) => ageLabel(NOW - d * DAY, NOW))).toEqual(['now', '12h', '3d', '2w', '1mo']);
    expect(ageLabel(null, NOW)).toBe('');
  });
});

describe('playlists, albums, covers', () => {
  const item = (id: number, owner: number, o: { album?: boolean; isPublic?: boolean } = {}) =>
    ({ type: 'playlist-like', playlist: { id, title: `p${id}`, track_count: 7, is_album: o.album ?? false, public: o.isPublic ?? true, user_id: owner, user: { id: owner, username: `o${owner}` } } });
  test('shelves: own, liked, albums', () => {
    const lib = parseLibraryPlaylists([item(1, 42), item(2, 7), item(3, 7, { album: true }), item(4, 42, { album: true }), item(5, 42, { isPublic: false }), item(1, 42)]);
    const s = shelves(lib, 42);
    expect(s.own.map((p) => p.id)).toEqual([1, 5]);
    expect(s.likedPlaylists.map((p) => p.id)).toEqual([2]);
    expect(s.albums.map((p) => p.id)).toEqual([3, 4]);
    expect(s.own.at(-1)?.isPublic).toBe(false);
    expect(s.own[0].trackCount).toBe(7);
  });
  test('items without a playlist are skipped; set_type album', () => {
    expect(parsePlaylistItem({ type: 'system-playlist-like' })).toBe(null);
    expect(parsePlaylistItem({ playlist: { id: 9, set_type: 'album' } })?.isAlbum).toBe(true);
  });
  test('stand-in cover', () => {
    expect(pickPlaylistCover([{ id: 1 }, { id: 2, artwork_url: '' }, { id: 3, artwork_url: 'https://i1.sndcdn.com/a-large.jpg' }, { id: 4, artwork_url: 'https://i1.sndcdn.com/b-large.jpg' }]))
      .toBe('https://i1.sndcdn.com/a-large.jpg');
    expect(pickPlaylistCover([{ id: 1, artwork_url: null }])).toBe(null);
    expect(pickPlaylistCover([])).toBe(null);
    expect(pickPlaylistCover([{ id: 1, user: { avatar_url: 'https://i1.sndcdn.com/avatars-z-large.jpg' } }])).toBe('https://i1.sndcdn.com/avatars-z-large.jpg');
  });
  test('which playlists need a cover request', () => {
    const pl = (id: number, art: string | null, count: number) => parsePlaylistItem({ playlist: { id, track_count: count, ...(art ? { artwork_url: art } : {}) } })!;
    expect(playlistsNeedingCover([pl(1, null, 3), pl(2, 'https://x/y-large.jpg', 3), pl(3, null, 0), pl(1, null, 3), pl(4, null, 1)], 30)).toEqual([1, 4]);
    expect(playlistsNeedingCover(Array.from({ length: 50 }, (_, i) => pl(i + 1, null, 1)), 30).length).toBe(30);
  });
  test('picture sizes', () => {
    const a1 = 'https://i1.sndcdn.com/artworks-xyz-large.jpg', a2 = 'https://i1.sndcdn.com/artworks-xyz-t500x500.jpg';
    expect(artworkBase(a1)).toBe(artworkBase(a2));
    expect(artworkBase(a1)).not.toBe(artworkBase('https://i1.sndcdn.com/artworks-abc-large.jpg'));
    expect(artworkSized(a1)).toBe('https://i1.sndcdn.com/artworks-xyz-t300x300.jpg');
    expect(artworkSized(a2)).toBe(a2);
    expect(artworkSized(null)).toBe(null);
  });
});

const hist = (artist: string, minutes: number, daysAgo: number, id: number): HistoryEntry =>
  ({ track: parseTrack({ id, title: 'x', duration: minutes * 60_000, user: { username: artist } })!, playedAt: NOW - daysAgo * DAY });

describe('month stats and favourite artists', () => {
  test('counts the last 30 days', () => {
    const ms = monthStats([hist('A', 3, 0.1, 1), hist('A', 3, 2, 2), hist('B', 4, 5, 3), hist('Old', 60, 45, 4)], NOW);
    expect(ms.plays).toBe(3);
    expect(ms.minutes).toBe(10);
    expect(ms.topArtist).toBe('A');
    expect(ms.perDay.reduce((a, b) => a + b, 0)).toBe(3);
    expect(ms.perDay[29]).toBe(1);
    expect(ms.spanDays).toBe(5);
  });
  test('span is at least 1 and at most 30; empty month', () => {
    expect(monthStats([hist('Z', 1, 0.2, 1)], NOW).spanDays).toBe(1);
    expect(monthStats([hist('Z', 1, 29.5, 1)], NOW).spanDays).toBe(30);
    expect(monthStats([], NOW)).toMatchObject({ plays: 0, topArtist: null, spanDays: 0 });
  });
  test('favourite artists: most played first, ties by name, no-id skipped', () => {
    const t = (id: number, artistId: number, name: string): Track => parseTrack({ id, title: 'x', user: { id: artistId, username: name } })!;
    const top = favoriteArtists([t(1, 2, 'b'), t(2, 1, 'a'), t(3, 2, 'b'), t(4, 3, 'c'), t(5, 0, 'none')], 2);
    expect(top.map((a) => [a.name, a.plays])).toEqual([['b', 2], ['a', 1]]);
  });
});

describe('history by day', () => {
  const he = (id: number, at: string): HistoryEntry => ({ track: parseTrack({ id, title: `t${id}` })!, playedAt: Date.parse(at) });
  test('Сегодня / Вчера / date, in the local day (Moscow)', () => {
    const now = Date.parse('2026-11-26T15:00:00Z');                       // 18:00 in Moscow
    const days = groupHistoryByDay([he(1, '2026-11-24T10:00:00Z'), he(2, '2026-11-26T14:00:00Z'), he(3, '2026-11-25T20:59:00Z'),
      he(4, '2026-11-25T21:01:00Z'), he(5, '2026-11-26T09:00:00Z')], now, 'Europe/Moscow');
    expect(days.map((d) => d.title)).toEqual(['Сегодня', 'Вчера', '24 ноября']);
    expect(days[0].entries.map((e) => e.track.id)).toEqual([2, 5, 4]);      // 21:01Z is already the 26th in Moscow
    expect(days[1].entries.map((e) => e.track.id)).toEqual([3]);
  });
  test('empty', () => { expect(groupHistoryByDay([], NOW, 'UTC')).toEqual([]); });
});

describe('small helpers', () => {
  test('compact numbers', () => {
    expect([999, 1000, 10700, 138500, 6_600_000, 0].map(compact)).toEqual(['999', '1K', '10.7K', '138.5K', '6.6M', '0']);
  });
  test('greeting by hour', () => {
    expect([4, 5, 11, 12, 17, 18, 22, 23, 0].map(greeting)).toEqual(
      ['Доброй ночи', 'Доброе утро', 'Доброе утро', 'Добрый день', 'Добрый день', 'Добрый вечер', 'Добрый вечер', 'Доброй ночи', 'Доброй ночи']);
  });
});

import { clockTime, samePage } from './models';
describe('page addresses and clock', () => {
  test('same page ignores query, slash and case', () => {
    expect(samePage('https://soundcloud.com/A/b?in=x', 'https://soundcloud.com/a/b/')).toBe(true);
    expect(samePage('https://soundcloud.com/a/b', 'https://soundcloud.com/a/c')).toBe(false);
    expect(samePage(null, 'https://soundcloud.com/a/b')).toBe(false);
    expect(samePage('nonsense', 'nonsense')).toBe(false);
  });
  test('clock time in a time zone', () => {
    expect(clockTime(Date.parse('2026-11-26T15:05:00Z'), 'Europe/Moscow')).toBe('18:05');
  });
});

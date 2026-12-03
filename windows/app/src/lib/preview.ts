// Invented data for browser previews (no Tauri, no network): names and numbers are made up.
import { fingerprint } from './genres';
import { favoriteArtists, monthStats, type Artist, type HistoryEntry, type PlaylistItem, type Track } from './models';
import type { LibrarySnapshot } from './library';
import type { CatalogPlaylist } from './catalog';
import type { CatalogSnapshot } from './catalog-model';
import type { HomeSnapshot } from './home';
import { kindOf, type PlaylistInfo, type PlaylistRef } from './playlist';

const NAMES = ['Night Drive', 'Glass Rain', 'Paper Moons', 'Slow Orbit', 'Neon Garden', 'Cold Signal', 'Soft Static', 'Violet Hour',
  'Tidal', 'Afterglow', 'Low Tide', 'Echo Room', 'Velvet Code', 'Blue Hours', 'Static Bloom', 'Late Train', 'Moth', 'Halo', 'Parallel', 'Quiet Engine'];
const ARTISTS = ['Example Artist', 'Another Name', 'Sample Duo', 'Test Collective', 'Nova Fields', 'Lumen', 'Kite & Co', 'Mono Park'];
const GENRES = ['Hip-Hop & Rap', 'Drum & Bass', 'Electronic', 'Pop', 'Hip Hop', 'Rap', 'dnb', 'Indie'];
const DAY = 86_400_000;

export const previewWaveform = (seed: number, bars = 180): number[] =>
  Array.from({ length: bars }, (_, i) => Math.min(1, 0.18 + 0.82 * Math.abs(Math.sin(i * 0.37 + seed) * Math.cos(i * 0.11 + seed * 2)) * (0.6 + 0.4 * Math.sin(i * 0.05))));

export function previewSnapshot(now: number): LibrarySnapshot {
  const track = (i: number, extra: Partial<Track> = {}): Track => ({
    id: 1000 + i, title: NAMES[i % NAMES.length], genre: i % 7 === 3 ? null : GENRES[i % GENRES.length], tags: '',
    durationMs: (150 + ((i * 37) % 120)) * 1000, artworkUrl: null, permalinkUrl: `https://soundcloud.com/example-${i % 8}/track-${i}`,
    playbackCount: 1200 * (i + 3), artist: ARTISTS[i % ARTISTS.length], artistAvatarUrl: null, artistId: 500 + (i % ARTISTS.length),
    createdAt: now - (i + 1) * 2.2 * DAY, displayDate: null, waveformUrl: null, ...extra,
  });
  const tracks = Array.from({ length: 40 }, (_, i) => track(i));
  const history: HistoryEntry[] = Array.from({ length: 60 }, (_, i) => ({ track: tracks[(i * 7) % 40], playedAt: now - i * 5.3 * 3_600_000 }));
  const pl = (id: number, title: string, count: number, o: Partial<PlaylistItem> = {}): PlaylistItem => ({
    id, title, trackCount: count, artworkUrl: null, permalinkUrl: `https://soundcloud.com/example/sets/${id}`, isAlbum: false, isPublic: true, ownerId: 1, ownerName: 'Me', ...o,
  });
  const artists: Artist[] = ARTISTS.map((name, i) => ({ id: 500 + i, name, avatarUrl: null, followers: 1200 * (i + 1) ** 2, permalinkUrl: null }));
  return {
    profile: { id: 1, username: 'Алексей', avatarUrl: null },
    fingerprint: fingerprint([...tracks, ...history.map((h) => h.track)], 5, false),
    recent: history.map((h) => h.track).filter((t, i, a) => a.findIndex((x) => x.id === t.id) === i).slice(0, 14),
    liked: tracks.slice(0, 20), likedPool: tracks, month: monthStats(history, now),
    ownPlaylists: [pl(1, 'Для дороги', 24), pl(2, 'Вечер', 12, { isPublic: false }), pl(3, 'Тренировка', 31)],
    likedPlaylists: [pl(4, 'Подборка недели', 50, { ownerId: 9, ownerName: 'Sample Duo' }), pl(5, 'Утро', 18, { ownerId: 9, ownerName: 'Lumen' })],
    likedAlbums: [pl(6, 'Glass Rain (EP)', 7, { isAlbum: true, ownerId: 9, ownerName: 'Another Name' }), pl(7, 'Paper Moons', 11, { isAlbum: true, ownerId: 9, ownerName: 'Nova Fields' })],
    artists, fresh: tracks.slice(10, 17).map((t, i) => ({ ...t, createdAt: now - (i + 0.2) * 3 * DAY })),
    likedCount: 358, historyCount: 500, topArtists: favoriteArtists(history.map((h) => h.track), 8), history,
  };
}

const GENRE_CHARTS = ['All Genres', 'Hip Hop', 'Electronic', 'Pop', 'R&B', 'Dubstep', 'Indie', 'House', 'Rock', 'Ambient', 'Trap', 'Reggae'];

export function previewCatalog(now: number, lib: LibrarySnapshot): CatalogSnapshot {
  const pl = (id: string, title: string, subtitle: string, o: Partial<CatalogPlaylist> = {}): CatalogPlaylist => ({
    id, title, subtitle, artworkUrl: null, permalinkUrl: `https://soundcloud.com/example/sets/${id}`, trackCount: 20, likes: 67, isAlbum: false, isSystem: false, genre: null, trackIds: [], ...o,
  });
  const charts = GENRE_CHARTS.map((g, i) => pl(`chart-${i}`, `Чарт «${g}»`, '', { isSystem: true, genre: g, trackCount: 24, trackIds: lib.likedPool.slice(i % 5, (i % 5) + 24).map((t) => t.id) }));
  const sections = [
    { id: 'e', title: 'Editors Picks', description: '', items: [pl('1', 'Ночной город', 'SoundCloud', { trackCount: 20, likes: 6700 }), pl('2', 'Мягкий свет', 'Sample Duo'), pl('3', 'Утро без спешки', 'Lumen')] },
    { id: 'c', title: 'Curated by SoundCloud', description: '', items: Array.from({ length: 8 }, (_, i) => pl(`c${i}`, ['Late night', 'Glass hours', 'Slow motion', 'Weekend', 'Soft focus', 'Rain', 'Heat', 'Orbit'][i], 'SoundCloud', { trackCount: 12 + i })) },
    { id: 'a', title: 'Artists to watch out for', description: '', items: Array.from({ length: 6 }, (_, i) => pl(`a${i}`, ['Nova Fields', 'Kite & Co', 'Mono Park', 'Lumen', 'Sample Duo', 'Test Collective'][i], 'Редакция', { trackCount: 9 + i })) },
  ];
  const tracks = lib.likedPool;
  const share = (name: string, percent: number) => ({ name, count: percent, percent, isOther: false });
  return {
    sections, charts, showcase: sections[0].items[0], skippedGenres: ['Speech'],
    taste: [
      { genre: share('Hip-Hop & Rap', 41), chart: charts[1], related: false, tracks: tracks.slice(0, 10) },
      { genre: share('Drum & Bass', 24), chart: charts[5], related: true, tracks: tracks.slice(10, 20) },
      { genre: share('Electronic', 11), chart: charts[2], related: false, tracks: tracks.slice(20, 30) },
    ],
  };
}

export function previewHome(lib: LibrarySnapshot): HomeSnapshot {
  const mix = { id: 'mix1', title: 'Your Mix', subtitle: '', artworkUrl: null, permalinkUrl: 'https://soundcloud.com/discover/sets/personalized-tracks:preview:1', trackCount: 40, likes: 0, isAlbum: false, isSystem: true, genre: null, trackIds: [] as number[] };
  const second = { ...mix, id: 'mix2', title: 'Рекомендации для вас', permalinkUrl: 'https://soundcloud.com/discover/sets/personalized-tracks:preview:2' };
  const pool = lib.likedPool;
  const fresh: Record<string, Track> = {};
  lib.topArtists.forEach((a, i) => { fresh[String(a.id)] = { ...pool[(i * 3 + 1) % pool.length], artistId: a.id, artist: a.name, title: ['Новый день', 'Fresh Cut', 'Первый снег', 'After Hours', 'Лето', 'Sketch', 'Interlude', 'Opening'][i % 8] }; });
  return {
    mix, mixTracks: pool.slice(0, 40), secondMix: second, secondMixTracks: pool.slice(20, 40), favoriteFresh: fresh,
    deeper: pool.slice(5, 15).map((t, i) => ({ ...t, playbackCount: 400 + i * 3100 })),
  };
}

/** An invented playlist for the preview: `count` tracks (the card's number unless asked for another). */
export function previewPlaylist(ref: PlaylistRef, now: number, count = ref.trackCount): PlaylistInfo & { tracks: Track[] } {
  const base = ref.id.split('').reduce((a, c) => a * 31 + c.charCodeAt(0), 7) % 100_000;
  const tracks: Track[] = Array.from({ length: count }, (_, i) => ({
    id: 900_000 + base * 1000 + i, title: `${NAMES[(i + base) % NAMES.length]} ${i >= NAMES.length ? Math.floor(i / NAMES.length) + 1 : ''}`.trim(), genre: GENRES[i % GENRES.length], tags: '',
    durationMs: (130 + ((i * 53) % 200)) * 1000, artworkUrl: null, permalinkUrl: `https://soundcloud.com/example-${i % 8}/pl-${base}-${i}`,
    playbackCount: i % 5 === 0 ? 0 : 900 * (i + 2) ** 2 % 4_000_000, artist: ARTISTS[(i + base) % ARTISTS.length], artistAvatarUrl: null, artistId: 500 + (i % ARTISTS.length),
    createdAt: now - i * DAY, displayDate: null, waveformUrl: null,
  }));
  return {
    ref, kind: kindOf(ref), title: ref.title, owner: ref.subtitle || 'Example Artist', artworkUrl: ref.artworkUrl, permalinkUrl: ref.permalinkUrl,
    likes: ref.likes || 1840, durationMs: tracks.reduce((a, t) => a + t.durationMs, 0), ids: tracks.map((t) => t.id), full: tracks.slice(0, 5), tracks,
  };
}

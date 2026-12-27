// Invented data for browser previews (no Tauri, no network): names and numbers are made up.
import type { LyricsFetch } from './lyrics';
import { ApiError } from './api';
import type { PlaylistSite } from './playlist-writer';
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
// what a preview's address asks for: ?covers draws covers, ?hard has long, Japanese and empty names, ?empty a new account
const number = (k: string) => (typeof location === 'undefined' ? NaN : Number(new URLSearchParams(location.search).get(k) ?? NaN));
const asked = (k: string) => typeof location !== 'undefined' && new URLSearchParams(location.search).has(k);
/** An invented cover: two colours, circles and stripes. */
export function art(seed: number): string | null {
  if (!asked('covers') || seed % 9 === 4) return null;                    // some have none, as in life
  const r = (k: number) => { const v = Math.sin(seed * 12.9898 + k * 78.233) * 43758.5453; return v - Math.floor(v); }, h = Math.floor(r(1) * 360), c = (d: number, l: number) => `hsl(${(h + d) % 360} ${40 + Math.floor(r(2) * 45)}% ${l}%)`;
  const shapes = Array.from({ length: 5 }, (_, i) => (i % 2 ? `<rect x="${r(i + 9) * 260}" y="${r(i + 3) * 300}" width="${30 + r(i) * 160}" height="${12 + r(i + 5) * 60}" fill="${c(160 + i * 20, 62)}" opacity=".75"/>` : `<circle cx="${r(i + 7) * 300}" cy="${r(i + 4) * 300}" r="${24 + r(i + 2) * 90}" fill="${c(40 * i, 30 + i * 12)}" opacity=".8"/>`)).join('');
  return `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="300" height="300"><defs><linearGradient id="g" x2="1" y2="1"><stop stop-color="${c(0, 26)}"/><stop offset="1" stop-color="${c(70, 58)}"/></linearGradient></defs><rect width="300" height="300" fill="url(#g)"/>${shapes}</svg>`)}`;
}
const HARD = ['Очень длинное название трека, которое ни за что не поместится в одну строку ни на карточке, ни в списке (Extended Club Mix, Remastered 2026)', '夜の東京を走る電車', '', 'ДонаудампфшиффартсгезелльшафтскапитэнбезпробеловСовсемБезПробелов', 'A', '🎄🦴💿', '<b>не разметка</b> & "кавычки"'];
if (asked('hard')) HARD.forEach((x, i) => { NAMES[i * 2] = x; });
if (asked('hard')) { ARTISTS[1] = 'Артист с очень-очень длинным именем и приглашёнными гостями feat. Все Остальные'; ARTISTS[3] = '電気グルーヴ'; }

export const previewWaveform = (seed: number, bars = 180): number[] =>
  Array.from({ length: bars }, (_, i) => Math.min(1, 0.18 + 0.82 * Math.abs(Math.sin(i * 0.37 + seed) * Math.cos(i * 0.11 + seed * 2)) * (0.6 + 0.4 * Math.sin(i * 0.05))));

export function previewSnapshot(now: number): LibrarySnapshot {
  if (asked('empty')) return { profile: { id: 1, username: 'Алексей', avatarUrl: null }, fingerprint: null, recent: [], liked: [], likedPool: [], month: monthStats([], now), ownPlaylists: [], likedPlaylists: [], likedAlbums: [], artists: [], fresh: [], likedCount: 0, historyCount: 0, topArtists: [], history: [] };
  const track = (i: number, extra: Partial<Track> = {}): Track => ({
    id: 1000 + i, title: NAMES[i % NAMES.length], genre: i % 7 === 3 ? null : GENRES[i % GENRES.length], tags: '',
    durationMs: (150 + ((i * 37) % 120)) * 1000, artworkUrl: art(i + 1), permalinkUrl: `https://soundcloud.com/example-${i % 8}/track-${i}`,
    playbackCount: 1200 * (i + 3), artist: ARTISTS[i % ARTISTS.length], artistAvatarUrl: null, artistId: 500 + (i % ARTISTS.length),
    createdAt: now - (i + 1) * 2.2 * DAY, displayDate: null, waveformUrl: null, ...extra,
  });
  const many = number('many') || 0;                                          // ?many=1000: a long list of likes; ?plays=300: a long history
  const tracks = Array.from({ length: Math.max(40, many) }, (_, i) => track(i));
  const history: HistoryEntry[] = Array.from({ length: number('plays') || 60 }, (_, i) => ({ track: tracks[(i * 7) % 40], playedAt: now - i * (number('plays') ? 1.3 : 5.3) * 3_600_000 }));
  const pl = (id: number, title: string, count: number, o: Partial<PlaylistItem> = {}): PlaylistItem => ({
    id, title: asked('hard') && id % 2 ? HARD[id % HARD.length] : title, trackCount: count, artworkUrl: art(id + 40), permalinkUrl: `https://soundcloud.com/example/sets/${id}`, isAlbum: false, isPublic: true, ownerId: 1, ownerName: 'Me', ...o,
  });
  const artists: Artist[] = ARTISTS.map((name, i) => ({ id: 500 + i, name, avatarUrl: art(i + 70), followers: 1200 * (i + 1) ** 2, permalinkUrl: null }));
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
    id, title, subtitle, artworkUrl: art(id.charCodeAt(0) * 7 + Number(/\d+/.exec(id)?.[0] ?? 0)), permalinkUrl: `https://soundcloud.com/example/sets/${id}`, trackCount: 20, likes: 67, isAlbum: false, isSystem: false, genre: null, trackIds: [], ...o,
  });
  const names = Number.isNaN(number('charts')) ? GENRE_CHARTS : Array.from({ length: number('charts') }, (_, i) => GENRE_CHARTS[i] ?? `Жанр ${i + 1}`);      // ?charts=0, ?charts=30
  const charts = names.map((g, i) => pl(`chart-${i}`, `Чарт «${g}»`, '', { isSystem: true, genre: g, trackCount: 24, trackIds: lib.likedPool.slice(i % 5, (i % 5) + 24).map((t) => t.id) }));
  const sections = [
    { id: 'e', title: 'Editors Picks', description: '', items: [pl('1', 'Ночной город', 'SoundCloud', { trackCount: 20, likes: 6700 }), pl('2', 'Мягкий свет', 'Sample Duo'), pl('3', 'Утро без спешки', 'Lumen')] },
    { id: 'c', title: 'Curated by SoundCloud', description: '', items: Array.from({ length: 8 }, (_, i) => pl(`c${i}`, ['Late night', 'Glass hours', 'Slow motion', 'Weekend', 'Soft focus', 'Rain', 'Heat', 'Orbit'][i], 'SoundCloud', { trackCount: 12 + i })) },
    { id: 'a', title: 'Artists to watch out for', description: '', items: Array.from({ length: 6 }, (_, i) => pl(`a${i}`, ['Nova Fields', 'Kite & Co', 'Mono Park', 'Lumen', 'Sample Duo', 'Test Collective'][i], 'Редакция', { trackCount: 9 + i })) },
  ];
  const tracks = lib.likedPool;
  const share = (name: string, percent: number) => ({ name, count: percent, percent, isOther: false });
  return {
    sections: names.length ? sections : [], charts, showcase: names.length ? sections[0].items[0] : null, skippedGenres: ['Speech'],
    taste: names.length < 6 ? [] : [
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
    durationMs: (130 + ((i * 53) % 200)) * 1000, artworkUrl: art(i + base), permalinkUrl: `https://soundcloud.com/example-${i % 8}/pl-${base}-${i}`,
    playbackCount: i % 5 === 0 ? 0 : 900 * (i + 2) ** 2 % 4_000_000, artist: ARTISTS[(i + base) % ARTISTS.length], artistAvatarUrl: null, artistId: 500 + (i % ARTISTS.length),
    createdAt: now - i * DAY, displayDate: null, waveformUrl: null,
  }));
  return {
    ref, kind: kindOf(ref), title: ref.title, owner: ref.subtitle || 'Example Artist', artworkUrl: ref.artworkUrl, permalinkUrl: ref.permalinkUrl,
    likes: ref.likes || 1840, durationMs: tracks.reduce((a, t) => a + t.durationMs, 0), ids: tracks.map((t) => t.id), full: tracks.slice(0, 5), tracks,
  };
}

/** An invented answer of the site's search, in the site's own form. "пусто" finds nothing, "сбой" fails, "долго" never comes. */
export async function previewSearch(q: string, kind: 'tracks' | 'playlists' | 'albums' | 'users'): Promise<unknown[]> {
  await new Promise((r) => setTimeout(r, 250));
  if (q.includes('пусто')) return [];
  if (q.includes('сбой')) throw new Error('Нет ответа от SoundCloud. Проверь интернет и попробуй ещё раз.');
  if (q.includes('долго')) return new Promise(() => undefined);
  const user = (i: number) => ({ id: 500 + (i % ARTISTS.length), username: ARTISTS[i % ARTISTS.length], avatar_url: art(i + 70), followers_count: 40 * (i + 1) ** 3, permalink_url: `https://soundcloud.com/example-${i % 8}` });
  if (kind === 'users') return ARTISTS.map((_, i) => user(i));
  return Array.from({ length: kind === 'tracks' ? 30 : 9 }, (_, i) => ({
    id: 4000 + i, title: NAMES[(i * 3) % NAMES.length], user: user(i), duration: (150 + ((i * 41) % 200)) * 1000, artwork_url: art(i + 200), permalink_url: `https://soundcloud.com/example-${i % 8}/found-${i}`,
    playback_count: 900 * (i + 1), likes_count: 60 * (i + 1), track_count: 8 + i, is_album: kind === 'albums', set_type: kind === 'albums' ? 'album' : '', tracks: [],
  }));
}

/** The invented account's playlists take what is put into them (nothing leaves the page). ?slow: the answers come after 3 s;
 *  ?refuse: every write is refused. */
export function previewPlaylistSite(own: () => PlaylistItem[]): PlaylistSite {
  const lists = new Map<number, number[]>();
  const wait = (ms: number) => new Promise((r) => setTimeout(r, asked('slow') ? 3000 : ms));
  const listOf = (id: number) => lists.get(id) ?? Array.from({ length: own().find((p) => p.id === id)?.trackCount ?? 0 }, (_, i) => 700_000 + id * 1000 + i);
  return {
    me: async () => 1,
    read: async (id) => { await wait(120); const l = listOf(id); return { user_id: 1, track_count: l.length, tracks: l.map((x) => ({ id: x })) }; },
    create: async (title, isPrivate, tracks) => {
      await wait(400);
      if (asked('refuse')) throw new ApiError('http_403');
      const id = 90 + lists.size;
      lists.set(id, tracks);
      return { id, title, public: !isPrivate, track_count: tracks.length, user_id: 1, user: { id: 1, username: 'Me' } };
    },
    write: async (id, tracks) => { await wait(200); if (asked('refuse')) throw new ApiError('http_403'); lists.set(id, tracks); },
  };
}

const SONG = ['Город гаснет за стеклом', 'Мы едем медленно домой', 'And the radio is low', 'Every light we pass is slow', 'Дождь рисует на окне короткие дороги, по которым никто не ходит до самого утра', '夜の舟は静かに遠くへ流れていく', 'Hold on', 'Не спеши', 'Там, где кончается мост', 'I can hear the river turning'];
/** A pretend LRCLIB for the browser previews: ?words=timed (lines with seconds), loose (without), busy (429), garbage; otherwise it knows nothing. */
export function previewLyrics(): LyricsFetch {
  const mode = typeof location === 'undefined' ? null : new URLSearchParams(location.search).get('words');
  const stamp = (t: number) => `[${String(Math.floor(t / 60)).padStart(2, '0')}:${(t % 60).toFixed(2).padStart(5, '0')}]`;
  return async (path, query) => {
    await new Promise((r) => setTimeout(r, 250));
    const q = Object.fromEntries(query), d = Number(q.duration) || 0;
    if (mode === 'busy') return { status: 429, body: '', retryAfter: '3' };
    if (mode === 'garbage') return { status: 200, body: '{"syncedLyrics": 7, "x', retryAfter: null };
    if (path !== 'get' || (mode !== 'timed' && mode !== 'loose')) return { status: 404, body: '{}', retryAfter: null };
    const lines: string[] = [];
    for (let t = 9, i = 0; t < d - 12; i++) { lines.push(`${mode === 'timed' ? stamp(t) : ''}${SONG[i % SONG.length]}`); t += i % 9 === 8 ? 16 : i % 5 === 3 ? 1.4 : 3.2 + (i % 3) * 0.8; if (i % 9 === 8 && mode === 'loose') lines.push(''); }
    return { status: 200, body: JSON.stringify({ trackName: q.track_name, artistName: q.artist_name, duration: d, instrumental: false, plainLyrics: mode === 'loose' ? lines.join('\n') : null, syncedLyrics: mode === 'timed' ? lines.join('\n') : null }), retryAfter: null };
  };
}

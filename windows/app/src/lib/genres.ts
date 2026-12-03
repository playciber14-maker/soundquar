// Turns the free-text `genre` of tracks into a short list of genres with percentages (Mac: GenreStats.swift).
import type { Track } from './models';

export interface GenreShare { name: string; count: number; percent: number; isOther: boolean }
export interface GenreFingerprint { shares: GenreShare[]; totalTracks: number; unspecified: number }

export const OTHER_NAME = 'Другое';

/** Canonical names for common spellings. Keys come from `genreKey`. */
const ALIASES: Record<string, string> = {};
function add(name: string, keys: string[]) { for (const k of keys) ALIASES[k] = name; }
add('Hip-Hop & Rap', ['hiphopandrap', 'hiphop', 'rap', 'hiphopandrnb', 'hiphopandtrap', 'russianrap', 'hiphoprap']);
add('Drum & Bass', ['drumandbass', 'drumnbass', 'dnb', 'drumbass', 'dandb']);
add('Electronic', ['electronic', 'electro', 'electronica', 'electronicmusic']);
add('R&B & Soul', ['randb', 'randbandsoul', 'rnb', 'rnbandsoul', 'rbsoul', 'soul']);
add('Pop', ['pop', 'popmusic']);
add('Trap', ['trap']);
add('Phonk', ['phonk', 'drillphonk']);
add('Dance & EDM', ['danceandedm', 'edm', 'dance', 'danceedm']);
add('House', ['house']);
add('Deep House', ['deephouse']);
add('Techno', ['techno']);
add('Lo-Fi', ['lofi', 'lofihiphop']);
add('Rock', ['rock']);
add('Alternative Rock', ['alternativerock', 'altrock']);
add('Indie', ['indie', 'indierock', 'indiepop']);
add('Metal', ['metal']);
add('Hyperpop', ['hyperpop']);
add('Drill', ['drill']);
add('Ambient', ['ambient']);
add('Speech', ['speech', 'spokenword']);

/** Genres that tell us nothing. */
const UNSPECIFIED = new Set([
  'none', 'other', 'others', 'unknown', 'genre', 'genres', 'music', 'misc', 'miscellaneous',
  'various', 'unspecified', 'na', 'nogenre', 'untitled', 'default', 'mix',
  'другое', 'разное', 'все', 'музыка', 'жанр',
]);

/** Lower-case letters and digits only, with "&" read as "and", so spellings compare equal. */
export function genreKey(raw: string): string {
  return raw.toLowerCase().replace(/&/g, 'and').replace(/[^\p{L}\p{N}]/gu, '');
}

/** `null` means "no usable genre". */
export function canonicalGenre(raw: string | null | undefined): { key: string; display: string } | null {
  if (raw == null) return null;
  const tidy = raw.split(/\s+/).filter(Boolean).join(' ');
  const k = genreKey(tidy);
  if ([...k].length < 2 || UNSPECIFIED.has(k)) return null;
  if (/^\p{N}+$/u.test(k)) return null;
  // Group by the canonical NAME, so "hiphop", "rap" and "Hip-Hop & Rap" become one genre.
  const display = ALIASES[k] ?? tidy;
  return { key: genreKey(display), display };
}

/** Whole percents that add up to exactly 100 (largest-remainder method). */
export function percentages(counts: number[]): number[] {
  const total = counts.reduce((a, b) => a + b, 0);
  if (total <= 0) return counts.map(() => 0);
  const result = counts.map((c) => Math.floor((c * 100) / total));
  let left = 100 - result.reduce((a, b) => a + b, 0);
  const order = counts.map((_, i) => i).sort((a, b) => {
    const ra = (counts[a] * 100) % total, rb = (counts[b] * 100) % total;
    if (ra !== rb) return rb - ra;
    if (counts[a] !== counts[b]) return counts[b] - counts[a];
    return a - b;
  });
  for (const i of order) { if (left <= 0) break; result[i]++; left--; }
  return result;
}

/**
 * @param top how many named genres are shown separately.
 * @param includeUnspecified when true, tracks without a usable genre go into "Другое" together with genres
 *   beyond `top`; when false they are left out of the percentages.
 */
export function fingerprint(tracks: Pick<Track, 'genre'>[], top = 5, includeUnspecified = true): GenreFingerprint {
  const counts = new Map<string, number>();
  const spellings = new Map<string, Map<string, number>>();
  let unspecified = 0;
  for (const t of tracks) {
    const c = canonicalGenre(t.genre);
    if (!c) { unspecified++; continue; }
    counts.set(c.key, (counts.get(c.key) ?? 0) + 1);
    const sp = spellings.get(c.key) ?? new Map<string, number>();
    sp.set(c.display, (sp.get(c.display) ?? 0) + 1);
    spellings.set(c.key, sp);
  }
  const nameFor = (k: string) => {
    const opts = [...(spellings.get(k) ?? [])];
    opts.sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
    return opts[0]?.[0] ?? k;
  };
  const ranked = [...counts].map(([k, count]) => ({ name: nameFor(k), count }))
    .sort((a, b) => b.count - a.count || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
  const head = ranked.slice(0, Math.max(top, 0));
  const tail = ranked.slice(head.length);
  const otherCount = tail.reduce((a, r) => a + r.count, 0) + (includeUnspecified ? unspecified : 0);
  const rows = head.map((r) => ({ name: r.name, count: r.count, other: false }));
  if (otherCount > 0) rows.push({ name: OTHER_NAME, count: otherCount, other: true });
  const pct = percentages(rows.map((r) => r.count));
  return {
    shares: rows.map((r, i) => ({ name: r.name, count: r.count, percent: pct[i], isOther: r.other })),
    totalTracks: tracks.length,
    unspecified,
  };
}

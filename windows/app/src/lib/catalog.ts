// Parsing and matching for the Catalog and Home pages (Mac: CatalogData.swift, CatalogModel, HomeModel).
import { canonicalGenre, genreKey, type GenreFingerprint, type GenreShare } from './genres';
import type { Track } from './models';

type Json = Record<string, unknown>;
const isObj = (x: unknown): x is Json => !!x && typeof x === 'object' && !Array.isArray(x);
const num = (x: unknown) => (typeof x === 'number' && Number.isFinite(x) ? x : undefined);
const str = (x: unknown) => (typeof x === 'string' ? x : undefined);
const url = (x: unknown) => { const s = str(x); return s && s.length > 0 ? s : null; };

/** A playlist, album or SoundCloud-made playlist (chart, mix) shown in the Catalog. Parsed from
 *  `/mixed-selections` items and from `/search/playlists|albums`. */
export interface CatalogPlaylist {
  id: string;                 // numeric id for playlists, urn for SoundCloud-made playlists
  title: string;
  subtitle: string;           // owner, or the short description of a SoundCloud-made playlist
  artworkUrl: string | null;
  permalinkUrl: string | null;
  trackCount: number;
  likes: number;
  isAlbum: boolean;
  isSystem: boolean;
  genre: string | null;       // `short_title` of a genre chart ("Hip Hop", "R&B", ...)
  trackIds: number[];         // SoundCloud-made playlists list their tracks as bare ids
}

export function parseCatalogPlaylist(j: unknown): CatalogPlaylist | null {
  if (!isObj(j)) return null;
  const isSystem = str(j.kind) === 'system-playlist';
  let id: string;
  if (isSystem) {
    const urn = str(j.urn);
    if (!urn) return null;
    id = urn;
  } else {
    const n = num(j.id);
    if (n === undefined) return null;
    id = String(n);
  }
  const title = str(j.title) ?? '';
  const owner = isObj(j.user) ? str(j.user.username) : undefined;
  const tracks = Array.isArray(j.tracks) ? j.tracks : [];
  const trackIds = tracks.map((t) => (isObj(t) ? num(t.id) : undefined)).filter((x): x is number => x !== undefined);
  const short = str(j.short_title)?.trim();
  const isChart = (str(j.urn) ?? '').includes('trending-by-genre');
  return {
    id, title,
    subtitle: owner ?? (isSystem ? str(j.short_description) ?? '' : ''),
    artworkUrl: url(j.calculated_artwork_url) ?? url(j.artwork_url),
    permalinkUrl: url(j.permalink_url),
    trackCount: num(j.track_count) ?? tracks.length,
    likes: num(j.likes_count) ?? 0,
    isAlbum: typeof j.is_album === 'boolean' ? j.is_album : str(j.set_type) === 'album',
    isSystem, trackIds,
    genre: isChart ? (short ? short : title) : null,
  };
}
export const isGenreChart = (p: CatalogPlaylist) => p.genre !== null;

/** One shelf of the Discover page ("Curated by SoundCloud", ...). */
export interface CatalogSection { id: string; title: string; description: string; items: CatalogPlaylist[] }

/** `/mixed-selections`: genre charts are pulled out into their own list, every other selection becomes a
 *  shelf in the site's order. Empty shelves are dropped. */
export function parseMixedSelections(selections: unknown[]): { sections: CatalogSection[]; charts: CatalogPlaylist[] } {
  const sections: CatalogSection[] = [], charts: CatalogPlaylist[] = [], seen = new Set<string>();
  selections.forEach((s, i) => {
    if (!isObj(s)) return;
    const raw = isObj(s.items) && Array.isArray(s.items.collection) ? s.items.collection : [];
    const items = raw.map(parseCatalogPlaylist).filter((p): p is CatalogPlaylist => p !== null);
    const ch = items.filter(isGenreChart);
    if (ch.length > 0 && ch.length === items.length) {
      for (const c of ch) if (!seen.has(c.id)) { seen.add(c.id); charts.push(c); }
      return;
    }
    if (items.length === 0) return;
    sections.push({ id: str(s.urn) ?? str(s.id) ?? `section-${i}`, title: str(s.title) ?? '', description: str(s.description) ?? '', items });
  });
  return { sections, charts };
}

/** The first item of an "Editors Picks"-like shelf, else the first item of the first shelf. */
export function pickShowcase(sections: CatalogSection[]): CatalogPlaylist | null {
  const picks = sections.find((s) => s.title.toLowerCase().includes('pick'));
  return (picks ?? sections[0])?.items[0] ?? null;
}

/** When the site has no chart for a genre, the nearest one that it has (checked in order). */
const RELATED: Record<string, string[]> = {
  'Drum & Bass': ['Dubstep', 'Electronic'],
  'Phonk': ['Trap', 'Hip-Hop & Rap'],
  'Drill': ['Hip-Hop & Rap', 'Trap'],
  'Dance & EDM': ['Electronic', 'House'],
  'Deep House': ['House', 'Electronic'],
  'Techno': ['Electronic', 'House'],
  'Lo-Fi': ['Downtempo', 'Ambient'],
  'Hyperpop': ['Pop', 'Electronic'],
  'Alternative Hip Hop': ['Hip-Hop & Rap'],
};

/** The chart for `genre` and whether it is only a related one. "All Genres" is never a match. */
export function chartFor(genre: string, charts: CatalogPlaylist[]): { chart: CatalogPlaylist; related: boolean } | null {
  const key = (s: string | null) => canonicalGenre(s)?.key;
  const usable = charts.filter((c) => genreKey(c.genre ?? '') !== 'allgenres');
  const want = key(genre);
  if (!want) return null;
  const exact = usable.find((c) => key(c.genre) === want);
  if (exact) return { chart: exact, related: false };
  const display = canonicalGenre(genre)?.display ?? genre;
  for (const alt of RELATED[display] ?? []) {
    const k = key(alt);
    const c = usable.find((x) => key(x.genre) === k);
    if (c) return { chart: c, related: true };
  }
  return null;
}

export interface TasteRow { genre: GenreShare; chart: CatalogPlaylist; related: boolean; tracks: Track[] }

/** Top genres (without "Другое") matched to charts; genres with no chart are listed as skipped. */
export function tasteMatches(fp: GenreFingerprint | null, charts: CatalogPlaylist[]): { rows: { genre: GenreShare; chart: CatalogPlaylist; related: boolean }[]; skipped: string[] } {
  if (!fp) return { rows: [], skipped: [] };
  const rows: { genre: GenreShare; chart: CatalogPlaylist; related: boolean }[] = [], skipped: string[] = [], used = new Set<string>();
  for (const share of fp.shares) {
    if (share.isOther) continue;
    const m = chartFor(share.name, charts);
    if (!m) { skipped.push(share.name); continue; }
    if (used.has(m.chart.id)) continue;                              // two genres pointing at one chart
    used.add(m.chart.id);
    rows.push({ genre: share, chart: m.chart, related: m.related });
  }
  return { rows, skipped };
}

/** Personal mixes in the Discover selections: SoundCloud-made playlists that are not genre charts,
 *  "Your Mix ..." / personalized ones first. */
export function personalMixes(sections: CatalogSection[]): CatalogPlaylist[] {
  const all = sections.flatMap((s) => s.items).filter((p) => p.isSystem && !isGenreChart(p));
  const score = (p: CatalogPlaylist) => { const t = `${p.title} ${p.id}`.toLowerCase(); return t.includes('your mix') || t.includes('personalized') ? 0 : t.includes('mix') ? 1 : 2; };
  const seen = new Set<string>();
  return all.filter((p) => (seen.has(p.id) ? false : (seen.add(p.id), true)))
    .map((p, i) => ({ p, i })).sort((a, b) => score(a.p) - score(b.p) || a.i - b.i).map((x) => x.p);
}

/** Little-known tracks (fewer plays than the limit) from the given tracks, each once, at most `max`. */
export function deeperPick(tracks: Track[], maxPlays: number, max: number): Track[] {
  const seen = new Set<number>(), out: Track[] = [];
  for (const t of tracks) {
    if (t.playbackCount > 0 && t.playbackCount < maxPlays && t.permalinkUrl !== null && !seen.has(t.id)) {
      seen.add(t.id); out.push(t);
      if (out.length === max) break;
    }
  }
  return out;
}

export const shuffled = <T,>(a: T[], rnd: () => number = Math.random): T[] => {
  const r = [...a];
  for (let i = r.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [r[i], r[j]] = [r[j], r[i]]; }
  return r;
};

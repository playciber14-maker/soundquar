// What to play for an address pasted into the search box or a playlist card's Play button (0.8.0: the own player plays
// these too; the site used to open them). The site's API answers with a track, or with a playlist whose first tracks come in
// full and the rest as bare ids: those are loaded 50 at a time while the first ones already play.
import { parseTrack, type Track } from '../models';
import type { DataApi } from '../data';

/** A list to play: every id in order, and the tracks already known in full. */
export interface Opened { ids: number[]; full: Track[] }

export interface Resolver {
  /** A soundcloud.com address: a track or a list; null when it is neither (a profile, a page). */
  byUrl(url: string): Promise<Opened | null>;
  /** A playlist, album, chart or mix by its id (a number) or, for SoundCloud-made ones, its urn. */
  playlist(id: string, isSystem: boolean): Promise<Opened | null>;
  /** Full tracks for bare ids, in order; ids the site does not return (deleted, private) are left out. */
  tracks(ids: number[]): Promise<Track[]>;
}

const isObj = (x: unknown): x is Record<string, unknown> => !!x && typeof x === 'object' && !Array.isArray(x);

/** The answer of /playlists/{id}, /system-playlists/{urn} or a resolved list address. */
export function openedFromList(j: unknown): Opened | null {
  if (!isObj(j) || !Array.isArray(j.tracks)) return null;
  const ids: number[] = [], full: Track[] = [];
  for (const raw of j.tracks) {
    const id = isObj(raw) && typeof raw.id === 'number' && Number.isFinite(raw.id) ? raw.id : undefined;
    if (id === undefined || ids.includes(id)) continue;
    ids.push(id);
    if (isObj(raw) && typeof raw.title === 'string') { const t = parseTrack(raw); if (t) full.push(t); }
  }
  return ids.length > 0 ? { ids, full } : null;
}

/** The answer of /resolve: a track, a list, or something that cannot be played (null). */
export function openedFromResolve(j: unknown): Opened | null {
  if (!isObj(j)) return null;
  if (j.kind === 'track') { const t = parseTrack(j); return t ? { ids: [t.id], full: [t] } : null; }
  if (j.kind === 'playlist' || j.kind === 'system-playlist') return openedFromList(j);
  return null;
}

/** The address for /resolve (the site's own way to turn a page address into a track or a list). */
export const resolvePath = (url: string) => `/resolve?url=${encodeURIComponent(url)}`;

/** The tracks to start with: the known ones from the top of the list, in order (they stop at the first one that is not known). */
export function leadingKnown(o: Opened): Track[] {
  const by = new Map(o.full.map((t) => [t.id, t]));
  const out: Track[] = [];
  for (const id of o.ids) { const t = by.get(id); if (!t) break; out.push(t); }
  return out;
}

/** The ids still to load after `have`, cut into batches of `size`. */
export function batchesAfter(o: Opened, have: Track[], size = 50): number[][] {
  const got = new Set(have.map((t) => t.id));
  const rest = o.ids.filter((id) => !got.has(id));
  const out: number[][] = [];
  for (let i = 0; i < rest.length; i += size) out.push(rest.slice(i, i + size));
  return out;
}

/** The real resolver: the site's API through the app's API client and its data calls. */
export function makeResolver(api: { json<T>(path: string): Promise<T> }, data: Pick<DataApi, 'tracks' | 'playlist'>): Resolver {
  return {
    byUrl: async (url) => openedFromResolve(await api.json<unknown>(resolvePath(url))),
    playlist: async (id, isSystem) => openedFromList(await data.playlist(id, isSystem)),
    tracks: (ids) => data.tracks(ids),
  };
}

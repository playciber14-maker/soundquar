// Changes the user's own playlists (0.14.0; Mac: PlaylistWriter.swift). The site has no "add one track": it takes the whole list
// again. So the list is read anew, the track is put at its end, the list is written, read once more and compared.
import { ApiError, type ApiClient } from './api';
import { parsePlaylistItem, type PlaylistItem } from './models';

type Json = Record<string, unknown>;
const isObj = (x: unknown): x is Json => !!x && typeof x === 'object' && !Array.isArray(x);

/** The site's own limits (its public code, 2026-12-25). */
export const MAX_TRACKS = 500;
export const MAX_TITLE = 255;

/** What can go wrong when an own playlist is changed. The playlist stays as it was in every case but `lost`. */
export type PlaylistProblem = 'notYours' | 'incomplete' | 'full' | 'noTitle' | 'longTitle' | 'lost';
/** "без 1 трека", "без 5 треков". */
export const tracksWord = (n: number) => (n % 10 === 1 && n % 100 !== 11 ? 'трека' : 'треков');
const TEXT: Record<PlaylistProblem, (n: number) => string> = {
  notYours: () => 'Это не твой плейлист.',
  incomplete: () => 'SoundCloud отдал список не целиком. Плейлист не изменён, попробуй ещё раз.',
  full: () => `В плейлисте уже ${MAX_TRACKS} треков, больше SoundCloud не разрешает.`,
  noTitle: () => 'Введи название.',
  longTitle: () => `Название длиннее ${MAX_TITLE} знаков.`,
  lost: (n) => `SoundCloud сохранил плейлист без ${n} ${tracksWord(n)}. Проверь его на сайте.`,
};
export class PlaylistError extends Error {
  constructor(public problem: PlaylistProblem, public count = 0) { super(TEXT[problem](count)); this.name = 'PlaylistError'; }
}

/** The answer did not come: nobody knows whether the site made the change. */
export const isUnsure = (e: unknown) => e instanceof ApiError && ['timeout', 'network', 'exception', 'failed', 'bad_parts', 'too_big', 'disposed', 'bad_json'].includes(e.code);

/** What went wrong, in words for a message about a playlist. */
export function playlistMessage(e: unknown): string {
  if (e instanceof PlaylistError) return e.message;
  const code = e instanceof ApiError ? e.code : '';
  if (code === 'no_auth' || code === 'no_bridge') return 'Войди в SoundCloud: Настройки, «Вход в SoundCloud».';
  if (code === 'timeout') return 'SoundCloud не ответил вовремя.';
  if (code === 'network') return 'Нет связи с SoundCloud.';
  if (code.startsWith('http_')) return `SoundCloud ответил ошибкой (${code.slice(5)}).`;
  return 'Ответ SoundCloud не удалось прочитать.';
}

/** A title as the site takes it: one line, no spaces around, not empty, at most 255 signs. */
export function cleanTitle(raw: string): string {
  // eslint-disable-next-line no-control-regex
  const t = raw.replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ').trim();
  if (!t) throw new PlaylistError('noTitle');
  if (t.length > MAX_TITLE) throw new PlaylistError('longTitle');
  return t;
}

/** The numbers of ALL tracks of a playlist, in order. The site replaces the whole list when a track is added, so a list that is
 *  not surely whole (an entry without a number, fewer entries than `track_count` says) is an error, never a guess. */
export function wholeList(json: unknown, me: number): number[] {
  if (!isObj(json)) throw new PlaylistError('incomplete');
  const owner = json.user_id ?? (isObj(json.user) ? json.user.id : undefined);
  if (typeof owner !== 'number') throw new PlaylistError('incomplete');
  if (owner !== me) throw new PlaylistError('notYours');
  const { tracks, track_count: count } = json;
  if (!Array.isArray(tracks) || typeof count !== 'number') throw new PlaylistError('incomplete');
  const ids = tracks.map((t) => (isObj(t) ? t.id : undefined)).filter((id): id is number => Number.isSafeInteger(id) && (id as number) > 0);
  if (ids.length !== tracks.length || ids.length < count || new Set(ids).size !== ids.length) throw new PlaylistError('incomplete');
  return ids;
}

/** SoundCloud as the writer needs it; the tests use a pretend one. */
export interface PlaylistSite {
  me(): Promise<number>;
  read(id: number): Promise<unknown>;
  create(title: string, isPrivate: boolean, tracks: number[]): Promise<unknown>;
  write(id: number, tracks: number[]): Promise<void>;
}
export type Added = { kind: 'added'; count: number } | { kind: 'already' };

const LOOKS = 4;                                // reads after a write: the site may show a change a little later

export class PlaylistWriter {
  private last: Promise<unknown> = Promise.resolve();

  constructor(private site: PlaylistSite, private pause: () => Promise<void> = () => new Promise((r) => setTimeout(r, 700))) {}

  /** Runs `work` after everything asked for before it. */
  private inTurn<T>(work: () => Promise<T>): Promise<T> {
    const mine = this.last.then(work);
    this.last = mine.catch(() => undefined);
    return mine;
  }

  add(track: number, playlist: number): Promise<Added> {
    return this.inTurn(async () => {
      const me = await this.site.me();
      const old = wholeList(await this.site.read(playlist), me);
      if (old.includes(track)) return { kind: 'already' };
      if (old.length >= MAX_TRACKS) throw new PlaylistError('full');
      const next = [...old, track];
      let refused: unknown = null;
      try { await this.site.write(playlist, next); } catch (e) { refused = e; }
      // what the site really has now: also after an error (the answer may have been lost on the way, not the change)
      let now: number[] | null = null;
      for (let look = 0; look < LOOKS; look++) {
        if (look > 0) await this.pause();
        try { now = wholeList(await this.site.read(playlist), me); } catch { continue; }
        if (now.includes(track) || refused !== null) break;
      }
      if (now?.includes(track)) {
        const have = new Set(now), gone = old.filter((id) => !have.has(id)).length;
        if (gone > 0) throw new PlaylistError('lost', gone);
        return { kind: 'added', count: now.length };
      }
      if (refused !== null) throw refused;
      return { kind: 'added', count: next.length };          // the site took it, but did not show it yet
    });
  }

  /** Makes a playlist and returns it as the site answered. */
  async create(raw: string, isPrivate: boolean, tracks: number[]): Promise<PlaylistItem> {
    const title = cleanTitle(raw);
    return this.inTurn(async () => {
      const json = await this.site.create(title, isPrivate, tracks);
      const p = parsePlaylistItem({ playlist: json });
      if (!p) throw new ApiError('bad_json');
      if (p.ownerId === 0) p.ownerId = await this.site.me();
      if (p.trackCount === 0) p.trackCount = tracks.length;
      if (isObj(json) && typeof json.public !== 'boolean') p.isPublic = typeof json.sharing === 'string' ? json.sharing === 'public' : !isPrivate;
      return p;
    });
  }
}

/** The real site behind `PlaylistWriter`. */
export function playlistSite(api: Pick<ApiClient, 'json' | 'write'>, me: () => Promise<number>): PlaylistSite {
  return {
    me,
    read: (id) => api.json(`/playlists/${id}?representation=full`),
    create: async (title, isPrivate, tracks) => {
      try { return JSON.parse(await api.write({ kind: 'newPlaylist', title, isPrivate, tracks })) as unknown; }
      catch (e) { throw e instanceof SyntaxError ? new ApiError('bad_json') : e; }
    },
    write: async (id, tracks) => { await api.write({ kind: 'setTracks', playlistId: id, tracks }); },
  };
}

// What the own player needs from the account, built on the app's API client: the like heart, the play report and
// "more tracks" for the end of the queue.
import { ApiError, type ApiClient } from '../api';
import { parseTrack, type Track } from '../models';
import { LikeStore } from './likes';

export interface LikeBackend {
  isLiked(id: number): Promise<boolean | null>;
  set(track: Track, on: boolean): Promise<void>;
}
export interface Backends {
  likes: LikeBackend;
  report(track: Track): void;
  more(last: Track): Promise<Track[]>;
}

type Api = Pick<ApiClient, 'json' | 'write'>;
/** One line for the log file (play-diag.txt): a kind, a code with details (no addresses, no names), the try number. */
export type NativeLog = (outcome: 'history' | 'like' | 'engine_start' | 'engine_retry' | 'engine_site', code: string, attempt: number) => void;
/** A short word for what went wrong, for the log. */
export function errorCode(e: unknown): string {
  const code = (e as { code?: unknown } | null)?.code;
  return typeof code === 'string' && code ? code : `engine ${e instanceof Error ? e.message : String(e)}`.slice(0, 200);
}
const MAX_ID_PAGES = 40;

export function makeBackends(api: Api, log: NativeLog = () => undefined): Backends {
  let me: number | null = null;
  const myId = async () => {
    if (me !== null) return me;
    const j = await api.json<{ id?: unknown }>('/me');
    if (!j || typeof j.id !== 'number') throw new ApiError('bad_json');
    return (me = j.id);
  };
  const store = new LikeStore(async () => {
    const ids = new Set<number>();
    let next: string | null = '/me/track_likes/ids?limit=5000&linked_partitioning=1';
    for (let page = 0; next && page < MAX_ID_PAGES; page++) {
      const j: { collection?: unknown; next_href?: unknown } = await api.json(next);
      const got = Array.isArray(j?.collection) ? j.collection.filter((x): x is number => typeof x === 'number') : [];
      got.forEach((x) => ids.add(x));
      next = got.length > 0 && typeof j.next_href === 'string' && j.next_href ? j.next_href : null;
    }
    return ids;
  });
  return {
    likes: {
      isLiked: (id) => store.isLiked(id),
      async set(track, on) {
        try {
          await api.write({ kind: 'like', userId: await myId(), trackId: track.id, on });
        } catch (e) { log('like', errorCode(e), 1); throw e; }
        log('like', 'ok', 1);
        store.set(track.id, on);
      },
    },
    // the site does the same when a track starts; a failed report is not worth a message, only a line in the log
    report: (t) => { void api.write({ kind: 'play', trackId: t.id }).then(() => log('history', 'ok', 1), (e) => log('history', errorCode(e), 1)); },
    async more(last) {
      try {
        const j = await api.json<{ collection?: unknown }>(`/tracks/${last.id}/related?limit=20&linked_partitioning=1`);
        const items = Array.isArray(j?.collection) ? j.collection : [];
        return items.map(parseTrack).filter((t): t is Track => t !== null);
      } catch { return []; }
    },
  };
}

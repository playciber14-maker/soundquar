// Saved page data, so the Library opens instantly and refreshes in the background (Mac: DiskCache.swift).
// Only what the pages display is stored (titles, links, covers, counts); never tokens or headers.
// The real store is IndexedDB in the app's own profile (on disk); tests use a memory store.
// Anything unreadable, of another format version or of the wrong shape is ignored.

export interface TextStore {
  get(name: string): Promise<string | null>;
  set(name: string, text: string): Promise<void>;
  clear(): Promise<void>;
}

/** Bump when a saved shape changes in a way old copies cannot be read into. */
export const CACHE_VERSION = 1;

interface Envelope<T> { version: number; savedAt: number; userId: number | null; value: T }
export interface Saved<T> { savedAt: number; userId: number | null; value: T }

export async function saveCache<T>(store: TextStore, name: string, value: T, userId: number | null, now: number): Promise<boolean> {
  const env: Envelope<T> = { version: CACHE_VERSION, savedAt: now, userId, value };
  try { await store.set(name, JSON.stringify(env)); return true; } catch { return false; }
}

/** The saved value, or null if there is none, it is unreadable, or it has another version or shape. */
export async function loadCache<T>(store: TextStore, name: string, valid: (x: unknown) => x is T): Promise<Saved<T> | null> {
  let text: string | null;
  try { text = await store.get(name); } catch { return null; }
  if (!text) return null;
  try {
    const env = JSON.parse(text) as Partial<Envelope<unknown>> | null;
    if (!env || typeof env !== 'object' || env.version !== CACHE_VERSION || typeof env.savedAt !== 'number') return null;
    if (env.userId !== null && typeof env.userId !== 'number') return null;
    if (!valid(env.value)) return null;
    return { savedAt: env.savedAt, userId: env.userId ?? null, value: env.value };
  } catch { return null; }
}

export async function clearCache(store: TextStore): Promise<void> {
  try { await store.clear(); } catch { /* nothing to clear */ }
}

export class MemoryStore implements TextStore {
  data = new Map<string, string>();
  async get(n: string) { return this.data.get(n) ?? null; }
  async set(n: string, t: string) { this.data.set(n, t); }
  async clear() { this.data.clear(); }
}

/** IndexedDB in the app's profile. If it is not available (blocked), saving is skipped and loading finds nothing. */
export function idbStore(dbName = 'soundquar-cache'): TextStore {
  const open = () => new Promise<IDBDatabase>((resolve, reject) => {
    const r = indexedDB.open(dbName, 1);
    r.onupgradeneeded = () => { r.result.createObjectStore('pages'); };
    r.onsuccess = () => resolve(r.result);
    r.onerror = () => reject(r.error);
  });
  const run = async <T,>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> => {
    const db = await open();
    try {
      return await new Promise<T>((resolve, reject) => {
        const tx = db.transaction('pages', mode);
        const req = fn(tx.objectStore('pages'));
        tx.oncomplete = () => resolve(req.result);
        tx.onerror = () => reject(tx.error);
        tx.onabort = () => reject(tx.error);
      });
    } finally { db.close(); }
  };
  return {
    get: async (n) => { const v = await run('readonly', (s) => s.get(n)); return typeof v === 'string' ? v : null; },
    set: async (n, t) => { await run('readwrite', (s) => s.put(t, n)); },
    clear: async () => { await run('readwrite', (s) => s.clear()); },
  };
}

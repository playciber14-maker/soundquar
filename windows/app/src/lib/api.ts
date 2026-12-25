// Reads SoundCloud data through the site's own page (see bridge.js __sqFetch and rules.rs apiGet).
import type { Transport } from './store';

/** How long the app waits for the site window to become ready: this many tries, half a second apart. */
export const READY_TRIES = 60;

/** A long playlist takes the site longer to save than other things. */
export const LIST_TIMEOUT_MS = 40_000;

export type WriteOp =
  | { kind: 'play'; trackId: number }
  | { kind: 'like'; userId: number; trackId: number; on: boolean }
  | { kind: 'newPlaylist'; title: string; isPrivate: boolean; tracks: number[] }
  | { kind: 'setTracks'; playlistId: number; tracks: number[] };
/** The shapes rules.rs lets through. */
function writeArgs(id: string, op: WriteOp): unknown[] {
  switch (op.kind) {
    case 'play': return [id, 'play', op.trackId];
    case 'like': return [id, 'like', op.userId, op.trackId, op.on];
    case 'newPlaylist': return [id, 'newPlaylist', op.title, op.isPrivate, op.tracks];
    case 'setTracks': return [id, 'setTracks', op.playlistId, op.tracks];
  }
}

export class ApiError extends Error {
  constructor(public code: string, public detail = '') { super(code); this.name = 'ApiError'; }
}

export interface ApiOptions {
  timeoutMs?: number;                         // one try, default 20 s
  concurrency?: number;                       // calls in flight at once, default 4
  maxText?: number;                           // refuse answers longer than this many characters
  sleep?: (ms: number) => Promise<void>;      // injectable for tests
}

interface Pending {
  parts: (string | undefined)[];
  got: number;
  length: number;
  n: number;
  resolve: (text: string) => void;
  reject: (e: ApiError) => void;
  timer: ReturnType<typeof setTimeout>;
}

export const userMessage = (e: unknown): string => {
  const code = e instanceof ApiError ? e.code : 'unknown';
  if (code === 'no_auth' || code === 'no_bridge') return 'Войди в SoundCloud (Настройки → Войти) и открой любую страницу сайта, затем повтори.';
  if (code === 'timeout') return 'SoundCloud не ответил вовремя. Нажми «Обновить».';
  if (code.startsWith('http_')) return `SoundCloud ответил ошибкой (${code.slice(5)}).`;
  if (code === 'bad_json') return 'Ответ SoundCloud в неожиданном формате.';
  return 'Не удалось получить данные (' + code + ').';
};

export class ApiClient {
  private pending = new Map<string, Pending>();
  private queue: (() => void)[] = [];
  private active = 0;
  private seq = 0;
  private off: () => void;
  private born = Date.now();
  private answered = false;
  private misses = 0;
  private lastMiss = '';
  private timeoutMs: number;
  private concurrency: number;
  private maxText: number;
  private sleep: (ms: number) => Promise<void>;
  readonly salt = Math.random().toString(36).slice(2, 8);

  constructor(private t: Transport, o: ApiOptions = {}) {
    this.timeoutMs = o.timeoutMs ?? 20_000;
    this.concurrency = o.concurrency ?? 4;
    this.maxText = o.maxText ?? 8_000_000;
    this.sleep = o.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms)));
    this.off = t.onMessage((m) => this.onMessage(m));
  }

  dispose() {
    this.off();
    for (const p of this.pending.values()) { clearTimeout(p.timer); p.reject(new ApiError('disposed')); }
    this.pending.clear();
  }

  private onMessage(m: unknown) {
    if (!m || typeof m !== 'object') return;
    const o = m as { apiResult?: unknown; i?: unknown; n?: unknown; data?: unknown; error?: unknown };
    if (typeof o.apiResult !== 'string') return;
    const p = this.pending.get(o.apiResult);
    if (!p) return;                                              // not ours, or already finished
    const finish = (fn: () => void) => { clearTimeout(p.timer); this.pending.delete(o.apiResult as string); fn(); };
    if (typeof o.error === 'string') return finish(() => p.reject(new ApiError(o.error as string)));
    if (typeof o.i !== 'number' || typeof o.n !== 'number' || typeof o.data !== 'string') return;
    if (!Number.isInteger(o.i) || !Number.isInteger(o.n) || o.n < 1 || o.n > 5000 || o.i < 0 || o.i >= o.n) return;
    if (p.n === 0) { p.n = o.n; p.parts = new Array(o.n); }
    if (p.n !== o.n) return finish(() => p.reject(new ApiError('bad_parts')));
    if (p.parts[o.i] !== undefined) return;                       // a repeated piece
    p.parts[o.i] = o.data; p.got++; p.length += o.data.length;
    if (p.length > this.maxText) return finish(() => p.reject(new ApiError('too_big')));
    if (p.got === p.n) finish(() => p.resolve(p.parts.join('')));
  }

  /** `urgent`: someone is waiting to hear music; it does not stand behind the pages that load at start. */
  private slot(urgent = false): Promise<void> {
    if (urgent || this.active < this.concurrency) { this.active++; return Promise.resolve(); }
    return new Promise((r) => this.queue.push(() => { this.active++; r(); }));
  }
  private release() {
    this.active--;
    if (this.active < this.concurrency) this.queue.shift()?.();
  }

  private async once(target: string, urgent: boolean): Promise<string> {
    return this.request((id) => ['apiGet', [id, target]], urgent);
  }

  private async request(make: (id: string) => [string, unknown[]], urgent = false, timeoutMs = this.timeoutMs): Promise<string> {
    await this.slot(urgent);
    try {
      const id = `r${++this.seq}_${this.salt}`;
      return await new Promise<string>((resolve, reject) => {
        const timer = setTimeout(() => { this.pending.delete(id); reject(new ApiError('timeout')); }, timeoutMs);
        this.pending.set(id, { parts: [], got: 0, length: 0, n: 0, resolve, reject, timer });
        const [name, args] = make(id);
        this.t.call(name, args).catch((why: unknown) => {
          const p = this.pending.get(id);
          if (p) { clearTimeout(p.timer); this.pending.delete(id); p.reject(new ApiError('call_failed', String(why).slice(0, 120))); }
        });
      });
    } finally {
      this.release();
    }
  }

  /** The answer as text. While the site is still loading or not signed in, it tries again for a while. */
  async get(target: string, urgent = false): Promise<string> {
    for (let attempt = 0; ; attempt++) {
      try {
        const text = await this.once(target, urgent);
        this.ready();
        return text;
      } catch (e) {
        const code = e instanceof ApiError ? e.code : '';
        if (this.notReady(e) && attempt < READY_TRIES) { await this.sleep(500); continue; }
        if (code === 'timeout' && attempt < 2) continue;
        throw e;
      }
    }
  }

  /** The site window is still starting: nothing reached SoundCloud, so asking again is safe. A refused command (a rule) is not that. */
  private notReady(e: unknown): boolean {
    if (!(e instanceof ApiError)) return false;
    const early = e.code === 'no_auth' || e.code === 'no_bridge' || (e.code === 'call_failed' && !/not_allowed|bad_|unknown/.test(e.detail));
    if (early && !this.answered) { this.misses++; this.lastMiss = e.detail || e.code; }
    return early;
  }

  /** The first answer after the start goes to the log: how long it took and what was in the way. */
  private ready() {
    if (this.answered) return;
    this.answered = true;
    try {
      this.t.diag?.({ code: `ok after=${Date.now() - this.born}ms misses=${this.misses} last=${this.lastMiss || 'none'}`, attempt: 1, outcome: 'ready', signedIn: null });
    } catch { /* the log is a help, never a failure */ }
  }

  /**
   * The app's writes to the account (api-bridge.js): a played track, a like, a new playlist, the tracks of an own playlist. Plain
   * numbers, a title and yes/no only. The answer is "ok", or what the site says about the new playlist (JSON).
   * A write is not repeated by itself: only the wait for the page to be ready is (so a like never happens twice).
   */
  async write(op: WriteOp): Promise<string> {
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.request((id) => ['apiWrite', writeArgs(id, op)], op.kind !== 'play', op.kind === 'newPlaylist' || op.kind === 'setTracks' ? Math.max(this.timeoutMs, LIST_TIMEOUT_MS) : undefined);
      } catch (e) {
        if (this.notReady(e) && attempt < READY_TRIES) { await this.sleep(500); continue; }
        throw e;
      }
    }
  }

  async json<T = unknown>(target: string, urgent = false): Promise<T> {
    const text = await this.get(target, urgent);
    try { return JSON.parse(text) as T; } catch { throw new ApiError('bad_json'); }
  }

  /** Follows `next_href` and returns up to `maxItems` raw items of `collection`. */
  async collect(path: string, o: { pageSize?: number; maxItems?: number; maxPages?: number } = {}): Promise<unknown[]> {
    const { pageSize = 50, maxItems = 500, maxPages = 60 } = o;
    const items: unknown[] = [];
    let next: string | null = `${path}${path.includes('?') ? '&' : '?'}limit=${pageSize}&linked_partitioning=1`;
    for (let page = 0; next && items.length < maxItems && page < maxPages; page++) {
      const j: { collection?: unknown; next_href?: unknown } | null = await this.json(next);
      if (!j || typeof j !== 'object') throw new ApiError('bad_json');
      if (Array.isArray(j.collection)) items.push(...j.collection);
      next = typeof j.next_href === 'string' && j.next_href ? j.next_href : null;
    }
    return items.slice(0, maxItems);
  }
}

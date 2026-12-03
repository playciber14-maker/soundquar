import type { Transport } from './store';

/** Reads SoundCloud data through the site's own page (see bridge.js __sqFetch and rules.rs apiGet). */
export class ApiError extends Error {
  constructor(public code: string) { super(code); this.name = 'ApiError'; }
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

  private slot(): Promise<void> {
    if (this.active < this.concurrency) { this.active++; return Promise.resolve(); }
    return new Promise((r) => this.queue.push(() => { this.active++; r(); }));
  }
  private release() {
    this.active--;
    this.queue.shift()?.();
  }

  private async once(target: string): Promise<string> {
    await this.slot();
    try {
      const id = `r${++this.seq}_${this.salt}`;
      return await new Promise<string>((resolve, reject) => {
        const timer = setTimeout(() => { this.pending.delete(id); reject(new ApiError('timeout')); }, this.timeoutMs);
        this.pending.set(id, { parts: [], got: 0, length: 0, n: 0, resolve, reject, timer });
        this.t.call('apiGet', [id, target]).catch(() => {
          const p = this.pending.get(id);
          if (p) { clearTimeout(p.timer); this.pending.delete(id); p.reject(new ApiError('call_failed')); }
        });
      });
    } finally {
      this.release();
    }
  }

  /** The answer as text. While the site is still loading or not signed in, it tries again for a while. */
  async get(target: string): Promise<string> {
    for (let attempt = 0; ; attempt++) {
      try {
        return await this.once(target);
      } catch (e) {
        const code = e instanceof ApiError ? e.code : '';
        if ((code === 'no_auth' || code === 'no_bridge') && attempt < 15) { await this.sleep(500); continue; }
        if (code === 'timeout' && attempt < 2) continue;
        throw e;
      }
    }
  }

  async json<T = unknown>(target: string): Promise<T> {
    const text = await this.get(target);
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

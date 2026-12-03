// A pretend site for tests: answers api paths with invented data, in pieces, like the real page does.
import type { Transport } from './store';

export type Handler = (path: string, query: URLSearchParams) => unknown;

export class FakeSite implements Transport {
  requests: string[] = [];
  routes = new Map<string, Handler>();
  held = new Set<string>();                    // path prefixes whose answers wait until release()
  private waiting: (() => void)[] = [];
  failing = new Set<string>();                 // path prefixes that answer with an error
  private cbs = new Set<(m: unknown) => void>();
  call(_name: string, args?: unknown[]) {
    const [id, target] = args as [string, string];
    this.requests.push(target);
    queueMicrotask(() => {
      const u = new URL(target, 'https://api-v2.soundcloud.com');
      for (const h of this.held) if (u.pathname.startsWith(h)) { this.waiting.push(() => this.answer(id, u)); return; }
      this.answer(id, u);
    });
    return Promise.resolve();
  }
  /** Lets the held answers through (they arrive now, after answers that were not held). */
  release() { this.held.clear(); const w = this.waiting; this.waiting = []; w.forEach((f) => f()); }
  private answer(id: string, u: URL) {
    {
      for (const f of this.failing) if (u.pathname.startsWith(f)) return this.emit({ apiResult: id, error: f === '/me' ? 'no_auth' : 'http_500' });
      const h = this.routes.get(u.pathname);
      if (!h) return this.emit({ apiResult: id, error: 'http_404' });
      const text = JSON.stringify(h(u.pathname, u.searchParams));
      for (let i = 0, n = Math.ceil(text.length / 500) || 1; i < n; i++) this.emit({ apiResult: id, i, n, data: text.slice(i * 500, (i + 1) * 500) });
    }
  }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  list(path: string, items: unknown[]) {
    this.routes.set(path, (p, q) => {
      const limit = Number(q.get('limit') ?? 50), offset = Number(q.get('offset') ?? 0);
      const next = offset + limit < items.length ? `https://api-v2.soundcloud.com${p}?limit=${limit}&offset=${offset + limit}&linked_partitioning=1` : null;
      return { collection: items.slice(offset, offset + limit), next_href: next };
    });
  }
  count(prefix: string) { return this.requests.filter((r) => new URL(r, 'https://api-v2.soundcloud.com').pathname.startsWith(prefix)).length; }
}

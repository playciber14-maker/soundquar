// Checks of the user's own playlists (0.14.0) on a pretend SoundCloud: whatever goes wrong, no track of a playlist is lost.
import { describe, expect, test, vi } from 'vitest';
import { ApiError } from './api';
import type { PlaylistItem, Track } from './models';
import { PlaylistBook, SLOW_MS } from './playlist-book';
import { PlaylistError, PlaylistWriter, cleanTitle, playlistSite, tracksWord, wholeList, type PlaylistSite } from './playlist-writer';
import { track } from './native/testkit';

type Json = Record<string, unknown>;
/** A SoundCloud of a few playlists that can fail in every way the real one could. */
class PretendSite implements PlaylistSite {
  lists = new Map<number, number[]>();
  owner = new Map<number, number>();
  writes: number[][] = [];
  reads = 0;
  spoil: ((j: Json) => Json) | null = null;     // what a read answers instead
  refuse: Error | null = null;                  // a write is refused, nothing changes
  breakAfter = false;                           // a write is made, but its answer is lost
  drop = 0;                                     // a write silently loses that many old tracks
  lag = 0;                                      // so many reads after a write still show the old list
  slow = false;
  private old = new Map<number, number[]>();
  private stale = 0;
  private wait = () => (this.slow ? new Promise((r) => setTimeout(r, 3)) : Promise.resolve());
  async me() { return 7; }
  async read(id: number) {
    this.reads++;
    await this.wait();
    let ids = this.lists.get(id);
    if (!ids) throw new ApiError('http_404');
    if (this.stale > 0 && this.old.has(id)) { this.stale--; ids = this.old.get(id)!; }
    const j: Json = { id, user_id: this.owner.get(id) ?? 7, track_count: ids.length, tracks: ids.map((x, i) => (i < 5 ? { id: x, title: `t${x}` } : { id: x })) };
    return this.spoil?.(j) ?? j;
  }
  async create(title: string, isPrivate: boolean, tracks: number[]): Promise<unknown> {
    if (this.refuse) throw this.refuse;
    const id = 900 + this.lists.size;
    this.lists.set(id, tracks);
    return { id, title, public: !isPrivate, track_count: tracks.length, user_id: 7 };
  }
  async write(id: number, tracks: number[]) {
    await this.wait();
    if (this.refuse) throw this.refuse;
    this.writes.push(tracks);
    this.old.set(id, this.lists.get(id)!); this.stale = this.lag;
    this.lists.set(id, tracks.slice(this.drop));
    if (this.breakAfter) throw new ApiError('timeout');
  }
}
const range = (a: number, b: number) => Array.from({ length: b - a + 1 }, (_, i) => a + i);
const seventeen = range(101, 117);
function made(list: number[], set: (s: PretendSite) => void = () => undefined) {
  const s = new PretendSite(); s.lists.set(1, list); set(s);
  return { s, w: new PlaylistWriter(s, () => Promise.resolve()) };
}
const problem = async (p: Promise<unknown>) => { try { await p; return 'none'; } catch (e) { return e instanceof PlaylistError ? `${e.problem}${e.count || ''}` : (e as ApiError).code; } };

describe('a track goes into a playlist', () => {
  test('at the end, the rest stays in order; written once, read before and after', async () => {
    const { s, w } = made(seventeen);
    expect(await w.add(5, 1)).toEqual({ kind: 'added', count: 18 });
    expect(s.lists.get(1)).toEqual([...seventeen, 5]);
    expect([s.writes.length, s.reads]).toEqual([1, 2]);
  });
  test('a track that is there is not written again', async () => {
    const { s, w } = made(seventeen);
    expect(await w.add(110, 1)).toEqual({ kind: 'already' });
    expect(s.writes).toEqual([]);
  });
  test('into an empty one', async () => {
    const { s, w } = made([]);
    expect(await w.add(5, 1)).toEqual({ kind: 'added', count: 1 });
    expect(s.lists.get(1)).toEqual([5]);
  });
  test('500 tracks: nothing is written; the 500th still fits', async () => {
    const a = made(range(1, 500));
    expect(await problem(a.w.add(9999, 1))).toBe('full');
    expect(a.s.writes).toEqual([]);
    const b = made(range(1, 499));
    expect(await b.w.add(9999, 1)).toEqual({ kind: 'added', count: 500 });
  });
});

describe('a list that did not come whole is never written back', () => {
  const list = (j: Json) => j.tracks as Json[];
  const put = (j: Json, i: number, t: Json) => ({ ...j, tracks: list(j).map((x, k) => (k === i ? t : x)) });
  const bad: [string, (j: Json) => Json][] = [
    ['fewer tracks than its number says', (j) => ({ ...j, tracks: list(j).slice(0, 12) })],
    ['one entry without a number', (j) => put(j, 6, { title: 'deleted' })],
    ['one entry without a number, not counted', (j) => ({ ...put(j, 6, { title: 'deleted' }), track_count: 16 })],
    ['one entry with number 0', (j) => put(j, 6, { id: 0 })],
    ['one entry with a number in quotes', (j) => put(j, 6, { id: '107' })],
    ['one empty entry', (j) => ({ ...j, tracks: list(j).map((x, k) => (k === 6 ? null : x)) })],
    ['no list at all', ({ tracks: _t, ...j }) => { void _t; return j; }],
    ['no number of tracks', ({ track_count: _c, ...j }) => { void _c; return j; }],
    ['no owner', ({ user_id: _u, ...j }) => { void _u; return j; }],
    ['a track twice', (j) => put(j, 6, list(j)[5])],
    ['not an object', () => [] as never],
  ];
  test.each(bad)('%s', async (_name, spoil) => {
    const { s, w } = made(seventeen, (x) => { x.spoil = spoil; });
    expect(await problem(w.add(5, 1))).toBe('incomplete');
    expect(s.writes).toEqual([]);
    expect(s.lists.get(1)).toEqual(seventeen);
  });
  test("another person's is not touched, a missing one is an error", async () => {
    const { s, w } = made(seventeen, (x) => { x.owner.set(1, 8); });
    expect(await problem(w.add(5, 1))).toBe('notYours');
    expect(await problem(w.add(5, 77))).toBe('http_404');
    expect(s.writes).toEqual([]);
  });
  test('the owner may stand inside `user`', () => {
    expect(wholeList({ user: { id: 7 }, track_count: 2, tracks: [{ id: 1 }, { id: 2 }] }, 7)).toEqual([1, 2]);
  });
});

describe('writing goes wrong', () => {
  test('a refusal is told, nothing changed', async () => {
    const { s, w } = made(seventeen, (x) => { x.refuse = new ApiError('http_403'); });
    expect(await problem(w.add(5, 1))).toBe('http_403');
    expect(s.lists.get(1)).toEqual(seventeen);
  });
  test('the answer was lost, the change was not: seen and not repeated', async () => {
    const { s, w } = made(seventeen, (x) => { x.breakAfter = true; });
    expect(await w.add(5, 1)).toEqual({ kind: 'added', count: 18 });
    expect(s.writes.length).toBe(1);
  });
  test('a site that shows the change late is waited for', async () => {
    const { s, w } = made(seventeen, (x) => { x.lag = 2; });
    expect(await w.add(5, 1)).toEqual({ kind: 'added', count: 18 });
    expect([s.writes.length, s.reads]).toEqual([1, 4]);
  });
  test('never shown, never refused: taken as done, not written twice', async () => {
    const { s, w } = made(seventeen, (x) => { x.lag = 99; });
    expect(await w.add(5, 1)).toEqual({ kind: 'added', count: 18 });
    expect([s.writes.length, s.reads]).toEqual([1, 5]);
  });
  test("a loss on the site's side is told, also when it shows only later", async () => {
    expect(await problem(made(seventeen, (x) => { x.drop = 3; }).w.add(5, 1))).toBe('lost3');
    expect(await problem(made(seventeen, (x) => { x.drop = 3; x.lag = 1; }).w.add(5, 1))).toBe('lost3');
  });
  test('six at once: one after another, none overwrites another; a failed one does not stop the next', async () => {
    const { s, w } = made(seventeen, (x) => { x.slow = true; });
    await Promise.all(range(1, 6).map((t) => w.add(t, 1)));
    expect(s.lists.get(1)).toEqual([...seventeen, 1, 2, 3, 4, 5, 6]);
    s.refuse = new ApiError('http_500');
    const failed = problem(w.add(50, 1));
    expect(await failed).toBe('http_500');
    s.refuse = null;
    expect(await w.add(51, 1)).toEqual({ kind: 'added', count: 24 });
  });
});

describe('a new playlist', () => {
  test('the name is one trimmed line, not empty, at most 255 signs', () => {
    expect(cleanTitle('  Ночь \n')).toBe('Ночь');
    expect(cleanTitle('a\tb\u0007c')).toBe('a b c');
    expect(cleanTitle('я'.repeat(255)).length).toBe(255);
    expect(() => cleanTitle(' \n ')).toThrow('Введи название.');
    expect(() => cleanTitle('я'.repeat(256))).toThrow('длиннее 255');
  });
  test('closed, own, with its first track; or open', async () => {
    const { s, w } = made([]);
    const p = await w.create(' Дорога ', true, [5]);
    expect(p).toMatchObject({ title: 'Дорога', isPublic: false, trackCount: 1, ownerId: 7, isAlbum: false });
    expect(s.lists.get(p.id)).toEqual([5]);
    expect((await w.create('Всем', false, [])).isPublic).toBe(true);
  });
  test('what the answer lacks is filled in', async () => {
    const { s, w } = made([]);
    s.create = async (title) => ({ id: 5, title, sharing: 'private' });
    expect(await w.create('a', true, [1, 2])).toMatchObject({ id: 5, ownerId: 7, trackCount: 2, isPublic: false });
    s.create = async (title) => ({ id: 6, title });
    expect((await w.create('a', true, [])).isPublic).toBe(false);
    s.create = async () => ({});
    expect(await problem(w.create('a', true, []))).toBe('bad_json');
  });
  test('the real site: the commands and the reading', async () => {
    const sent: unknown[] = [], read: string[] = [];
    const site = playlistSite({ json: (async (p: string) => { read.push(p); return {}; }) as never, write: async (op) => { sent.push(op); return op.kind === 'newPlaylist' ? '{"id":5}' : 'ok'; } }, async () => 7);
    await site.read(44); await site.write(44, [1, 2]);
    expect(await site.create('a', true, [3])).toEqual({ id: 5 });
    expect(read).toEqual(['/playlists/44?representation=full']);
    expect(sent).toEqual([{ kind: 'setTracks', playlistId: 44, tracks: [1, 2] }, { kind: 'newPlaylist', title: 'a', isPrivate: true, tracks: [3] }]);
    expect(await problem(playlistSite({ json: (async () => ({})) as never, write: async () => 'ok' }, async () => 7).create('a', true, []))).toBe('bad_json');
  });
  test('words', () => { expect([1, 2, 5, 11, 21, 111].map(tracksWord)).toEqual(['трека', 'треков', 'треков', 'треков', 'трека', 'треков']); });
});

describe('what the person sees', () => {
  const item = (id: number, title: string): PlaylistItem => ({ id, title, trackCount: 2, artworkUrl: null, permalinkUrl: null, isAlbum: false, isPublic: false, ownerId: 7, ownerName: '' });
  function setup() {
    const { s, w } = made([101, 102]);
    s.lists.set(2, range(1001, 1500));
    const said: string[] = [], added: number[][] = [], created: [number, number | null][] = [];
    let unsure = 0, opened = 0;
    const book = new PlaylistBook({
      writer: w, say: (t) => said.push(t), onAdded: (t: Track, id, n) => added.push([t.id, id, n]), onCreated: (p, t) => created.push([p.id, t?.id ?? null]),
      onUnsure: () => { unsure++; }, onOpen: () => { opened++; },
    });
    book.follow([item(1, 'Ночь'), item(2, 'Всё подряд')], 'ready');
    return { s, book, said, added, created, unsure: () => unsure, opened: () => opened };
  }
  test('messages: added, already there, full, failed; only a real add is passed on', async () => {
    const { s, book, said, added } = setup(), [a, b] = book.getView().playlists;
    await book.add(track(5), a); await book.add(track(5), a); await book.add(track(5), b);
    expect(said).toEqual(['Добавлено в «Ночь»', 'Уже есть в «Ночь»', 'В «Всё подряд» уже 500 треков, больше SoundCloud не разрешает']);
    s.lists.delete(1);
    await book.add(track(6), a);
    expect(said.at(-1)).toBe('Не добавлено в «Ночь». SoundCloud ответил ошибкой (404).');
    expect(added).toEqual([[5, 1, 3]]);
  });
  test('only a slow answer has a message of its own', async () => {
    vi.useFakeTimers();
    try {
      const { s, book, said } = setup();
      let go = () => undefined as void;
      const read = s.read.bind(s);
      s.read = async (id) => { await new Promise<void>((r) => { go = r; }); return read(id); };
      const p = book.add(track(5), book.getView().playlists[0]);
      await vi.advanceTimersByTimeAsync(SLOW_MS - 10);
      expect(said).toEqual([]);
      await vi.advanceTimersByTimeAsync(20);
      expect(said).toEqual(['Добавляю в «Ночь»…']);
      s.read = read; go();
      await vi.advanceTimersByTimeAsync(5000); await p;
      expect(said).toEqual(['Добавляю в «Ночь»…', 'Добавлено в «Ночь»']);
    } finally { vi.useRealTimers(); }
  });
  test('the card: closed at first; no name, a refusal and no answer stay on it', async () => {
    const { s, book, said, created, unsure } = setup();
    book.openDraft(track(8));
    expect(book.getView().draft).toMatchObject({ isPrivate: true, title: '', saving: false });
    await book.create();
    expect(book.getView().draft?.error).toBe('Введи название.');
    book.setTitle('Дорога');
    expect(book.getView().draft?.error).toBeNull();
    s.refuse = new ApiError('http_500');
    await book.create();
    expect(book.getView().draft).toMatchObject({ title: 'Дорога', saving: false, error: 'Не получилось создать. SoundCloud ответил ошибкой (500).' });
    expect(unsure()).toBe(0);
    s.refuse = new ApiError('timeout');
    await book.create();
    expect(book.getView().draft?.error).toContain('мог появиться');
    expect(unsure()).toBe(1);
    expect(created).toEqual([]);
    s.refuse = null;
    await book.create();
    expect(book.getView().draft).toBeNull();
    expect(created.map((c) => c[1])).toEqual([8]);
    expect(s.lists.get(created[0][0])).toEqual([8]);
    expect(said.at(-1)).toBe('Плейлист «Дорога» создан, трек уже в нём');
  });
  test('a second click does nothing, the card stays open while saving', async () => {
    const { book, created, said } = setup();
    book.openDraft(); book.setTitle('Пусто');
    const first = book.create(), second = book.create();
    book.closeDraft();
    expect(book.getView().draft?.saving).toBe(true);
    await Promise.all([first, second]);
    expect(created.length).toBe(1);
    expect(said).toEqual(['Плейлист «Пусто» создан']);
  });
  test('the choice open / closed is what is sent', async () => {
    const { s, book } = setup(), sent: boolean[] = [], create = s.create.bind(s);
    s.create = async (t, p, l) => { sent.push(p); return create(t, p, l); };
    book.openDraft(); book.setTitle('a'); book.setPrivate(false); await book.create();
    book.openDraft(); book.setTitle('b'); await book.create();
    expect(sent).toEqual([false, true]);
    book.menuOpens();
  });
});

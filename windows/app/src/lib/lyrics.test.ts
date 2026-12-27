import { describe, expect, it } from 'vitest';
import table from '../../../scripts/lyrics-cases.json';
import { LyricsClient, LyricsModel, asksFor, readLoose, readLrc, sameRecording, LyricsBusy, type LyricsPath, type LyricsReply, type LyricsSong } from './lyrics';

const cases = table as unknown as {
  asks: { title: string; user: string; credit: string | null; want: string[][] }[];
  same: { why: string; record: [string, string, number]; title: string; user: string; credit: string | null; duration: number; want: boolean }[];
  lrc: { why: string; text: string; duration: number; want: [number, string, number | null][] }[];
  loose: { text: string; want: string[] | null }[];
};

describe('the table both versions share', () => {
  it('is whole', () => { expect(cases.asks.length).toBeGreaterThan(15); expect(cases.same.length).toBeGreaterThan(15); expect(cases.lrc.length).toBeGreaterThan(6); expect(cases.loose.length).toBeGreaterThan(2); });
  it.each(cases.asks)('asks for "$title" of $user', (c) => { expect(asksFor(c).map((a) => [a.title, a.artist])).toEqual(c.want); });
  it.each(cases.same)('the same recording? $why', (c) => {
    const [title, artist, duration] = c.record;
    expect(asksFor(c).some((a) => sameRecording({ title, artist, duration }, a, c, c.duration))).toBe(c.want);
  });
  it.each(cases.lrc)('lines: $why', (c) => {
    const got = readLrc(c.text, c.duration);
    expect(got.map((l) => [Number(l.t.toFixed(3)), l.text, l.until === undefined ? null : Number(l.until.toFixed(3))])).toEqual(c.want);
  });
  it.each(cases.loose)('words without seconds: $text', (c) => { expect(readLoose(c.text)).toEqual(c.want); });
});

/** A base of a few records that can fail in every way the real one could. */
class PretendBase {
  requests: { path: LyricsPath; query: [string, string][] }[] = [];
  get: unknown = null;                             // null: 404
  search: unknown[] = [];
  refuse: LyricsReply[] = [];                      // these answers come first
  raw: string | null = null;
  down = false;
  gate: Promise<void> | null = null;
  fetch = async (path: LyricsPath, query: [string, string][]): Promise<LyricsReply> => {
    this.requests.push({ path, query });
    const get = this.get, first = this.refuse.shift();
    if (this.gate) await this.gate;
    if (this.down) throw new Error('no network');
    if (first) return first;
    const ok = (body: string) => ({ status: 200, body, retryAfter: null });
    if (this.raw !== null) return ok(this.raw);
    if (path === 'get') return get ? ok(JSON.stringify(get)) : { status: 404, body: '{"statusCode":404,"name":"TrackNotFound"}', retryAfter: null };
    return ok(JSON.stringify(this.search));
  };
  client(pause: (s: number) => Promise<void> = async () => undefined) { return new LyricsClient(this.fetch, pause); }
}
const rec = (o: { title?: string; artist?: string; duration?: number; synced?: string; plain?: string; instrumental?: boolean } = {}) =>
  ({ id: 1, trackName: o.title ?? 'Paper Boats', artistName: o.artist ?? 'Mira Vale', albumName: 'x', duration: o.duration ?? 200, instrumental: o.instrumental ?? false, plainLyrics: o.plain ?? null, syncedLyrics: o.synced ?? null });
const SUNG = '[00:10.00]one\n[00:14.00]two\n[00:19.00]three';
const LINES = { kind: 'timed', lines: [{ t: 10, text: 'one' }, { t: 14, text: 'two' }, { t: 19, text: 'three' }] };
const base = (o: Partial<PretendBase>) => Object.assign(new PretendBase(), o);
const track = { title: 'Paper Boats', user: 'Mira Vale', credit: null };

describe('asking the base', () => {
  it('takes the exact record at the first question and sends only the title, the artist and the length', async () => {
    const b = base({ get: rec({ synced: SUNG, plain: 'one\ntwo' }) });
    expect(await b.client().lyrics(track, 200.3)).toEqual(LINES);
    expect(b.requests).toEqual([{ path: 'get', query: [['track_name', 'Paper Boats'], ['artist_name', 'Mira Vale'], ['duration', '200']] }]);
  });
  it('finds it by search and skips garbage in the list', async () => {
    const b = base({ search: [rec({ title: 'Paper Boats 240' }), rec({ synced: SUNG }), 'junk', { trackName: 5 }, null] });
    expect(await b.client().lyrics(track, 200)).toEqual(LINES);
    expect(b.requests.map((r) => r.path)).toEqual(['get', 'search']);
  });
  it.each([['another length', rec({ duration: 240, synced: SUNG })], ['a remix', rec({ title: 'Paper Boats (Otto Remix)', synced: SUNG })], ['another singer', rec({ artist: 'Hanna Roe', synced: SUNG })]])('never shows the words of %s', async (_, r) => {
    expect(await base({ search: [r], get: r }).client().lyrics(track, 200)).toBeNull();
  });
  it('prefers words with seconds, and shows plain ones when there are no others', async () => {
    expect(await base({ get: rec({ plain: 'one\ntwo' }), search: [rec({ synced: SUNG })] }).client().lyrics(track, 200)).toEqual(LINES);
    expect(await base({ get: rec({ plain: 'one\ntwo' }) }).client().lyrics(track, 200)).toEqual({ kind: 'loose', lines: ['one', 'two'] });
  });
  it('an instrumental is known at once; an unknown track costs three questions, never more than five', async () => {
    const quiet = base({ get: rec({ instrumental: true }) }), empty = new PretendBase(), dash = new PretendBase();
    expect(await quiet.client().lyrics(track, 200)).toBeNull(); expect(quiet.requests).toHaveLength(1);
    expect(await empty.client().lyrics(track, 200)).toBeNull(); expect(empty.requests).toHaveLength(3);
    expect(await dash.client().lyrics({ title: 'Mira Vale - Paper Boats', user: 'someone', credit: null }, 200)).toBeNull(); expect(dash.requests).toHaveLength(5);
  });
  it.each([['not JSON', '<html>'], ['empty', ''], ['half', '{"trackName":']])('gives up on garbage (%s)', async (_, raw) => {
    const b = base({ raw });
    await expect(b.client().lyrics(track, 200)).rejects.toThrow(); expect(b.requests).toHaveLength(1);
  });
  it('an answer of another shape is no words', async () => {
    for (const raw of ['{"trackName":null,"syncedLyrics":7}', '7', 'null', '"x"', '[[]]']) expect(await base({ raw }).client().lyrics(track, 200)).toBeNull();
  });
  it('no network is an error, not "no words"', async () => { const b = base({ down: true }); await expect(b.client().lyrics(track, 200)).rejects.toThrow('no network'); expect(b.requests).toHaveLength(1); });
  it.each([[429, '7', 7], [503, null, 5], [429, '99999999', 600], [429, 'soon', 5], [429, '0', 1]])('%i with "%s": waits %i s', async (status, retryAfter, want) => {
    const b = base({ refuse: [{ status, body: '<html>busy</html>', retryAfter }] });
    const e = await b.client().lyrics(track, 200).then(() => null, (x: unknown) => x);
    expect(e).toBeInstanceOf(LyricsBusy); expect((e as LyricsBusy).after).toBe(want); expect(b.requests).toHaveLength(1);
  });
  it('does not ask about a mix longer than an hour or a sound of a few seconds', async () => {
    const b = new PretendBase();
    expect(await b.client().lyrics(track, 4000)).toBeNull(); expect(await b.client().lyrics(track, 12)).toBeNull(); expect(b.requests).toHaveLength(0);
  });
});

describe('the words of the playing track', () => {
  const memory = (v: Record<string, string> = {}) => ({ v, get: (k: string) => v[k] ?? null, set: (k: string, x: string) => { v[k] = x; } });
  const song = (id: number, o: Partial<LyricsSong> = {}): LyricsSong => ({ id, title: 'Paper Boats', user: 'Mira Vale', credit: null, duration: 200, piece: false, ...o });
  const rest = async () => { for (let i = 0; i < 40; i++) await Promise.resolve(); };

  it('sends nothing before the answer, remembers "Не надо", and looks at once after "Искать"', async () => {
    const b = base({ get: rec({ synced: SUNG }) }), kv = memory(), m = new LyricsModel(b.client(), kv);
    const kind = () => m.getState().kind;
    expect(kind()).toBe('off');
    m.show(song(1)); await rest(); expect(kind()).toBe('undecided');
    m.show(song(2)); await rest(); expect(kind()).toBe('undecided');
    m.show(song(3, { piece: true })); await rest(); expect(kind()).toBe('none');                 // a piece: not even the question
    m.show(song(2)); m.decide(false); await rest(); expect(kind()).toBe('off'); expect(kv.v['sq.lyrics']).toBe('0');
    m.show(null); m.show(song(4)); await rest(); expect(kind()).toBe('off');
    expect(b.requests).toHaveLength(0);
    m.ask(); expect(kind()).toBe('undecided'); await rest(); expect(b.requests).toHaveLength(0);
    m.decide(true); await rest(); expect(m.getState()).toEqual({ kind: 'ready', lyrics: LINES }); expect(kv.v['sq.lyrics']).toBe('1'); expect(b.requests).toHaveLength(1);
    m.show(null); await rest(); m.show(song(4)); await rest(); expect(kind()).toBe('ready'); expect(b.requests).toHaveLength(1);   // known words are not asked for again
    m.show(song(5, { piece: true })); await rest(); expect(kind()).toBe('none'); expect(b.requests).toHaveLength(1);
  });
  it('throws away a late answer about the track before', async () => {
    let open = () => undefined as void;
    const b = base({ get: rec({ synced: SUNG }), gate: new Promise<void>((r) => { open = r; }) }), m = new LyricsModel(b.client(), memory({ 'sq.lyrics': '1' }));
    m.show(song(1)); await rest(); expect(b.requests).toHaveLength(1);
    b.get = null; m.show(song(2, { title: 'Other Song' })); await rest();
    open(); await rest(); await rest();
    expect(m.getState().kind).toBe('none');
  });
  it('"Next" nine times asks only about the last track', async () => {
    const gates: (() => void)[] = [], b = base({ get: rec({ title: 'Song 9', synced: SUNG }) });
    const m = new LyricsModel(b.client(() => new Promise((r) => { gates.push(r); })), memory({ 'sq.lyrics': '1' }));
    for (let i = 1; i <= 9; i++) { m.show(song(i, { title: `Song ${i}` })); await rest(); }
    expect(m.getState().kind).toBe('looking'); expect(b.requests).toHaveLength(0);
    gates.forEach((g) => g()); await rest();
    expect(b.requests).toHaveLength(1); expect(b.requests[0].query[0]).toEqual(['track_name', 'Song 9']); expect(m.getState().kind).toBe('ready');
  });
  it('429: waits as long as the base says, then asks once more; a base that stays busy is left alone after three tries', async () => {
    let clock = 1e6; const waits: number[] = [], pause = async (s: number) => { waits.push(s); clock += s * 1000; };
    const busy = (n: string) => ({ status: 429, body: '', retryAfter: n });
    const b = base({ get: rec({ synced: SUNG }), refuse: [busy('7')] }), m = new LyricsModel(b.client(pause), memory({ 'sq.lyrics': '1' }), () => clock);
    m.show(song(1)); await rest();
    expect(m.getState().kind).toBe('ready'); expect(b.requests).toHaveLength(2); expect(waits.some((w) => w >= 7 && w <= 9.2)).toBe(true);
    const e = base({ refuse: Array.from({ length: 20 }, () => busy('3')) }), m2 = new LyricsModel(e.client(pause), memory({ 'sq.lyrics': '1' }), () => clock);
    m2.show(song(1)); await rest();
    expect(m2.getState().kind).toBe('none'); expect(e.requests).toHaveLength(3);
  });
  it('no network: quietly nothing, and the next opening asks again', async () => {
    const b = base({ down: true }), m = new LyricsModel(b.client(), memory({ 'sq.lyrics': '1' }));
    m.show(song(1)); await rest(); expect(m.getState().kind).toBe('none');
    b.down = false; b.get = rec({ synced: SUNG });
    m.show(null); m.show(song(1)); await rest(); expect(m.getState().kind).toBe('ready');
  });
});

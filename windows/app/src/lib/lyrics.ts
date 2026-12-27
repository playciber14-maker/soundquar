// The words of a song for the big "Сейчас играет" screen (0.15.0, Mac: Data/Lyrics.swift). They come from LRCLIB
// (https://lrclib.net), an open base that needs no key. It gets the title, the artist and the length of the playing track, so
// nothing is asked before the person says yes. The words are only shown: they stay in memory until the app quits and are never
// written to the disk.
import type { KeyValue } from './store';

/** One line and the second it is sung at; `until`: the base says that nobody sings from there on. */
export interface LyricLine { t: number; text: string; until?: number }
/** timed: every line has its second. loose: only the words, in order ('' is an empty line). */
export type Lyrics = { kind: 'timed'; lines: LyricLine[] } | { kind: 'loose'; lines: string[] };

/** What LRCLIB knows about one recording. */
export interface LyricRecord { title: string; artist: string; duration: number; instrumental: boolean; plain: string | null; synced: string | null }
export function parseRecord(j: unknown): LyricRecord | null {
  if (!j || typeof j !== 'object') return null;
  const d = j as Record<string, unknown>, text = (x: unknown) => (typeof x === 'string' ? x : null);
  const title = text(d.trackName) ?? text(d.name), artist = text(d.artistName);
  if (title === null || artist === null) return null;
  return { title, artist, duration: typeof d.duration === 'number' && Number.isFinite(d.duration) ? d.duration : 0, instrumental: d.instrumental === true, plain: text(d.plainLyrics), synced: text(d.syncedLyrics) };
}

// ---- the rules ---------------------------------------------------------------------------------------------------------
// How a SoundCloud title becomes a question to the base, and which answers are the same recording. The Mac version has the same
// rules; scripts/lyrics-cases.json checks both.
export interface Ask { title: string; artist: string }
/** The playing track as the rules see it. `credit`: the artist of the release (`publisher_metadata`), `user`: whose page it is on. */
export interface Named { title: string; user: string; credit: string | null }

/** Another recording of the song: these words must be on both sides or on none. */
const VERSIONS = new Set(['remix', 'rmx', 'slowed', 'sped', 'speed', 'nightcore', 'live', 'acoustic', 'instrumental', 'edit', 'mix', 'version', 'cover', 'demo', 'reverb', 'vip',
  'bootleg', 'mashup', 'flip', 'dub', 'karaoke', 'ремикс', 'кавер', 'акустика', 'минус']);
const NOISE = /(?<![\p{L}\p{N}])(?:feat|ft|featuring|prod|p|official|video|audio|out now|yt|youtube|premiere|free|clip|from|lyrics?|soundtrack|ost|bonus|explicit|original mix|remaster(?:ed)?|при уч|при участии|премьера|клип)(?![\p{L}\p{N}])/iu;
/** How far the length of the recording may be from the track's, seconds. */
export const SLACK = 3;
/** The base takes tracks up to an hour long. */
export const LONGEST = 3600;

/** Small letters, digits and single spaces. */
export const norm = (s: string) => s.normalize('NFKC').toLowerCase().replaceAll('ё', 'е').replace(/[^\p{L}\p{M}\p{N}]+/gu, ' ').trim();
const LETTERS: Record<string, string> = { а: 'a', б: 'b', в: 'v', г: 'g', д: 'd', е: 'e', ж: 'zh', з: 'z', и: 'i', й: 'y', к: 'k', л: 'l', м: 'm', н: 'n', о: 'o', п: 'p', р: 'r', с: 's', т: 't', у: 'u',
  ф: 'f', х: 'h', ц: 'ts', ч: 'ch', ш: 'sh', щ: 'sch', ъ: '', ы: 'y', ь: '', э: 'e', ю: 'yu', я: 'ya', і: 'i', ї: 'yi', є: 'ye', ґ: 'g' };
/** The same in Latin letters: "Молчат Дома" and "Molchat Doma" are one band. */
const latin = (normal: string) => [...normal].map((c) => LETTERS[c] ?? c).join('');
const parts = (s: string) => s.split(' ').filter(Boolean);
const words = (s: string) => new Set(parts(norm(s)));
const versionsOf = (s: string) => [...words(s.replace(/original mix/giu, ''))].filter((w) => VERSIONS.has(w)).sort().join(' ');
const trimmed = (s: string, signs: string) => { let a = 0, b = s.length; while (a < b && signs.includes(s[a])) a++; while (b > a && signs.includes(s[b - 1])) b--; return s.slice(a, b); };

/** The title without "(feat. …)", "[prod. …]", "(Official Video)" and signs. "(X Remix)" stays: that is another recording. */
export function clean(title: string): string {
  let s = title.replace(/\p{Emoji_Presentation}|\uFE0F|\u200D/gu, '');
  for (const [open, close] of ['()', '[]', '{}']) {
    for (let from = 0; ;) {
      const a = s.indexOf(open, from), b = a < 0 ? -1 : s.indexOf(close, a + 1);
      if (b < 0) break;
      const inside = s.slice(a + 1, b);
      if (!norm(inside) || (NOISE.test(inside) && !versionsOf(inside))) { s = `${s.slice(0, a)} ${s.slice(b + 1)}`; from = a; } else from = b + 1;
    }
  }
  s = s.replace(/\s+(?:feat|ft|featuring|prod)(?:\.|\s+by\s|\s).*?(?=\s[-–—]\s|[([]|$)/giu, ' ').replace(/\s*(?:\||\/\/).*$/gu, '').replace(/\s+/gu, ' ');
  return trimmed(s, ' -–—_"«»“”*~.,');
}

/** The first name of "A, B & C", without "(@name)" and "Official". */
export function firstArtist(name: string): string {
  const s = trimmed(name.replace(/\s*[([]@.*?[)\]]/gu, '').replace(/\s*(?:,|&|;|\sfeat\.?\s|\sft\.?\s|\s[xх×]\s).*$/giu, '')
    .replace(/\s+(?:official|music|vevo|topic|официальный)\s*$/giu, ''), ' -–—_"«»“”*~');
  return s || name.trim();
}
const holds = (long: string, short: string) => ` ${long} `.includes(` ${short} `);
function alike(a: string, b: string): boolean {
  const x = latin(norm(a)), y = latin(norm(b));
  return !!x && !!y && (holds(x, y) || holds(y, x));
}

/** What to ask, the likeliest first. */
export function asksFor({ title: raw, user, credit }: Named): Ask[] {
  const title = clean(raw), who = firstArtist(credit || user);
  if (!norm(title)) return [];
  const whole = { title, artist: who }, dash = /\s+[-–—]\s+/u.exec(title);
  if (!dash) return norm(who) ? [whole] : [];
  const left = title.slice(0, dash.index), right = title.slice(dash.index + dash[0].length);
  if (!norm(left) || !norm(right)) return [whole];
  if (versionsOf(right) && parts(norm(right)).length <= 3) return [whole];             // "Song - Slowed"
  const names = [credit, user].filter((x): x is string => !!x);
  if (names.some((n) => alike(left, n))) return [{ title: right, artist: firstArtist(left) }];
  if (names.some((n) => alike(right, n))) return [{ title: left, artist: firstArtist(right) }];
  return [{ title: right, artist: firstArtist(left) }, whole];
}

function core(s: string): string {
  return latin(norm(clean(s).replace(/\s*[([{].*?[)\]}]/gu, ' '))) || latin(norm(s));
}
const SMALL = new Set(['the', 'and', 'dj', 'mc', 'feat', 'ft', 'music', 'official', 'records', 'a', 'i', 'и']);

/** Is the record this very recording? */
export function sameRecording(r: Pick<LyricRecord, 'title' | 'artist' | 'duration'>, ask: Ask, t: Named, duration: number): boolean {
  if (!(duration > 0) || !(r.duration > 0) || Math.abs(r.duration - duration) > SLACK) return false;
  if (versionsOf(t.title) !== versionsOf(r.title)) return false;
  const a = core(r.title), b = core(ask.title);
  if (!a || !b) return false;
  if (a !== b) {
    const [short, long] = a.length < b.length ? [a, b] : [b, a];
    if (!holds(long, short) || short.length * 2 < long.length) return false;
  }
  // the artist: at least one real word of the name is somewhere at the track
  const near = parts(latin(norm([ask.artist, t.title, t.user, t.credit ?? ''].join(' ')))), have = new Set(near), name = parts(latin(norm(r.artist)));
  if (name.some((w) => !SMALL.has(w) && have.has(w))) return true;
  const joined = name.join('');                                        // "Face" and "F A C E"
  return joined.length > 2 && near.join('').includes(joined);
}

/** The best of the answers: words with seconds before plain ones, then the nearest length. undefined: none is this recording;
 *  null: it is, and it has no words. */
export function pick(list: LyricRecord[], ask: Ask, t: Named, duration: number): Lyrics | null | undefined {
  const mine = list.filter((r) => sameRecording(r, ask, t, duration)).sort((a, b) => Math.abs(a.duration - duration) - Math.abs(b.duration - duration));
  for (const r of mine) { const l = r.synced ? readLrc(r.synced, duration) : []; if (l.length > 1) return { kind: 'timed', lines: l }; }
  for (const r of mine) { const l = r.plain ? readLoose(r.plain) : null; if (l) return { kind: 'loose', lines: l }; }
  return mine.some((r) => r.instrumental) ? null : undefined;
}

function tidy(s: string): string {
  const t = s.replace(/\s+/gu, ' ').trim();
  return norm(t) ? t.slice(0, 240) : '';
}

/** "[01:02.34] words", one stamp or several before one line; an empty line is a silence. */
export function readLrc(text: string, duration = 0): LyricLine[] {
  const all: { t: number; order: number; text: string }[] = [];
  let shift = 0;
  for (const raw of text.split(/[\r\n]+/).filter(Boolean).slice(0, 3000)) {
    const o = /^\s*\[offset:\s*([+-]?\d+)\s*\]/i.exec(raw);
    if (o) { shift = Number(o[1]) / 1000; continue; }                                      // plus: the words come earlier
    const m = /^\s*((?:\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]\s*)+)(.*)$/.exec(raw);
    if (!m) continue;
    const line = tidy(m[2].replace(/<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/g, ''));
    for (const q of m[1].matchAll(/\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g)) {
      const t = Number(q[1]) * 60 + Number(q[2]) + (q[3] ? Number(q[3]) / 10 ** q[3].length : 0);
      all.push({ t: Math.max(0, t - shift), order: all.length, text: line });
    }
  }
  all.sort((a, b) => a.t - b.t || a.order - b.order);
  const out: LyricLine[] = [];
  for (const l of all) {
    if (duration > 0 && l.t >= duration) continue;
    const last = out[out.length - 1];
    if (!l.text) { if (last && last.until === undefined && l.t > last.t) last.until = l.t; continue; }
    if (last && l.t - last.t < 0.05) { if (last.text !== l.text) last.text += `\n${l.text}`; continue; }       // a line and its translation
    out.push({ t: l.t, text: l.text });
  }
  return out.slice(0, 600);
}

export function readLoose(text: string): string[] | null {
  const out: string[] = [];
  for (const l of text.split(/\r\n|\n/).slice(0, 1000)) {
    const s = tidy(l);
    if (s || out[out.length - 1]) out.push(s);
  }
  while (out.length && !out[out.length - 1]) out.pop();
  return out.length > 1 ? out : null;
}

// ---- asking the base ---------------------------------------------------------------------------------------------------
export type LyricsPath = 'get' | 'search';
/** What came back: the status, the text, and how long the base asks to wait. */
export interface LyricsReply { status: number; body: string; retryAfter: string | null }
/** One question. In the app the Rust side asks (src-tauri/src/lyrics.rs); rejects when the base cannot be reached. */
export type LyricsFetch = (path: LyricsPath, query: [string, string][]) => Promise<LyricsReply>;

/** The base asks to come back later. */
export class LyricsBusy extends Error { constructor(readonly after: number) { super('busy'); } }
class Cancelled extends Error {}

export class LyricsClient {
  constructor(private fetch: LyricsFetch, readonly pause: (seconds: number) => Promise<void> = (s) => new Promise((r) => { setTimeout(r, s * 1000); })) {}

  /** null: the base does not have it. */
  private async ask(path: LyricsPath, query: [string, string][]): Promise<unknown> {
    const r = await this.fetch(path, query);
    if (r.status === 200) { const j: unknown = JSON.parse(r.body); return j; }
    if (r.status === 400 || r.status === 404) return null;
    if (r.status === 429 || r.status === 503) { const s = Number(r.retryAfter ?? NaN); throw new LyricsBusy(Number.isFinite(s) && r.retryAfter !== '' ? Math.min(600, Math.max(1, s)) : 5); }
    throw new Error(`status ${r.status}`);
  }

  /** The words of the track, or null when there are none. Rejects when the base could not be asked. `gone`: nobody waits for them any more. */
  async lyrics(t: Named, duration: number, gone: () => boolean = () => false): Promise<Lyrics | null> {
    if (!(duration >= 20 && duration <= LONGEST)) return null;
    const asks = asksFor(t);
    let plain: Lyrics | null = null, first = true;
    const step = async (a: Ask, path: LyricsPath, query: [string, string][]): Promise<Lyrics | null | undefined> => {
      if (!first) await this.pause(0.25);
      first = false;
      if (gone()) throw new Cancelled();
      const j = await this.ask(path, query);
      if (j === null) return undefined;
      const l = pick((Array.isArray(j) ? j : [j]).map(parseRecord).filter((r) => r !== null), a, t, duration);
      if (l?.kind === 'loose') { plain ??= l; return undefined; }                            // perhaps another record has the seconds too
      return l;
    };
    for (const a of asks) {
      const by: [string, string][] = [['track_name', a.title], ['artist_name', a.artist]];
      let l = await step(a, 'get', [...by, ['duration', String(Math.round(duration))]]);
      if (l === undefined) l = await step(a, 'search', by);
      if (l !== undefined) return l;
    }
    if (!plain && asks.length) { const l = await step(asks[0], 'search', [['q', `${asks[0].title} ${asks[0].artist}`]]); if (l !== undefined) return l; }
    return plain;
  }
}

// ---- the words of the playing track ------------------------------------------------------------------------------------
/** What the base is asked about. `piece`: a 30-second piece; nobody says where in the song it begins, so no line would be in its place. */
export interface LyricsSong extends Named { id: number; duration: number; piece: boolean }
/** undecided: not asked yet whether to look for words. off: turned off in Settings, or "Не надо". */
export type LyricsState = { kind: 'undecided' | 'off' | 'looking' | 'none' } | { kind: 'ready'; lyrics: Lyrics };

const KEY = 'sq.lyrics';
const same = (a: LyricsSong | null, b: LyricsSong | null) => a === b || (!!a && !!b && a.id === b.id && a.title === b.title && a.user === b.user && a.credit === b.credit && a.duration === b.duration && a.piece === b.piece);

/** Asked for only while the big screen is open and only after a yes. */
export class LyricsModel {
  private state: LyricsState = { kind: 'off' };
  private song: LyricsSong | null = null;
  private found = new Map<number, Lyrics | null>();
  private run: { dead: boolean } | null = null;
  private closedUntil = 0;
  private subs = new Set<() => void>();
  constructor(private client: LyricsClient, private kv: KeyValue, private now: () => number = () => Date.now()) {}

  getState = () => this.state;
  subscribe = (f: () => void) => { this.subs.add(f); return () => { this.subs.delete(f); }; };
  /** The person's answer; null: not asked yet. */
  wanted = (): boolean | null => { const v = this.kv.get(KEY); return v === '1' ? true : v === '0' ? false : null; };

  /** The big screen shows this track (null: it is closed). */
  show(s: LyricsSong | null) {
    if (same(s, this.song)) { if (s && !this.run) this.look(); return; }
    this.song = s;
    this.stop();
    this.look();
  }
  /** The answer to the question on the screen, or the switch in Settings. */
  decide(yes: boolean) { this.kv.set(KEY, yes ? '1' : '0'); this.stop(); this.look(); this.tell(); }
  /** "Текст" pressed while the search is off: the question comes once more. */
  ask() { if (this.song && !this.song.piece) this.set({ kind: 'undecided' }); }

  private tell() { this.subs.forEach((f) => f()); }
  private set(s: LyricsState) { if (s.kind === this.state.kind && s.kind !== 'ready') return; this.state = s; this.tell(); }
  private stop() { if (this.run) this.run.dead = true; this.run = null; }
  private words(l: Lyrics | null) { this.set(l ? { kind: 'ready', lyrics: l } : { kind: 'none' }); }

  private look() {
    const s = this.song, w = this.wanted();
    if (!s) return;
    if (w === null) { this.set({ kind: s.piece ? 'none' : 'undecided' }); return; }
    if (!w) { this.set({ kind: 'off' }); return; }
    const known = this.found.get(s.id);
    if (known !== undefined) { this.words(known); return; }
    if (s.piece || !(s.duration >= 20 && s.duration <= LONGEST)) { this.set({ kind: 'none' }); return; }
    this.set({ kind: 'looking' });
    const run = { dead: false };
    this.run = run;
    void this.search(s, run);
  }
  private async search(s: LyricsSong, run: { dead: boolean }) {
    // the first half a second: "Next" pressed several times asks only about the last one
    await this.client.pause(0.5);
    for (let turn = 0; turn < 3 && !run.dead; turn++) {
      const wait = (this.closedUntil - this.now()) / 1000;
      if (wait > 0) { await this.client.pause(wait); if (run.dead) return; }
      try {
        const l = await this.client.lyrics(s, s.duration, () => run.dead);
        if (run.dead) return;
        this.found.set(s.id, l);
        this.run = null;
        this.words(l);
        return;
      } catch (e) {
        if (!(e instanceof LyricsBusy)) break;
        // the base asks to wait; the random part keeps many programs from coming back at the same moment
        this.closedUntil = Math.max(this.closedUntil, this.now() + e.after * 1000 * (1 + Math.random() * 0.3));
        if (turn === 0 && !run.dead) this.set({ kind: 'none' });
      }
    }
    // not reached: the screen goes on without words, the next opening asks again
    if (run.dead) return;
    this.run = null;
    this.set({ kind: 'none' });
  }
}

// The page's side of the writes (src-tauri/hooks): exactly the requests of the site's own buttons, and nothing for anything else.
import { beforeEach, describe, expect, test } from 'vitest';
import apiBridge from '../../../src-tauri/hooks/api-bridge.js?raw';
import bridge from '../../../src-tauri/hooks/bridge.js?raw';

type Call = { url: string; method: string; body: unknown; auth: unknown };
type Win = Record<string, (...a: unknown[]) => Promise<string>>;
let win: Win, calls: Call[], posts: { apiResult?: string; data?: string; error?: string; i?: number; n?: number }[], answer: { ok: boolean; status: number; text: string };

/** The scripts run in a function with a pretend page around them. */
function page() {
  calls = []; posts = []; answer = { ok: true, status: 200, text: '{"id":5}' };
  const location = { href: 'https://soundcloud.com/', origin: 'https://soundcloud.com' };
  const fetch = async (u: unknown, i?: { method?: string; body?: string; headers?: Record<string, string> }) => {
    calls.push({ url: String(u).split('?')[0], method: i?.method ?? 'GET', body: i?.body ? JSON.parse(i.body) : null, auth: i?.headers?.Authorization });
    return { ok: answer.ok, status: answer.status, text: async () => answer.text };
  };
  class Xhr { open() { /* pretend */ } setRequestHeader() { /* pretend */ } }
  const window: Record<string, unknown> = { fetch, __TAURI_INTERNALS__: { invoke: (_: string, m: { payload: never }) => { posts.push(m.payload); return Promise.resolve(); } } };
  window.top = window;
  const nothing = () => null;
  const document = { querySelector: nothing, querySelectorAll: () => [], documentElement: { style: {} }, addEventListener: nothing };
  const storage = { getItem: nothing, setItem: nothing, removeItem: nothing };
  // eslint-disable-next-line @typescript-eslint/no-implied-eval
  const run = (code: string) => (new Function('window', 'location', 'document', 'navigator', 'sessionStorage', 'XMLHttpRequest', 'setInterval', 'setTimeout', 'fetch', code) as (...a: unknown[]) => void)(
    window, location, document, {}, storage, Xhr, nothing, nothing, fetch);
  run(apiBridge); run(bridge);
  win = window as unknown as Win;
}
const HOST = 'https://api-v2.soundcloud.com';
beforeEach(async () => {
  page();
  await (win.fetch as unknown as (u: string, i: unknown) => Promise<unknown>)(`${HOST}/me?client_id=abc`, { headers: { Authorization: 'OAuth x' } });
  calls = [];
});

describe('the two requests of the site\'s own "Add to playlist" window', () => {
  test('a new one: closed unless plainly asked to be open', async () => {
    expect(await win.__sqNewPlaylist(' Ночь "1" ', true, [3, 1])).toBe('{"id":5}');
    expect(calls).toEqual([{ url: `${HOST}/playlists`, method: 'POST', auth: 'OAuth x', body: { playlist: { title: 'Ночь "1"', sharing: 'private', tracks: [3, 1] } } }]);
    await win.__sqNewPlaylist('a', false, []);
    expect(calls[1].body).toEqual({ playlist: { title: 'a', sharing: 'public', tracks: [] } });
    await win.__sqNewPlaylist('a', 'false', []);
    expect(calls[2].body).toEqual({ playlist: { title: 'a', sharing: 'private', tracks: [] } });
  });
  test('the whole list of one', async () => {
    await win.__sqSetPlaylistTracks(44, [3, 1, 2]);
    expect(calls).toEqual([{ url: `${HOST}/playlists/44`, method: 'PUT', auth: 'OAuth x', body: { playlist: { tracks: [3, 1, 2] } } }]);
  });
  test('anything else is refused without a request', async () => {
    const more = Array.from({ length: 501 }, (_, i) => i + 1);
    const tries: [string, unknown[]][] = [
      ['__sqSetPlaylistTracks', ['44/../../me', [1]]], ['__sqSetPlaylistTracks', [0, [1]]], ['__sqSetPlaylistTracks', [44, []]], ['__sqSetPlaylistTracks', [44, null]],
      ['__sqSetPlaylistTracks', [44, [1, 'x']]], ['__sqSetPlaylistTracks', [44, [1, 1]]], ['__sqSetPlaylistTracks', [44, [1.5]]], ['__sqSetPlaylistTracks', [44, more]],
      ['__sqNewPlaylist', ['  ', true, []]], ['__sqNewPlaylist', ['a'.repeat(256), true, []]], ['__sqNewPlaylist', ['a', true, 'x']],
    ];
    for (const [f, args] of tries) expect(await win[f](...args), `${f} ${JSON.stringify(args).slice(0, 40)}`).toContain('bad_');
    expect(calls).toEqual([]);
    expect(Object.keys(win).filter((k) => /^__sq.*(elete|emove)/.test(k))).toEqual([]);
  });
});

describe('the answer on its way to the app', () => {
  const write = async (...a: unknown[]) => { posts = []; (win.__sqWrite as unknown as (...x: unknown[]) => string)(...a); for (let i = 0; i < 12; i++) await Promise.resolve(); await new Promise((r) => setTimeout(r, 0)); return posts; };
  test('a new playlist: only what the app needs', async () => {
    answer.text = JSON.stringify({ id: 5, title: 'a', track_count: 1, public: false, sharing: 'private', user_id: 7, secret_token: 's-abc', user: { id: 7, username: 'me', city: 'x' }, tracks: [{ id: 1 }] });
    const got = await write('w1', 'newPlaylist', 'a', [1], true);
    expect(got.length).toBe(1);
    expect(JSON.parse(got[0].data!)).toEqual({ id: 5, title: 'a', track_count: 1, public: false, sharing: 'private', user_id: 7, user: { id: 7, username: 'me' } });
    expect(calls[0].body).toEqual({ playlist: { title: 'a', sharing: 'private', tracks: [1] } });
  });
  test('open is sent as open', async () => {
    await write('w1', 'newPlaylist', 'a', [], false);
    expect(calls[0].body).toEqual({ playlist: { title: 'a', sharing: 'public', tracks: [] } });
  });
  test('a list: just "ok", however long the answer is', async () => {
    answer.text = JSON.stringify({ id: 44, tracks: Array.from({ length: 500 }, (_, i) => ({ id: i })) });
    expect(await write('w2', 'setTracks', 44, [1, 2], false)).toEqual([{ apiResult: 'w2', i: 0, n: 1, data: 'ok' }]);
  });
  test('a play and a like still answer "ok"', async () => {
    expect(await write('w3', 'play', 9, 0, false)).toEqual([{ apiResult: 'w3', i: 0, n: 1, data: 'ok' }]);
    expect(await write('w4', 'like', 7, 9, true)).toEqual([{ apiResult: 'w4', i: 0, n: 1, data: 'ok' }]);
    expect(calls.map((c) => `${c.method} ${c.url.slice(HOST.length)}`)).toEqual(['POST /me/play-history', 'PUT /users/7/track_likes/9']);
  });
  test('a refusal and an unknown command are errors', async () => {
    answer = { ok: false, status: 403, text: '' };
    expect(await write('w5', 'setTracks', 44, [1], false)).toEqual([{ apiResult: 'w5', error: 'http_403' }]);
    expect(await write('w6', 'deletePlaylist', 44, 0, false)).toEqual([{ apiResult: 'w6', error: 'no_bridge' }]);
  });
});

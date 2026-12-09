import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';
import { PlayerStore, type KeyValue, type PlayDiag, type Transport } from './store';
import { EMPTY_STATE, type SiteState } from './player';

class FakeTransport implements Transport {
  calls: { name: string; args?: unknown[] }[] = [];
  private cbs = new Set<(m: unknown) => void>();
  fail = false;
  diags: PlayDiag[] = [];
  diag(d: PlayDiag) { this.diags.push(d); }
  call(name: string, args?: unknown[]) {
    this.calls.push({ name, args });
    return this.fail ? Promise.reject(new Error('x')) : Promise.resolve();
  }
  onMessage(cb: (m: unknown) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(m: unknown) { this.cbs.forEach((c) => c(m)); }
  names() { return this.calls.map((c) => c.name); }
}
function mem(): KeyValue & { data: Record<string, string> } {
  const data: Record<string, string> = {};
  return { data, get: (k) => (k in data ? data[k] : null), set: (k, v) => { data[k] = v; } };
}
const track = (o: Partial<SiteState> = {}): SiteState =>
  ({ ...EMPTY_STATE, title: 'Song', artist: 'Art', duration: 120, position: 5, canLike: true, canShuffle: true, ...o });

let t: FakeTransport, kv: ReturnType<typeof mem>, s: PlayerStore;
beforeEach(() => { vi.useFakeTimers(); vi.setSystemTime(new Date('2026-12-02T12:00:00Z')); t = new FakeTransport(); kv = mem(); s = new PlayerStore(t, kv); });
afterEach(() => { s.dispose(); vi.useRealTimers(); });

describe('Play/Pause', () => {
  test('shows at once, and keeps the choice until the page agrees', () => {
    t.emit(track({ playing: false }));
    s.togglePlay();
    expect(s.getView().track.playing).toBe(true);
    expect(t.calls.at(-1)).toEqual({ name: 'command', args: ['play'] });
    t.emit(track({ playing: false }));                       // the page has not caught up yet
    expect(s.getView().track.playing).toBe(true);
    t.emit(track({ playing: true }));
    expect(s.getView().track.playing).toBe(true);
  });
  test('rolls back when the page never confirms, and asks it for its state', () => {
    t.emit(track({ playing: false }));
    s.togglePlay();
    vi.advanceTimersByTime(1700);
    expect(t.names()).toContain('resend');
    t.emit(track({ playing: false }));
    expect(s.getView().track.playing).toBe(false);
  });
  test('without a track nothing is sent', () => {
    const before = t.calls.length;
    s.togglePlay(); s.next(); s.toggleLike(); s.seek(0.5);
    expect(t.calls.length).toBe(before);
  });
  test('next shows "skipping" until the new track arrives', () => {
    t.emit(track());
    s.next();
    expect(s.getView().skipping).toBe(true);
    t.emit(track({ title: 'Other' }));
    expect(s.getView().skipping).toBe(false);
  });
});

describe('position and redraws', () => {
  test('position alone does not change the view', () => {
    t.emit(track({ position: 1 }));
    const v = s.getView();
    let views = 0, clocks = 0;
    s.subscribeView(() => views++); s.subscribeClock(() => clocks++);
    t.emit(track({ position: 2 }));
    t.emit(track({ position: 3 }));
    expect(s.getView()).toBe(v);
    expect(views).toBe(0);
    expect(clocks).toBe(2);
    expect(s.getClock().position).toBe(3);
  });
  test('seek moves the bar at once and asks the page', () => {
    t.emit(track());
    s.seek(0.5);
    expect(s.getClock().position).toBe(60);
    expect(t.calls.at(-1)).toEqual({ name: 'seekTo', args: [0.5] });
  });
});

describe('like', () => {
  test('flips at once; the page value wins on the next report', () => {
    t.emit(track({ liked: false }));
    s.toggleLike();
    expect(s.getView().track.liked).toBe(true);
    expect(t.calls.at(-1)?.name).toBe('toggleLike');
    t.emit(track({ liked: false }));
    expect(s.getView().track.liked).toBe(false);
  });
});

describe('volume', () => {
  test('is sent to the site at start and saved', () => {
    expect(t.calls[0]).toEqual({ name: 'setVolume', args: [0.6, false] });
    s.setVolume(0.3);
    expect(t.calls.at(-1)).toEqual({ name: 'setVolume', args: [0.3, false] });
    expect(kv.data['sq.volume']).toBe('0.3');
    s.setVolume(7);
    expect(s.getView().volume).toBe(1);
  });
  test('mute keeps the value; a louder slider unmutes', () => {
    s.setVolume(0.4);
    s.toggleMute();
    expect(t.calls.at(-1)).toEqual({ name: 'setVolume', args: [0.4, true] });
    s.setVolume(0.5);
    expect(s.getView().muted).toBe(false);
  });
  test('the saved volume is restored', () => {
    kv.data['sq.volume'] = '0.25'; kv.data['sq.muted'] = '1';
    const s2 = new PlayerStore(new FakeTransport(), kv);
    expect(s2.getView().volume).toBe(0.25);
    expect(s2.getView().muted).toBe(true);
    s2.dispose();
  });
  test('sent again when the track changes (new sound element)', () => {
    t.emit(track({ title: 'A' }));
    const n = t.calls.filter((c) => c.name === 'setVolume').length;
    t.emit(track({ title: 'A', position: 9 }));
    expect(t.calls.filter((c) => c.name === 'setVolume').length).toBe(n);
    t.emit(track({ title: 'B' }));
    expect(t.calls.filter((c) => c.name === 'setVolume').length).toBe(n + 1);
  });
});

describe('shuffle', () => {
  test('is OFF by default', () => {
    expect(s.getView().shuffleWanted).toBe(false);
  });
  test('the site is brought back to the choice, at most 3 times', async () => {
    t.emit(track({ shuffle: true }));                         // the site remembered "on"; the choice is "off"
    expect(s.getView().track.shuffle).toBe(false);
    for (let i = 0; i < 6; i++) { vi.advanceTimersByTime(4100); t.emit(track({ shuffle: true })); await Promise.resolve(); }
    expect(t.calls.filter((c) => c.name === 'setShuffle').length).toBe(3);
  });
  test('turning on is sent, saved and shown at once', () => {
    t.emit(track({ shuffle: false }));
    s.setShuffle(true);
    expect(t.calls.at(-1)).toEqual({ name: 'setShuffle', args: [true] });
    expect(kv.data['sq.shuffle']).toBe('1');
    expect(s.getView().track.shuffle).toBe(true);
    t.emit(track({ shuffle: false }));                        // the page is still catching up
    expect(s.getView().track.shuffle).toBe(true);
  });
});

describe('start by address', () => {
  test('a good address is sent; the result code clears the progress', () => {
    expect(s.playInput(' soundcloud.com/a/b ')).toBe(true);
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/b'] });
    expect(s.getView().starting).toBe(true);
    t.emit({ playResult: 'started' });
    expect(s.getView().starting).toBe(false);
    expect(s.getView().notice).toBe(null);
  });
  test('a bad address is refused with a message and nothing is sent', () => {
    const n = t.calls.length;
    expect(s.playInput('https://evil.example/x')).toBe(false);
    expect(t.calls.length).toBe(n);
    expect(s.getView().notice).toContain('не адрес');
  });
  test('a failure code shows a message once the one retry did not help either', () => {
    s.playInput('https://soundcloud.com/a/b');
    t.emit({ playResult: 'no_button {"x":1}' });
    t.emit({ playResult: 'no_button {"x":1}' });
    expect(s.getView().notice).toContain('Play');
    expect(s.getView().starting).toBe(false);
  });
  test('a code that a reload cannot help shows its message at once, with no retry', () => {
    s.playInput('https://soundcloud.com/a/b');
    t.emit({ playResult: 'bad_url' });
    expect(s.getView().notice).toContain('адрес не подходит');
    expect(t.names()).not.toContain('reloadPlay');
  });
  test('when the site cannot start the first address, the next one is tried, then the message', () => {
    s.playUrl('https://soundcloud.com/a/sets/p#sq-row=%2Fx%2Fy', ['https://soundcloud.com/x/y?in=a/sets/p', 'https://soundcloud.com/x/y']);
    const sent = () => t.calls.filter((c) => c.name === 'playUrl').map((c) => c.args![0]);
    t.emit({ playResult: 'no_row 3' });
    t.emit({ playResult: 'no_navigation' });
    expect(sent()).toEqual(['https://soundcloud.com/a/sets/p#sq-row=%2Fx%2Fy', 'https://soundcloud.com/x/y?in=a/sets/p', 'https://soundcloud.com/x/y']);
    expect(s.getView().starting).toBe(true);
    t.emit({ playResult: 'no_row 3' });                    // nothing left: now the message
    expect(s.getView().starting).toBe(false);
    expect(s.getView().notice).toContain('списке плейлиста');
  });
  test('a started track drops the unused addresses', () => {
    s.playUrl('https://soundcloud.com/a/b', ['https://soundcloud.com/c/d']);
    t.emit({ playResult: 'started' });
    t.emit({ playResult: 'no_row 1' });
    expect(t.calls.filter((c) => c.name === 'playUrl').length).toBe(1);
  });
  test('gives up after 38 s', () => {
    s.playInput('https://soundcloud.com/a/b');
    vi.advanceTimersByTime(38_100);
    expect(s.getView().starting).toBe(false);
    expect(s.getView().notice).toContain('38');
  });
  test('a transport failure shows a message', async () => {
    t.fail = true;
    s.playInput('https://soundcloud.com/a/b');
    await Promise.resolve(); await Promise.resolve();
    expect(s.getView().notice).toContain('Не удалось');
  });
});

describe('the retry after a failed start (0.6.2)', () => {
  const URL1 = 'https://soundcloud.com/a/b';
  const FAIL = 'not_started {"pressed":"a.playButton","how":"native"} {"view":"1280x800"} {"changed":false} auth={"clientId":true,"authHeader":true}';

  test.each(['not_started', 'no_button', 'no_navigation'])('%s: the page is reloaded and the same address is started once more', (code) => {
    s.playUrl(URL1);
    t.emit({ playResult: `${code} {"x":1}` });
    expect(t.calls.at(-1)).toEqual({ name: 'reloadPlay', args: [URL1] });
    expect(s.getView().starting).toBe(true);
    expect(s.getView().notice).toContain('Перезагружаю');
  });
  test('the retry that works ends quietly and is written down as "retry_ok"', () => {
    s.playUrl(URL1);
    t.emit({ playResult: FAIL });
    t.emit({ playResult: 'started' });
    expect(s.getView().starting).toBe(false);
    expect(t.diags.map((d) => [d.attempt, d.outcome])).toEqual([[1, 'retry'], [2, 'retry_ok']]);
  });
  test('the retry that fails too shows a clear message and writes both attempts, in full', () => {
    s.playUrl(URL1);
    t.emit({ playResult: FAIL });
    t.emit({ playResult: FAIL });
    expect(t.calls.filter((c) => c.name === 'reloadPlay').length).toBe(1);        // never a third try
    expect(s.getView().starting).toBe(false);
    const msg = s.getView().notice ?? '';
    expect(msg).toContain('Нажал Play, но трек не заиграл');
    expect(msg).toContain('перезагружалась');
    expect(msg).toContain('журнал');
    expect(t.diags).toEqual([
      { code: FAIL, attempt: 1, outcome: 'retry', signedIn: true },
      { code: FAIL, attempt: 2, outcome: 'failed', signedIn: true },
    ]);
  });
  test('a new request gets its own retry', () => {
    s.playUrl(URL1);
    t.emit({ playResult: FAIL });
    t.emit({ playResult: FAIL });
    s.playUrl('https://soundcloud.com/c/d');
    t.emit({ playResult: FAIL });
    expect(t.calls.at(-1)).toEqual({ name: 'reloadPlay', args: ['https://soundcloud.com/c/d'] });
  });
  test('a start that worked at once writes nothing', () => {
    s.playUrl(URL1);
    t.emit({ playResult: 'started' });
    expect(t.diags).toEqual([]);
    expect(t.names()).not.toContain('reloadPlay');
  });
  test('the other addresses are still tried first, and the retry keeps the ones left', () => {
    s.playUrl('https://soundcloud.com/a/sets/p#sq-row=%2Fx%2Fy', ['https://soundcloud.com/x/y']);
    t.emit({ playResult: 'no_row 3' });                                            // not a retry case: the next address
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/x/y'] });
    t.emit({ playResult: FAIL });                                                  // this one gets the reload
    expect(t.calls.at(-1)).toEqual({ name: 'reloadPlay', args: ['https://soundcloud.com/x/y'] });
  });
  test('a result that comes with no request running is not retried', () => {
    t.emit({ playResult: FAIL });
    expect(t.names()).not.toContain('reloadPlay');
  });
  test('a page that never answers is written down as a timeout, and the reload gets more time', () => {
    s.playUrl(URL1);
    vi.advanceTimersByTime(38_100);
    expect(s.getView().starting).toBe(false);
    expect(t.diags.map((d) => d.outcome)).toEqual(['timeout']);
    s.playUrl(URL1);
    t.emit({ playResult: FAIL });
    vi.advanceTimersByTime(38_100);
    expect(s.getView().starting).toBe(true);                                       // the second try waits up to 45 s
    vi.advanceTimersByTime(7_000);
    expect(s.getView().starting).toBe(false);
    expect(s.getView().notice).toContain('45');
  });
  test('a failing log never breaks the start', () => {
    t.diag = () => { throw new Error('disk full'); };
    s.playUrl(URL1);
    expect(() => t.emit({ playResult: FAIL })).not.toThrow();
    expect(t.calls.at(-1)?.name).toBe('reloadPlay');
  });
});

describe('messages', () => {
  test('diagnostic messages of the W0 script are ignored', () => {
    const v = s.getView();
    t.emit({ type: 'tick', title: 'x', playing: true, duration: 1, position: 0 });
    t.emit({ type: 'loaded' });
    t.emit(null); t.emit('x');
    expect(s.getView()).toBe(v);
  });
});

describe('playTracks (the own player, 0.7.0)', () => {
  const tr = (id: number) => ({ id, title: `T${id}`, permalinkUrl: `https://soundcloud.com/a/t${id}` }) as never;
  const list = [tr(1), tr(2), tr(3)];

  test('with the setting off it is the old playUrl, with the fallback addresses', () => {
    s.playTracks(list[1], list);
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/t2'] });
    s.playTracks(list[0], list, ['https://soundcloud.com/p/sets/x#sq-row=%2Fa%2Ft1', 'https://soundcloud.com/a/t1']);
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/p/sets/x#sq-row=%2Fa%2Ft1'] });
    t.emit({ playResult: 'no_row' });                      // the first address did not work: the next one
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/t1'] });
  });
  test('with the setting on the list goes to the own player; "started" ends the start', () => {
    (t as Transport).native = { enabled: () => true };
    kv.set('sq.shuffle', '1');
    const s2 = new PlayerStore(t, kv);
    s2.playTracks(list[1], list);
    expect(t.calls.at(-1)).toEqual({ name: 'playTracks', args: [list, 2, true] });
    expect(s2.getView().starting).toBe(true);
    t.emit({ playResult: 'started' });
    expect(s2.getView().starting).toBe(false);
    s2.dispose();
  });
  test('a track missing from its list is put first; a start that never answers times out with a notice', () => {
    (t as Transport).native = { enabled: () => true };
    s.playTracks(tr(9), list);
    expect((t.calls.at(-1)!.args as unknown[][])[0].map((x) => (x as { id: number }).id)).toEqual([9, 1, 2, 3]);
    vi.advanceTimersByTime(40_000);
    expect(s.getView().starting).toBe(false);
    expect(s.getView().notice).toMatch(/Не удалось запустить/);
  });
  test('when the own player gives the track to the site, the site start gets the usual retry', () => {
    (t as Transport).native = { enabled: () => true };
    s.playTracks(list[0], list);
    t.calls.length = 0;
    t.emit({ playResult: 'not_started' });                 // the site tried (after the hand-over) and failed once
    expect(t.names()).toEqual(['reloadPlay']);
    expect(t.calls[0].args).toEqual(['https://soundcloud.com/a/t1']);
  });
  test('playCollection: tracks to the own player when on, the page address otherwise', () => {
    s.playCollection('https://soundcloud.com/a/sets/mix', list);
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/sets/mix'] });
    (t as Transport).native = { enabled: () => true };
    s.playCollection('https://soundcloud.com/a/sets/mix', list);
    expect(t.calls.at(-1)!.name).toBe('playTracks');
    t.calls.length = 0;
    s.playCollection('https://soundcloud.com/a/sets/mix', []);
    expect(t.calls.at(-1)).toEqual({ name: 'playUrl', args: ['https://soundcloud.com/a/sets/mix'] });
  });
});


describe('messages and queue top-up from the own player', () => {
  test('a notice message is shown', () => {
    t.emit({ notice: 'Не удалось поставить лайк.' });
    expect(s.getView().notice).toBe('Не удалось поставить лайк.');
  });
  test('appendTracks goes out only when the own player is on and there is something to add', () => {
    const tr = { id: 1, title: 'x', permalinkUrl: null } as never;
    s.appendTracks([tr]);
    expect(t.calls).toEqual([{ name: 'setVolume', args: [0.6, false] }]);
    (t as Transport).native = { enabled: () => true };
    s.appendTracks([]);
    s.appendTracks([tr]);
    expect(t.calls.at(-1)).toEqual({ name: 'appendTracks', args: [[tr]] });
    expect(s.nativeOn()).toBe(true);
  });
});

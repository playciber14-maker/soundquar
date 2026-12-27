// The same cases as the Mac self-test (Data/SelfTestUpdate.swift), for the interface's part of updates.
import { afterEach, describe, expect, test, vi } from 'vitest';
import {
  UPDATE_FIRST_DELAY_MS, UPDATE_INTERVAL_MS, UPDATE_LATER_MS, UPDATE_TICK_MS, UpdateModel, attemptResult, isNewer, laterLeft, loadUpdateChecks, markAttempt, newsOf,
  parseVersion, saveUpdateChecks, shouldAutoCheck, updateErrorText, type UpdateOffer,
} from './update';
import type { KeyValue } from './store';

const mem = (): KeyValue & { d: Record<string, string> } => {
  const d: Record<string, string> = {};
  return { d, get: (k) => (k in d ? d[k] : null), set: (k, v) => { d[k] = v; } };
};
const H = 60 * 60 * 1000;

describe('versions', () => {
  test('numbers, not text', () => {
    expect(isNewer('0.9.0', '0.9.1')).toBe(true);
    expect(isNewer('0.8.1', '0.8.10')).toBe(true);
    expect(isNewer('0.8.10', '0.8.9')).toBe(false);
    expect(isNewer('0.9.9', '0.10.0')).toBe(true);
    expect(isNewer('0.9.0', '1.0.0')).toBe(true);
    expect(isNewer('0.9.0', 'v0.9.1')).toBe(true);
  });
  test('same, older and not-versions are never newer', () => {
    expect(isNewer('0.9.0', '0.9.0')).toBe(false);
    expect(isNewer('0.9.1', '0.9.0')).toBe(false);
    for (const bad of ['0.9.1-beta.1', '1.0.0-rc.1', '0.9.1+5', '0.9', '0.9.1.2', '', 'new', ' 1.0.0x', '١.٠.٠', '1234567.0.0']) {
      expect(isNewer('0.9.0', bad), bad).toBe(false);
    }
    expect(isNewer('', '0.9.1')).toBe(false);
    expect(parseVersion('v1.2.3')).toEqual([1, 2, 3]);
    expect(parseVersion('1.2.3-beta')).toBeNull();
  });
});

describe('setting and schedule', () => {
  test('checks are on by default, remember off and on, survive broken storage', () => {
    const kv = mem();
    expect(loadUpdateChecks(kv)).toBe(true);
    saveUpdateChecks(kv, false);
    expect(loadUpdateChecks(kv)).toBe(false);
    saveUpdateChecks(kv, true);
    expect(loadUpdateChecks(kv)).toBe(true);
    const bad: KeyValue = { get: () => { throw new Error('x'); }, set: () => { throw new Error('x'); } };
    expect(loadUpdateChecks(bad)).toBe(true);
    expect(() => saveUpdateChecks(bad, false)).not.toThrow();
  });
  test('every 6 hours, never when off', () => {
    expect(shouldAutoCheck(true, null, 0)).toBe(true);
    expect(shouldAutoCheck(false, null, 0)).toBe(false);
    expect(shouldAutoCheck(true, 0, 6 * H - 1)).toBe(false);
    expect(shouldAutoCheck(true, 0, 6 * H)).toBe(true);
    expect(shouldAutoCheck(false, 0, 100 * H)).toBe(false);
    expect(shouldAutoCheck(true, 10 * H, 5 * H)).toBe(true);   // the clock went back
    expect(UPDATE_INTERVAL_MS).toBe(6 * H);
  });
});

describe('texts', () => {
  test('every error code has its own text, unknown ones a general one', () => {
    const codes = ['network', 'signature', 'bad_manifest', 'not_found', 'bad_file', 'insecure', 'installer', 'no_update'];
    const texts = codes.map(updateErrorText);
    expect(new Set(texts).size).toBe(codes.length);
    expect(updateErrorText('weird')).toBe(updateErrorText(undefined));
    expect(texts).not.toContain(updateErrorText('weird'));
    expect(updateErrorText('signature')).toMatch(/Подпись/);
    expect(updateErrorText('not_found')).toBe('Обновлений пока нет.');
  });
  test('an update that did not install is reported once after the restart', () => {
    const kv = mem();
    expect(attemptResult(kv, '0.9.0')).toBeNull();
    markAttempt(kv, '0.9.1');
    expect(attemptResult(kv, '0.9.0')).toMatch(/Обновление 0\.9\.1 не установилось/);
    expect(attemptResult(kv, '0.9.0')).toBeNull();          // only once
    markAttempt(kv, '0.9.1');
    expect(attemptResult(kv, '0.9.1')).toBeNull();          // it did install
    expect(attemptResult(kv, '0.9.0')).toBeNull();          // and the mark is gone
  });
});

function model(o: { current?: string; kv?: KeyValue; offer?: UpdateOffer | null; fail?: string; installFail?: string; now?: () => number } = {}) {
  const calls = { install: 0 };
  const m = new UpdateModel({
    current: o.current ?? '0.9.0', kv: o.kv ?? mem(), now: o.now,
    check: async () => { if (o.fail) throw o.fail; return o.offer === undefined ? { version: '0.9.1', notes: 'Что нового' } : o.offer; },
    install: async () => { calls.install++; if (o.installFail) throw o.installFail; },
  });
  return { m, calls };
}

describe('the button', () => {
  test('shown only for a newer version', async () => {
    for (const [v, shown] of [['0.9.1', true], ['0.9.0', false], ['0.8.9', false], ['0.9.1-beta', false], ['junk', false]] as const) {
      const { m } = model({ offer: { version: v, notes: '' } });
      await m.check(false);
      expect(m.getView().offer !== null, v).toBe(shown);
    }
    const { m } = model({ offer: null });
    await m.check(false);
    expect(m.getView().offer).toBeNull();
  });
  test('automatic errors are quiet, "Check now" says what happened', async () => {
    const { m } = model({ fail: 'network' });
    await m.check(false);
    expect(m.getView()).toMatchObject({ offer: null, phase: { kind: 'idle' }, manualResult: null, checking: false });
    await m.check(true);
    expect(m.getView().manualResult).toBe(updateErrorText('network'));
    const ok = model({ offer: null }).m;
    await ok.check(true);
    expect(ok.getView().manualResult).toBe('Установлена последняя версия.');
    const found = model().m;
    await found.check(true);
    expect(found.getView().manualResult).toBe('Доступно обновление 0.9.1.');
  });
  test('turned off: no automatic checks, the button goes, "Check now" still works', async () => {
    const kv = mem();
    let t = 0;
    const { m } = model({ kv, now: () => t });
    await m.tick();
    expect(m.fetches).toBe(1);
    expect(m.getView().offer?.version).toBe('0.9.1');
    m.setEnabled(false);
    expect(loadUpdateChecks(kv)).toBe(false);
    expect(m.getView().offer).toBeNull();
    t = 100 * H;
    await m.tick();
    expect(m.fetches).toBe(1);
    await m.check(true);
    expect(m.fetches).toBe(2);
    // a new model reads the saved choice
    const again = model({ kv }).m;
    expect(again.getView().enabled).toBe(false);
    await again.tick();
    expect(again.fetches).toBe(0);
  });
  test('automatic checks: not again within 6 hours', async () => {
    let t = 0;
    const { m } = model({ now: () => t });
    await m.tick();
    t = 6 * H - 1;
    await m.tick();
    expect(m.fetches).toBe(1);
    t = 6 * H;
    await m.tick();
    expect(m.fetches).toBe(2);
  });
  test('unknown own version: never asks', async () => {
    const { m } = model({ current: '' });
    await m.tick();
    await m.check(true);
    expect(m.fetches).toBe(0);
  });
});

describe('installing', () => {
  test('nothing is installed without the button', async () => {
    const { m, calls } = model();
    await m.check(false);
    await m.tick();
    expect(calls.install).toBe(0);
  });
  test('no offer: install does nothing', async () => {
    const { m, calls } = model();
    await m.install();
    expect(calls.install).toBe(0);
  });
  test('progress, then the app quits (the attempt is remembered for the next start)', async () => {
    const kv = mem();
    let release: () => void = () => undefined;
    const m = new UpdateModel({ current: '0.9.0', kv, check: async () => ({ version: '0.9.1', notes: '' }), install: () => new Promise<void>((r) => { release = r; }) });
    await m.check(false);
    const p = m.install();
    expect(m.getView().phase).toEqual({ kind: 'downloading', fraction: null });
    m.progress({ phase: 'download', done: 50, total: 200 });
    expect(m.getView().phase).toEqual({ kind: 'downloading', fraction: 0.25 });
    m.progress({ phase: 'install', done: 200, total: 200 });
    expect(m.getView().phase).toEqual({ kind: 'installing' });
    expect(kv.d['sq.updateAttempt']).toBe('0.9.1');
    release();
    await p;
  });
  test('a refused update: a message, a retry, the app keeps running, no leftover mark', async () => {
    const kv = mem();
    const { m, calls } = model({ kv, installFail: 'signature' });
    await m.check(false);
    await m.install();
    expect(m.getView().phase).toEqual({ kind: 'failed', message: updateErrorText('signature') });
    expect(m.getView().offer?.version).toBe('0.9.1');
    expect(attemptResult(kv, '0.9.0')).toBeNull();
    await m.install();                                  // "Повторить"
    expect(calls.install).toBe(2);
    // a later check of the same version keeps the message
    await m.check(false);
    expect(m.getView().phase.kind).toBe('failed');
  });
  test('progress without an install in flight is ignored', () => {
    const { m } = model();
    m.progress({ phase: 'install', done: 1, total: 1 });
    expect(m.getView().phase).toEqual({ kind: 'idle' });
  });
});

describe('timer', () => {
  afterEach(() => { vi.useRealTimers(); });
  test('first check after about 10 s, then every 6 hours', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(0);
    const { m } = model({ offer: null });
    m.start();
    m.start();                                          // twice: still one timer
    await vi.advanceTimersByTimeAsync(UPDATE_FIRST_DELAY_MS - 1);
    expect(m.fetches).toBe(0);
    await vi.advanceTimersByTimeAsync(1);
    expect(m.fetches).toBe(1);
    await vi.advanceTimersByTimeAsync(5 * H);
    expect(m.fetches).toBe(1);
    await vi.advanceTimersByTimeAsync(H + UPDATE_TICK_MS);
    expect(m.fetches).toBe(2);
    m.stop();
    await vi.advanceTimersByTimeAsync(24 * H);
    expect(m.fetches).toBe(2);
  });
});

describe('the card and the notification (0.16.0)', () => {
  const rig = (kv = mem(), seen = true) => {
    const s = { at: 1_000_000, offer: { version: '0.17.0', notes: 'n' } as UpdateOffer | null, seen, told: [] as (string | null)[], fail: false };
    const m = new UpdateModel({ current: '0.16.0', kv, now: () => s.at, seen: () => s.seen, notice: (v) => s.told.push(v), check: async () => s.offer, install: async () => { if (s.fail) throw 'network'; } });
    return { m, s, kv, card: () => m.getView().card, said: () => s.told.filter((v) => v !== null) };
  };
  test('a new version shows the card; nothing new, nothing shown', async () => {
    const r = rig(); await r.m.tick(); expect(r.card()).toBe(true); expect(r.said()).toEqual([]);          // the window is seen: no notification
    const q = rig(); q.s.offer = null; await q.m.tick(); expect(q.card()).toBe(false);
  });
  test('"Later" is a day, the button at the top stays; a restart does not forget it', async () => {
    const r = rig(); await r.m.tick(); r.m.later(); expect(r.card()).toBe(false); expect(r.m.getView().offer).not.toBeNull();
    r.s.at += 23 * H; await r.m.tick(); expect(r.card()).toBe(false);
    const again = rig(r.kv); again.s.at = r.s.at; await again.m.tick(); expect(again.card()).toBe(false);
    r.s.at += H; await r.m.tick(); expect(r.card()).toBe(true);
  });
  test('it comes back by itself between two checks of the server', async () => {
    const r = rig(); await r.m.tick(); r.s.at += 5 * H; r.m.later(); r.s.at += 24 * H - 2 * H; await r.m.tick(); const n = r.m.fetches; r.s.at += 2 * H; await r.m.tick(); expect(r.m.fetches).toBe(n); expect(r.card()).toBe(true);
  });
  test('a newer version does not wait', async () => {
    const r = rig(); await r.m.tick(); r.m.later(); r.s.offer = { version: '0.17.1', notes: '' }; r.s.at += 6 * H; await r.m.tick(); expect(r.card()).toBe(true);
  });
  test('a clock that was set back, or odd data: the card is shown', () => {
    const kv = mem(); kv.set('sq.updateLater', JSON.stringify({ version: '0.17.0', until: 5 * UPDATE_LATER_MS }));
    expect(laterLeft(kv, '0.17.0', 0)).toBe(0); expect(laterLeft(kv, '0.17.0', 4 * UPDATE_LATER_MS)).toBe(UPDATE_LATER_MS); expect(laterLeft(kv, '0.17.0', 5 * UPDATE_LATER_MS)).toBe(0); expect(laterLeft(kv, '0.17.1', 4.5 * UPDATE_LATER_MS)).toBe(0);
    for (const bad of ['', '{', '5', '{"version":"0.17.0","until":"x"}']) { kv.set('sq.updateLater', bad); expect(laterLeft(kv, '0.17.0', 0), bad).toBe(0); }
  });
  test('an unseen window: one notification for each version, not every six hours, and none after a restart', async () => {
    const r = rig(mem(), false); await r.m.tick(); expect(r.said()).toEqual(['0.17.0']); r.s.at += 6 * H; await r.m.tick(); expect(r.said()).toEqual(['0.17.0']);
    const again = rig(r.kv, false); await again.m.tick(); expect(again.said()).toEqual([]);
    r.s.offer = { version: '0.18.0', notes: '' }; r.s.at += 6 * H; await r.m.tick(); expect(r.said()).toEqual(['0.17.0', '0.18.0']);
  });
  test('"Later" also takes the notification away; put off: no notification', async () => {
    const r = rig(); await r.m.tick(); r.m.later(); expect(r.s.told.at(-1)).toBeNull(); r.s.seen = false; r.s.at += 6 * H; await r.m.tick(); expect(r.said()).toEqual([]);
  });
  test('checks turned off: the card and the notification go', async () => {
    const r = rig(); await r.m.tick(); r.m.setEnabled(false); expect(r.card()).toBe(false); expect(r.s.told.at(-1)).toBeNull();
  });
  test('a click on the notification shows the card, also a put off one', async () => {
    const r = rig(); await r.m.tick(); r.m.later(); r.m.showCard(); expect(r.card()).toBe(true); r.s.at += 6 * H; await r.m.tick(); expect(r.card()).toBe(true);
    const none = rig(); none.m.showCard(); expect(none.card()).toBe(false);
  });
  test('a failed install can be put off too', async () => {
    const r = rig(); r.s.fail = true; await r.m.tick(); await r.m.install(); expect(r.m.getView().phase.kind).toBe('failed'); r.m.later(); expect(r.m.getView().phase.kind).toBe('idle'); expect(r.card()).toBe(false);
  });
  test('what is new, without its heading', () => {
    expect(newsOf('Что нового:\r\n• раз\r\n• два')).toBe('• раз\n• два'); expect(newsOf('## Что нового в 0.17.0\n\nраз')).toBe('раз'); expect(newsOf('Что нового')).toBe('Что нового'); expect(newsOf('• раз')).toBe('• раз'); expect(newsOf('')).toBe('');
  });
});

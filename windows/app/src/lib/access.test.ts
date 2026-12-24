import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ACCESS_ABOUT, ACCESS_MODES, AccessModel, RESTART_AFTER_MS, accessText, parseAccess, pendingText, type AccessReport } from './access';

const report = (x: Partial<AccessReport>): AccessReport => ({ mode: 'auto', state: 'checking', active: false, covers: true, pending: false, auto: true, ...x });
const states = ['off', 'checking', 'open', 'spare', 'helped', 'restart', 'nothing', 'proxy', 'offline', 'failed'] as const;
function make(playing = false, first: unknown = report({})) {
  const d = { status: vi.fn(async () => first), setMode: vi.fn(async (m: string) => report({ mode: m as never, state: 'open' }) as unknown), restart: vi.fn(async () => undefined), notice: vi.fn(), playing: vi.fn(() => playing) };
  return { d, m: new AccessModel(d) };
}
beforeEach(() => { vi.useFakeTimers(); });
afterEach(() => { vi.useRealTimers(); });

describe('access to SoundCloud', () => {
  it('reads only what it knows', () => {
    expect(parseAccess(report({ state: 'helped' }))).toEqual(report({ state: 'helped' }));
    for (const x of [null, 5, 'open', {}, { mode: 'auto' }, { mode: 'maybe', state: 'open' }, { mode: 'auto', state: 'fine' }]) expect(parseAccess(x)).toBeNull();
  });
  it('has a different text for every state, in neutral words', () => {
    const texts = states.map((state) => accessText(report({ state })));
    expect(new Set(texts).size).toBe(states.length);
    expect(accessText(report({ state: 'helped', covers: false }))).toContain('Обложки');
    for (const t of [...texts, ACCESS_ABOUT, ...ACCESS_MODES.map((m) => m.title)]) { expect(t.length).toBeGreaterThan(3); expect(t).not.toMatch(/vpn|впн|блокир|обход|—/i); }
  });
  it('says what waits for a restart', () => {
    expect(pendingText(report({}))).toBe('');
    expect(pendingText(report({ state: 'restart', pending: true }))).toContain('Включится');
    expect(pendingText(report({ mode: 'always', state: 'open', pending: true }))).toContain('Выбор');
  });
  it('restarts once by itself when a way was found and nothing plays', async () => {
    const { d, m } = make();
    m.start(); await vi.advanceTimersByTimeAsync(0);
    expect(m.getView()?.state).toBe('checking');
    m.take(report({ state: 'restart', pending: true })); m.take(report({ state: 'restart', pending: true }));
    expect(d.notice).toHaveBeenCalledTimes(1); expect(d.restart).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(RESTART_AFTER_MS + 10);
    expect(d.restart).toHaveBeenCalledTimes(1);
  });
  it('never stops the music, not even music that began meanwhile', async () => {
    const a = make(true); a.m.take(report({ state: 'restart' }));
    await vi.advanceTimersByTimeAsync(60_000); expect(a.d.restart).not.toHaveBeenCalled(); expect(a.d.notice).toHaveBeenCalledTimes(1);
    const b = make(); b.m.take(report({ state: 'restart' })); b.d.playing.mockReturnValue(true);
    await vi.advanceTimersByTimeAsync(60_000); expect(b.d.restart).not.toHaveBeenCalled(); expect(b.d.notice).toHaveBeenCalledTimes(2);
  });
  it('does not restart twice in a row, nor after the person has switched it off', async () => {
    const a = make(); a.m.take(report({ state: 'restart', auto: false }));
    await vi.advanceTimersByTimeAsync(60_000); expect(a.d.restart).not.toHaveBeenCalled();
    const b = make(); b.m.take(report({ state: 'restart' })); b.m.take(report({ mode: 'off', state: 'off' }));
    await vi.advanceTimersByTimeAsync(60_000); expect(b.d.restart).not.toHaveBeenCalled();
    const c = make(); c.m.take(report({ state: 'restart' })); c.m.stop();
    await vi.advanceTimersByTimeAsync(60_000); expect(c.d.restart).not.toHaveBeenCalled();
  });
  it('says it once when nothing helps, and is quiet otherwise', () => {
    const { d, m } = make();
    for (const state of ['open', 'spare', 'helped', 'proxy', 'offline', 'failed'] as const) m.take(report({ state }));
    expect(d.notice).not.toHaveBeenCalled();
    m.take(report({ state: 'nothing' })); m.take(report({ state: 'nothing' })); expect(d.notice).toHaveBeenCalledTimes(1);
  });
  it('an event that came before the first answer is not overwritten by it', async () => {
    const { m } = make(); m.start(); m.take(report({ state: 'open' })); await vi.advanceTimersByTimeAsync(0);
    expect(m.getView()?.state).toBe('open');
  });
  it('saves the choice, and says so when that fails', async () => {
    const { d, m } = make(); const seen = vi.fn(); m.subscribe(seen);
    await m.setMode('always'); expect(d.setMode).toHaveBeenCalledWith('always'); expect(m.getView()?.mode).toBe('always'); expect(seen).toHaveBeenCalled();
    d.setMode.mockRejectedValueOnce('bad'); await m.setMode('off'); expect(m.getView()?.mode).toBe('always'); expect(d.notice).toHaveBeenCalledTimes(1);
    d.restart.mockRejectedValueOnce('no'); await m.restart(); expect(d.notice).toHaveBeenCalledTimes(2);
  });
});

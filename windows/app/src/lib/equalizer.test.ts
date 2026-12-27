import { describe, expect, it } from 'vitest';
import cases from '../../../scripts/eq-cases.json';
import { BANDS, BoardPlan, EqualizerModel, LABELS, OWN_MOST, READY, bandText, chosenOwn, curveOf, eq, freshSettings, gainText, isChanged, isUnsaved, lift, noteOf, parseSettings, presetName, quieter, section, solve, takeHand, tidy, titleOf, type EqualizerSettings } from './equalizer';

const near = (a: number, b: number, by: number) => expect(Math.abs(a - b), `${a} ~ ${b}`).toBeLessThanOrEqual(by);
const kv = (start: Record<string, string> = {}) => { const m = new Map(Object.entries(start)); return { m, writes: 0, get(k: string) { return m.get(k) ?? null; }, set(k: string, v: string) { this.writes++; m.set(k, v); } }; };

describe('the common table (the same for the Mac and for the engine)', () => {
  it('has the same presets', () => { expect(READY).toEqual(cases.presets); expect(LABELS.length).toBe(BANDS.length); });
  it('has the same curves', () => {
    expect(cases.curves.length).toBeGreaterThan(15);
    for (const c of cases.curves as { gains: number[]; strengths: number[]; quieter: number; lift: Record<string, number[][]> }[]) {
      const x = solve(c.gains), at = curveOf(c.gains);
      x.forEach((v, i) => near(v, c.strengths[i], 0.002));
      near(quieter(c.gains), c.quieter, 0.002);
      for (const [hz, db] of c.lift['44100']) near(at(hz), db, 0.002);
      for (const [rate, places] of Object.entries(c.lift)) for (const [hz, db] of places) near(x.reduce((n, g, i) => n + lift(section(i, g, Number(rate)), hz, Number(rate)), 0), db, 0.002);
    }
  });
  it('has the same names and values', () => {
    for (const [raw, taken, result] of cases.names as [string, string[], string][]) expect(presetName(raw, taken), JSON.stringify(raw)).toBe(result);
    for (const [a, b] of cases.tidy as [number, number][]) expect(tidy(a)).toBe(b);
    for (const x of [NaN, Infinity, '5', null, undefined, {}]) expect(tidy(x)).toBe(0);
    expect(Object.is(tidy(-0.1), 0)).toBe(true);
  });
});

describe('what the user does', () => {
  const with1 = eq.save('Мой', 'a')(eq.move(2, 6)(freshSettings()));
  it('starts off and flat', () => expect(freshSettings()).toEqual({ on: false, gains: Array(10).fill(0), chosen: 'flat', own: [] }));
  it('a touch turns it on', () => {
    expect(eq.choose('trap')(freshSettings())).toMatchObject({ on: true, chosen: 'trap', gains: READY[2].gains });
    expect(eq.move(0, 0)(freshSettings())).toMatchObject({ on: true, chosen: 'flat' });
    expect(eq.move(3, 2.3)(freshSettings())).toMatchObject({ on: true, chosen: null, gains: [0, 0, 0, 2.5, 0, 0, 0, 0, 0, 0] });
    const s = freshSettings();
    expect(eq.choose('no such')(s)).toBe(s); expect(eq.move(10, 3)(s)).toBe(s); expect(eq.move(-1, 3)(s)).toBe(s);
    expect(READY[0].gains).toEqual(Array(10).fill(0));
  });
  it('saves, changes, overwrites, renames and deletes own presets', () => {
    expect(with1).toMatchObject({ chosen: 'a', own: [{ id: 'a', name: 'Мой' }] }); expect(isUnsaved(with1)).toBe(false);
    const moved = eq.move(2, 1)(with1);
    expect([isChanged(moved), isUnsaved(moved), moved.chosen, titleOf(moved)]).toEqual([true, true, 'a', 'Мой, изменён']);
    expect(chosenOwn(moved)!.gains[2]).toBe(6);
    expect(isChanged(eq.move(2, 6)(moved))).toBe(false);
    expect(eq.overwrite()(moved).own[0].gains[2]).toBe(1);
    expect(titleOf(eq.rename('a', ' Другой\nдля  дачи ')(with1))).toBe('Другой для дачи');
    expect(eq.rename('a', 'мой')(with1).own[0].name).toBe('мой');                          // its own name is not taken
    expect(eq.rename('a', 'трэп')(with1).own[0].name).toBe('трэп 2');
    expect(eq.remove('a')(with1)).toMatchObject({ own: [], chosen: null, gains: with1.gains });
    expect(eq.remove('a')(eq.choose('rock')(with1)).chosen).toBe('rock');
    expect(eq.save('x', 'a')(with1)).toBe(with1); expect(eq.save('x', 'trap')(with1)).toBe(with1);
    expect(titleOf(eq.move(0, 3)(freshSettings()))).toBe('Свой звук');
  });
  it('keeps at most twenty', () => {
    let s: EqualizerSettings = freshSettings();
    for (let i = 0; i < 25; i++) s = eq.save('Набор', `id${i}`)(s);
    expect(s.own.length).toBe(OWN_MOST); expect(new Set(s.own.map((o) => o.name)).size).toBe(OWN_MOST);
  });
  it('is read back as it was written, broken pieces are left out', () => {
    expect(parseSettings(JSON.stringify(with1))).toEqual(with1);
    for (const t of [null, '', '[]', 'null', '5', '{', '{"gains":[1,2]}', '{"on":true,"gains":"x"}']) expect(parseSettings(t)).toEqual(freshSettings());
    const s = parseSettings(JSON.stringify({ on: true, gains: [99, 0.3, null, 0, 0, 0, 0, 0, 0, 0], chosen: 'bass', own: [null, 7, { id: 'a', name: 'Рок', gains: READY[1].gains }, { id: 'a', name: 'twice', gains: READY[1].gains }, { id: 'flat', name: 'x', gains: READY[1].gains }, { id: 'b', name: 'short', gains: [1] }] }));
    expect(s).toEqual({ on: true, gains: [12, 0.5, 0, 0, 0, 0, 0, 0, 0, 0], chosen: null, own: [{ id: 'a', name: 'Рок 2', gains: READY[1].gains }] });
    expect(parseSettings(JSON.stringify({ on: true, gains: READY[1].gains, chosen: 'bass' })).chosen).toBe('bass');
    expect(parseSettings(JSON.stringify({ ...with1, gains: Array(10).fill(1) }))).toMatchObject({ chosen: 'a' });
  });
});

describe('the model', () => {
  it('is heard at once and written when the hand lets go', () => {
    const k = kv(), heard: (number[] | null)[] = [], m = new EqualizerModel(k, (g) => heard.push(g));
    expect(heard).toEqual([]);                                                            // off: the engine is flat by itself
    for (let i = 1; i <= 6; i++) m.change(eq.move(0, i / 2), false);
    expect(heard.map((g) => g![0])).toEqual([0.5, 1, 1.5, 2, 2.5, 3]); expect(k.writes).toBe(0);
    m.change((s) => s); expect(k.writes).toBe(1); m.change((s) => s); expect(k.writes).toBe(1);
    m.change(eq.save('Мой', 'a')); expect(heard.length).toBe(6);                          // a name is not a sound
    m.change(eq.turn(false)); expect(heard.at(-1)).toBeNull(); expect(m.getView().quieter).toBe(0);
    m.change(eq.turn(false)); m.change(eq.rename('a', 'Б')); expect(heard.length).toBe(7);
    m.change(eq.turn(true)); expect(heard.at(-1)![0]).toBe(3);
    const again: (number[] | null)[] = [];
    expect(new EqualizerModel(k, (g) => again.push(g)).getView()).toEqual({ ...m.getView() });
    expect(again).toEqual([m.getView().settings.gains]);
  });
  it('works without a storage', () => {
    const broken = { get() { throw new Error('no'); }, set() { throw new Error('no'); } }, m = new EqualizerModel(broken, () => {});
    m.change(eq.choose('trap')); expect(m.getView().settings.chosen).toBe('trap');
  });
  it('says what matters', () => {
    const m = new EqualizerModel(kv(), () => {});
    expect(noteOf(m.getView())).toBe('Музыка играет как есть.');
    m.change(eq.choose('flat')); expect(noteOf(m.getView())).toBe('');
    m.change(eq.choose('bass')); expect(noteOf(m.getView())).toMatch(/^Громкость снижена на [56] дБ, чтобы не хрипело\.$/);
    m.setBeyond(true); expect(noteOf(m.getView())).toContain('играет как есть');
    expect([0, 4.5, -3, 12].map(gainText)).toEqual(['0', '+4,5', '−3', '+12']);
    expect([0, 4, 5, 9].map(bandText)).toEqual(['31 Гц', '500 Гц', '1 кГц', '16 кГц']);
  });
});

describe('the board', () => {
  const plan = new BoardPlan(420, 260);
  it('draws the curve through every handle', () => {
    for (const p of READY) {
      const c = plan.curve(p.gains, 1);
      p.gains.forEach((g, i) => { const [, y] = c.reduce((a, b) => (Math.abs(b[0] - plan.x(i)) < Math.abs(a[0] - plan.x(i)) ? b : a)); near(y, plan.y(g), 1.2); });
      expect(c.every(([, y]) => y >= 2 && y <= 258)).toBe(true);
    }
  });
  it('goes with the hand', () => {
    near(plan.gain(plan.y(7)), 7, 1e-9);
    const by = takeHand(3, plan.y(5) + 8, 5, plan);
    near(by.value(plan.y(5) + 8), 5, 1e-9);                                                // taken by the handle: no jump
    near(takeHand(3, plan.y(-6), 5, plan).value(plan.y(-6)), -6, 1e-9);                 // beside it: it comes to the hand
    expect(takeHand(3, 40, 5, plan).value(plan.y(0.3))).toBe(0);
    expect(takeHand(3, 40, 5, plan).value(-900)).toBe(12); expect(takeHand(3, 40, 5, plan).value(900)).toBe(-12);
  });
});

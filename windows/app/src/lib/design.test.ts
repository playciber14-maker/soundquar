import { describe, expect, test } from 'vitest';
import {
  DEFAULT_PRESET, PLAIN_IDS, PRESETS, PRESET_IDS, contrast, cssVars, englishGreeting, fontStack, isPlain, loadEffects, loadPreset, pageHead, saveEffects, savePreset, shapeOf,
  type PresetId,
} from './design';
import type { KeyValue } from './store';

const mem = (): KeyValue => { const d: Record<string, string> = {}; return { get: (k) => (k in d ? d[k] : null), set: (k, v) => { d[k] = v; } }; };

describe('presets', () => {
  test('white on black is 21:1', () => { expect(contrast(0xffffff, 0x000000)).toBeCloseTo(21, 2); });
  test.each(PRESET_IDS)('%s: text is readable on every page background', (id) => {
    const t = PRESETS[id];
    for (const bg of [t.contentTop, t.contentBottom, t.surface]) {
      expect(contrast(t.textPrimary, bg)).toBeGreaterThanOrEqual(4.5);
      expect(contrast(t.textSecondary, bg)).toBeGreaterThanOrEqual(4.5);
    }
    expect(contrast(t.textMuted, t.contentTop)).toBeGreaterThanOrEqual(3);
    if (id === 'gothic' || id === 'y2k' || id === 'glitch' || id === 'ribs') expect(contrast(t.onAccent, t.accent)).toBeGreaterThanOrEqual(4.5);   // as on the Mac
  });
  test('gothic is only black, white and greys', () => {
    const g = PRESETS.gothic;
    for (const c of [g.sidebarTop, g.sidebarBottom, g.contentTop, g.contentBottom, g.surface, g.divider, g.textPrimary, g.textSecondary, g.textMuted, g.accent, g.accent2, g.onAccent, g.ornament]) {
      expect((c >> 16) & 255).toBe((c >> 8) & 255);
      expect((c >> 8) & 255).toBe(c & 255);
    }
  });
  test('light and dark: cute, y2k, ribs and white are light, the rest dark', () => {
    expect(PRESET_IDS.filter((p) => PRESETS[p].light).sort()).toEqual(['cute', 'ribs', 'white', 'y2k']);
  });
  test('the plain looks: one flat colour for the whole window, greys only, readable marks on the accent', () => {
    expect(PLAIN_IDS).toEqual(['black', 'white', 'gray']);
    expect(PRESETS.black.contentTop).toBe(0x000000);
    expect(PRESETS.white.contentTop).toBe(0xffffff);
    for (const id of PLAIN_IDS) {
      const t = PRESETS[id];
      expect(new Set([t.sidebarTop, t.sidebarBottom, t.contentTop, t.contentBottom]).size).toBe(1);
      for (const c of [t.contentTop, t.surface, t.divider, t.textPrimary, t.textSecondary, t.textMuted, t.accent, t.accent2, t.onAccent, t.ornament]) {
        expect((c >> 16) & 255).toBe((c >> 8) & 255);
        expect((c >> 8) & 255).toBe(c & 255);
      }
      for (const bg of [t.contentTop, t.surface]) expect(contrast(t.textMuted, bg)).toBeGreaterThanOrEqual(4);
      expect(contrast(t.onAccent, t.accent)).toBeGreaterThanOrEqual(7);
      expect(isPlain(id) && shapeOf(id)).toBe('classic');
      expect(pageHead('history', id)).toEqual(pageHead('history', 'classic'));
    }
    expect(PRESET_IDS.filter((p) => !isPlain(p)).every((p) => shapeOf(p) === p)).toBe(true);
  });
  test('every preset has all its values and fonts', () => {
    for (const id of PRESET_IDS) {
      const vars = cssVars(id);
      for (const k of ['--color-ink', '--color-accent', '--color-fade', '--font-sans', '--font-title', '--font-display', '--font-label', '--radius-xl', 'color-scheme']) {
        expect(vars[k], `${id} ${k}`).toBeTruthy();
      }
      expect(PRESETS[id].title).toBeTruthy();
    }
  });
  test('the colours reach CSS as #rrggbb; a custom accent replaces the preset one', () => {
    expect(cssVars('classic')['--color-accent']).toBe('#b44cf0');
    expect(cssVars('classic', 0x22c55e)['--color-accent']).toBe('#22c55e');
    expect(cssVars('gothic')['--color-fade']).toBe('#ffffff');
    expect(cssVars('cute')['--color-fade']).toBe('#000000');
    expect(cssVars('gothic')['--radius-3xl']).toBe('4px');
  });
  test('fonts: Mac names get Windows stand-ins, the bundled ones come first', () => {
    expect(fontStack('Hoefler Text')).toContain('Georgia');
    expect(fontStack('Menlo')).toContain('Consolas');
    expect(cssVars('gothic')['--font-title']).toMatch(/^'UnifrakturMaguntia'/);
    expect(cssVars('cute')['--font-title']).toMatch(/^'Pixelify Sans'/);
    expect(cssVars('classic')['--font-sans']).toContain('Segoe UI');
  });
});

describe('the person\'s choices', () => {
  test('a new install starts with gothic and full effects; saved choices come back', () => {
    const kv = mem();
    expect(DEFAULT_PRESET).toBe('gothic');
    expect(loadPreset(kv)).toBe('gothic');
    expect(loadEffects(kv)).toBe('full');
    savePreset(kv, 'y2k'); saveEffects(kv, 'calm');
    expect(loadPreset(kv)).toBe('y2k');
    expect(loadEffects(kv)).toBe('calm');
  });
  test('garbage or broken storage falls back to the defaults', () => {
    const kv = mem(); kv.set('sq.preset', 'neon'); kv.set('sq.effects', 'max');
    expect(loadPreset(kv)).toBe('gothic');
    expect(loadEffects(kv)).toBe('full');
    const bad: KeyValue = { get: () => { throw new Error('x'); }, set: () => { throw new Error('x'); } };
    expect(loadPreset(bad)).toBe('gothic');
    expect(() => savePreset(bad, 'cute')).not.toThrow();
  });
});

describe('page headings', () => {
  const get = (p: PresetId) => pageHead('history', p);
  test('gothic page titles are English, classic ones Russian, cute ones lowercase', () => {
    expect(get('gothic').title).toBe('History');
    expect(get('classic').title).toBe('История');
    expect(get('cute').title).toBe('история');
    expect(pageHead('catalog', 'gothic').title).toBe('Catalog');
    expect(pageHead('settings', 'cute').title).toBe('настройки');
    expect(pageHead('library', 'gothic').title).toBe('Library');
  });
  test('the greeting follows the preset', () => {
    const c = { greeting: 'Доброй ночи', name: 'Алексей' };
    expect(englishGreeting('Доброй ночи')).toBe('Good night');
    expect(englishGreeting('Добрый день')).toBe('Good afternoon');
    expect(pageHead('home', 'gothic', c)).toMatchObject({ title: 'Good night, ', lead: 'Алексей' });
    expect(pageHead('home', 'cute', c).title).toBe('доброй ночи, Алексей >_<');
    expect(pageHead('home', 'y2k', c).title).toBe('Доброй ночи, Алексей');
    expect(pageHead('home', 'classic', c)).toMatchObject({ title: 'Доброй ', lead: 'ночи, Алексей' });
    expect(pageHead('library', 'classic', c).title).toBe('Доброй ночи, Алексей');
    expect(pageHead('library', 'gothic', c).kicker).toBe('ДОБРОЙ НОЧИ, АЛЕКСЕЙ');
  });
});

import { describe, expect, it } from 'vitest';
import { buildSiteStyle, DEFAULT_SITE, isHex, SiteStyleStore, loadSiteSettings } from './sitestyle';
import { PRESET_IDS } from './design';
import type { KeyValue } from './store';

const mem = (): KeyValue & { m: Map<string, string> } => { const m = new Map<string, string>(); return { m, get: (k) => m.get(k) ?? null, set: (k, v) => { m.set(k, v); } }; };

describe('site style', () => {
  it('every style has a non-empty site theme and the accent variable first', () => {
    for (const p of PRESET_IDS) {
      const { page } = buildSiteStyle(p, DEFAULT_SITE);
      expect(page.startsWith(':root { --cumulus-accent:')).toBe(true);
      expect(page.length).toBeGreaterThan(200);
    }
  });
  it('classic follows the chosen theme, other styles bring their own', () => {
    const v = buildSiteStyle('classic', { ...DEFAULT_SITE, theme: 'violet' }).page;
    const a = buildSiteStyle('classic', { ...DEFAULT_SITE, theme: 'amoled' }).page;
    const d = buildSiteStyle('classic', { ...DEFAULT_SITE, theme: 'default' }).page;
    expect(v).not.toBe(a);
    expect(a).toContain('#000');
    expect(d).not.toContain('#000 !important');
    const g1 = buildSiteStyle('gothic', { ...DEFAULT_SITE, theme: 'violet' }).page;
    const g2 = buildSiteStyle('gothic', { ...DEFAULT_SITE, theme: 'amoled' }).page;
    expect(g1.split('\n').slice(1)).toEqual(g2.split('\n').slice(1));   // same theme file (only the accent variable line follows the theme, as on Mac)
  });
  it('accent: theme colour by default, the chosen one only when switched on', () => {
    expect(buildSiteStyle('classic', DEFAULT_SITE).page).toContain('--cumulus-accent: #b44cf0');
    expect(buildSiteStyle('classic', { ...DEFAULT_SITE, theme: 'default' }).page).toContain('--cumulus-accent: #ff5500');
    const on = buildSiteStyle('classic', { ...DEFAULT_SITE, useAccent: true, accent: '#22C55E' }).page;
    expect(on).toContain('--cumulus-accent: #22c55e');
    expect(on).toContain('.playbackTimeline__progressBar');
    expect(buildSiteStyle('gothic', { ...DEFAULT_SITE, useAccent: true, accent: '#22c55e' }).page).not.toContain('.playbackTimeline__progressBar');
  });
  it('hide header and custom CSS come last, frames get their own part', () => {
    const hidden = buildSiteStyle('gothic', { ...DEFAULT_SITE, hideHeader: true, customCSS: '/*mine*/' });
    expect(hidden.page).toContain('#app > header.header');
    expect(hidden.page.endsWith('/*mine*/')).toBe(true);
    expect(buildSiteStyle('gothic', { ...DEFAULT_SITE, hideHeader: false }).page).not.toContain('#app > header.header');
    expect(hidden.frames).toContain('main#main');
    expect(hidden.page).not.toContain('/*@frames*/');
    expect(hidden.frames).not.toContain('/*@frames*/');
  });
  it('the store keeps valid values, saves and tells subscribers once per change', () => {
    const kv = mem();
    const s = new SiteStyleStore(kv, 'a{}');
    let n = 0; s.subscribe(() => { n++; });
    s.set({ accent: 'nope' }); expect(s.get().accent).toBe('#ff5500'); expect(n).toBe(0);
    s.set({ accent: '#112233', useAccent: true }); expect(n).toBe(1);
    s.set({ accent: '#112233' }); expect(n).toBe(1);
    expect(loadSiteSettings(kv)).toMatchObject({ accent: '#112233', useAccent: true, hideHeader: true, theme: 'violet' });
    s.set({ hideHeader: false }); expect(loadSiteSettings(kv).hideHeader).toBe(false);
    expect(isHex('#abcdef') && !isHex('abcdef') && !isHex('#abc')).toBe(true);
  });
  it('too big CSS is refused', () => {
    const s = new SiteStyleStore(mem());
    s.set({ customCSS: 'x'.repeat(200_001) });
    expect(s.get().customCSS).toBe('');
  });
});

// The look of soundcloud.com inside the hidden site window (W6f): a site theme per app style, the accent colour,
// "hide the site header" and the user's own CSS. Same rules as the Mac app (ThemeManager.swift): one stylesheet for the
// top document and one for SoundCloud's own frames (the part after a `/*@frames*/` line).
import violet from '../themes/violet.css?raw';
import amoled from '../themes/amoled.css?raw';
import gothic from '../themes/gothic.css?raw';
import creepycute from '../themes/creepycute.css?raw';
import y2k from '../themes/y2k.css?raw';
import glitchcore from '../themes/glitchcore.css?raw';
import ribs from '../themes/ribs.css?raw';
import black from '../themes/black.css?raw';
import white from '../themes/white.css?raw';
import gray from '../themes/gray.css?raw';
import hideHeader from '../themes/hide-header.css?raw';
import { PRESETS, type PresetId } from './design';
import type { KeyValue } from './store';

export const SITE_THEMES = [{ id: 'violet', name: 'Violet' }, { id: 'default', name: 'Default' }, { id: 'amoled', name: 'AMOLED black' }] as const;
export type SiteThemeId = (typeof SITE_THEMES)[number]['id'];
export const DEFAULT_ACCENT = '#ff5500';
export const MAX_CSS_BYTES = 200_000;

const FILES: Record<string, string> = { violet, default: '', amoled, gothic, creepycute, y2k, glitchcore, ribs, black, white, gray };
const FRAMES_MARK = '/*@frames*/';

export interface SiteSettings { theme: SiteThemeId; useAccent: boolean; accent: string; hideHeader: boolean; customCSS: string }
export const DEFAULT_SITE: SiteSettings = { theme: 'violet', useAccent: false, accent: DEFAULT_ACCENT, hideHeader: true, customCSS: '' };

export const isHex = (s: string) => /^#[0-9a-f]{6}$/i.test(s);

function split(name: string): [string, string] {
  const t = FILES[name] ?? '';
  const i = t.indexOf(FRAMES_MARK);
  return i < 0 ? [t, ''] : [t.slice(0, i), t.slice(i + FRAMES_MARK.length)];
}

/** The stylesheets for the top document (`page`) and for the site's own frames (`frames`). */
export function buildSiteStyle(preset: PresetId, s: SiteSettings): { page: string; frames: string } {
  const accentHex = s.useAccent && isHex(s.accent) ? s.accent.toLowerCase() : s.theme === 'violet' ? '#b44cf0' : DEFAULT_ACCENT;
  const [sitePage, siteFrames] = split(preset === 'classic' ? s.theme : PRESETS[preset].siteCSS);
  let page = `:root { --cumulus-accent: ${accentHex}; }\n${sitePage}\n`;
  let frames = `${siteFrames}\n`;
  if (s.hideHeader) page += `${hideHeader}\n`;
  frames += 'main#main { padding-bottom: 110px !important; }\n';
  if (s.useAccent && preset === 'classic') {
    page += '.playbackTimeline__progressBar { background-color: var(--cumulus-accent) !important; }\n'
      + '.playbackTimeline__progressHandle { border-top-color: var(--cumulus-accent) !important; }\n';
  }
  page += s.customCSS;
  return { page, frames };
}

export function loadSiteSettings(kv: KeyValue): Omit<SiteSettings, 'customCSS'> {
  const get = (k: string) => { try { return kv.get(k); } catch { return null; } };
  const theme = SITE_THEMES.find((t) => t.id === get('sq.siteTheme'))?.id ?? DEFAULT_SITE.theme;
  const accent = get('sq.accent') ?? DEFAULT_ACCENT;
  return { theme, useAccent: get('sq.useAccent') === '1', accent: isHex(accent) ? accent.toLowerCase() : DEFAULT_ACCENT, hideHeader: get('sq.hideHeader') !== '0' };
}
export function saveSiteSettings(kv: KeyValue, s: SiteSettings) {
  try { kv.set('sq.siteTheme', s.theme); kv.set('sq.useAccent', s.useAccent ? '1' : '0'); kv.set('sq.accent', s.accent); kv.set('sq.hideHeader', s.hideHeader ? '1' : '0'); } catch { /* storage may be unavailable */ }
}

/** Holds the settings; the App pushes the stylesheet to the site window whenever they change. */
export class SiteStyleStore {
  private s: SiteSettings;
  private subs = new Set<() => void>();
  constructor(private kv: KeyValue, customCSS = '') { this.s = { ...loadSiteSettings(kv), customCSS }; }
  get = (): SiteSettings => this.s;
  subscribe = (f: () => void) => { this.subs.add(f); return () => { this.subs.delete(f); }; };
  set(patch: Partial<SiteSettings>) {
    const next = { ...this.s, ...patch };
    if (patch.accent !== undefined && !isHex(patch.accent)) next.accent = this.s.accent;
    if (next.customCSS.length > MAX_CSS_BYTES) next.customCSS = this.s.customCSS;
    if (JSON.stringify(next) === JSON.stringify(this.s)) return;
    this.s = next;
    saveSiteSettings(this.kv, next);
    this.subs.forEach((f) => f());
  }
}

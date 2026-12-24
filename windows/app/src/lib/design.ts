// The looks of the app (Mac: Design/Theme.swift). A preset is a set of tokens: colours, fonts, corner,
// light or dark. They are written as CSS variables on <html>, so every page restyles at once.
import type { KeyValue } from './store';
import { RIBS_TOKENS } from '../ribs/film';

export type PresetId = 'gothic' | 'cute' | 'y2k' | 'glitch' | 'ribs' | 'classic' | PlainId;
/** The plain looks: one flat black, white or grey, the shapes of «Классика» without its colours, glow and moving background. */
export type PlainId = 'black' | 'white' | 'gray';
export const PLAIN_IDS: PlainId[] = ['black', 'white', 'gray'];
export const PRESET_IDS: PresetId[] = ['gothic', 'cute', 'y2k', 'glitch', 'ribs', 'classic', ...PLAIN_IDS];
export const isPlain = (p: PresetId): p is PlainId => (PLAIN_IDS as PresetId[]).includes(p);
/** The look whose shapes and layout a preset is drawn with. */
export const shapeOf = (p: PresetId): Exclude<PresetId, PlainId> => (isPlain(p) ? 'classic' : p);
/** The look a new install starts with (an install that already chose one keeps its choice). */
export const DEFAULT_PRESET: PresetId = 'gothic';

export interface FontSet {
  title: string | null;       // fixed page titles (Gothic: blackletter, Latin only, so English titles)
  display: string | null;     // big headings with any text
  body: string | null;
  label: string | null;       // small spaced-out captions
  rounded?: boolean;
  bodyScale: number;
  displayScale: number;
}
export interface Tokens {
  title: string;
  light: boolean;
  sidebarTop: number; sidebarBottom: number; contentTop: number; contentBottom: number;
  surface: number; divider: number;
  textPrimary: number; textSecondary: number; textMuted: number;
  accent: number; accent2: number; onAccent: number; ornament: number;
  corner: number;
  fonts: FontSet;
  siteCSS: string;            // themes/<name>.css for soundcloud.com pages (W6f)
  blurb: string;              // a line under the preset card in Settings
  siteBlurb: string;
}

/** One colour for the whole window, greys for the rest. */
const flat = (title: string, light: boolean, c: { bg: number; surface: number; line: number; ink: number; ink2: number; ink3: number; accent: number; onAccent: number }, words: string): Tokens => ({
  title, light, sidebarTop: c.bg, sidebarBottom: c.bg, contentTop: c.bg, contentBottom: c.bg, surface: c.surface, divider: c.line,
  textPrimary: c.ink, textSecondary: c.ink2, textMuted: c.ink3, accent: c.accent, accent2: c.accent, onAccent: c.onAccent, ornament: c.line,
  corner: 12, fonts: { ...none }, siteCSS: '', blurb: `${words}, без узоров и свечения`, siteBlurb: '',
});

const none = { title: null, display: null, body: null, label: null, bodyScale: 1, displayScale: 1 } as const;

export const PRESETS: Record<PresetId, Tokens> = {
  classic: {
    title: 'Классика', light: false,
    sidebarTop: 0x2c1938, sidebarBottom: 0x120c19, contentTop: 0x2a1238, contentBottom: 0x1a0d26, surface: 0x352543, divider: 0x4c2f5d,
    textPrimary: 0xfaf4fe, textSecondary: 0xc4b3d1, textMuted: 0x7a6388, accent: 0xb44cf0, accent2: 0xd8b4fe, onAccent: 0xffffff, ornament: 0x4c2f5d,
    corner: 12, fonts: { ...none }, siteCSS: 'violet', blurb: 'фиолетовое стекло, как раньше', siteBlurb: 'фиолетовые',
  },
  gothic: {
    title: 'Готика', light: false,
    sidebarTop: 0x0a0a0a, sidebarBottom: 0x000000, contentTop: 0x000000, contentBottom: 0x0a0a0a, surface: 0x101010, divider: 0x2c2c2c,
    textPrimary: 0xf2f2f2, textSecondary: 0xbdbdbd, textMuted: 0x7d7d7d, accent: 0xffffff, accent2: 0xd9d9d9, onAccent: 0x000000, ornament: 0xcfcfcf,
    corner: 2, fonts: { title: 'UnifrakturMaguntia', display: 'Hoefler Text', body: 'Hoefler Text', label: 'Menlo', bodyScale: 1.08, displayScale: 1 },
    siteCSS: 'gothic', blurb: 'чёрно-белое, фрактура, шипы, зерно ксерокса', siteBlurb: 'чёрно-белые с точечным растром',
  },
  cute: {
    title: 'Creepy cute', light: true,
    sidebarTop: 0xffe9f2, sidebarBottom: 0xffdbe9, contentTop: 0xfff6fa, contentBottom: 0xffe4ee, surface: 0xffffff, divider: 0xf2b8cf,
    textPrimary: 0x1c1418, textSecondary: 0x5a4650, textMuted: 0x8a6f7c, accent: 0xff4f9a, accent2: 0xd81b60, onAccent: 0x1c1418, ornament: 0x1c1418,
    corner: 0, fonts: { title: 'Pixelify Sans', display: 'Pixelify Sans', body: null, label: 'Pixelify Sans', rounded: true, bodyScale: 1, displayScale: 1 },
    siteCSS: 'creepycute', blurb: 'пиксели, розовое и белое, швы, немного крови', siteBlurb: 'светлые розовые с точками, картинки в своих цветах',
  },
  y2k: {
    title: 'Y2K', light: true,
    sidebarTop: 0xeef5ff, sidebarBottom: 0xdcebff, contentTop: 0xdcebff, contentBottom: 0xffffff, surface: 0xffffff, divider: 0xb9cdf0,
    textPrimary: 0x0a1f4d, textSecondary: 0x3a4f7a, textMuted: 0x5d6f96, accent: 0x1f4fd8, accent2: 0xff8ad8, onAccent: 0xffffff, ornament: 0x0b3a9e,
    corner: 14, fonts: { title: 'Arial Black', display: 'Arial Black', body: 'Tahoma', label: 'Andale Mono', bodyScale: 0.98, displayScale: 0.9 },
    siteCSS: 'y2k', blurb: 'небо, хром, искорки, глянцевый пластик', siteBlurb: 'светлые небесно-голубые с синими рамками',
  },
  glitch: {
    title: 'Glitchcore', light: false,
    sidebarTop: 0x12061a, sidebarBottom: 0x07020b, contentTop: 0x0a0410, contentBottom: 0x14051c, surface: 0x1a0a24, divider: 0x3a1650,
    textPrimary: 0xf3ecff, textSecondary: 0xc9b3e0, textMuted: 0x8f78a8, accent: 0x39ff6a, accent2: 0xb026ff, onAccent: 0x000000, ornament: 0x39ff6a,
    corner: 4, fonts: { title: 'Impact', display: 'Impact', body: 'Verdana', label: 'Andale Mono', bodyScale: 0.94, displayScale: 1.05 },
    siteCSS: 'glitchcore', blurb: 'кислотный неон, глитч, биоопасность', siteBlurb: 'тёмные, кислотно-зелёные и фиолетовые',
  },
  ribs: RIBS_TOKENS,
  black: { ...flat('Чёрная', false, { bg: 0x000000, surface: 0x121212, line: 0x2b2b2b, ink: 0xf5f5f5, ink2: 0xbdbdbd, ink3: 0x8c8c8c, accent: 0xffffff, onAccent: 0x000000 }, 'сплошной чёрный'), siteCSS: 'black', siteBlurb: 'чёрные, обложки в своих цветах' },
  white: { ...flat('Белая', true, { bg: 0xffffff, surface: 0xf4f4f4, line: 0xd6d6d6, ink: 0x111111, ink2: 0x484848, ink3: 0x707070, accent: 0x111111, onAccent: 0xffffff }, 'сплошной белый'), siteCSS: 'white', siteBlurb: 'белые, обложки в своих цветах' },
  gray: { ...flat('Серая', false, { bg: 0x3a3a3a, surface: 0x474747, line: 0x5f5f5f, ink: 0xf7f7f7, ink2: 0xd6d6d6, ink3: 0xb0b0b0, accent: 0xffffff, onAccent: 0x1c1c1c }, 'сплошной серый'), siteCSS: 'gray', siteBlurb: 'серые, обложки в своих цветах' },
};

/** The colour of the i-th bar of a chart in a plain look: five clearly different steps from the text colour to the panel. */
export const PLAIN_STEPS = [92, 70, 52, 37, 24];
export const plainStep = (i: number) => `color-mix(in srgb, var(--color-ink) ${PLAIN_STEPS[i % PLAIN_STEPS.length]}%, var(--color-surface))`;

// ---- fonts -----------------------------------------------------------------------------------------
// Windows has no Hoefler Text, Menlo or Andale Mono: the closest installed faces follow the Mac name.
const FALLBACK: Record<string, string> = {
  'Hoefler Text': "'Hoefler Text', Cambria, Georgia, 'Times New Roman', serif",
  Menlo: "Menlo, Consolas, 'Cascadia Mono', 'Courier New', monospace",
  'Andale Mono': "'Andale Mono', Consolas, 'Cascadia Mono', 'Courier New', monospace",
  UnifrakturMaguntia: "'UnifrakturMaguntia', 'Old English Text MT', serif",
  'Pixelify Sans': "'Pixelify Sans', 'Segoe UI', sans-serif",
  'Arial Black': "'Arial Black', 'Arial Bold', Arial, sans-serif",
  Tahoma: "Tahoma, 'Segoe UI', sans-serif",
  Impact: "Impact, 'Arial Narrow Bold', sans-serif",
  Verdana: "Verdana, 'Segoe UI', sans-serif",
  'Marck Script': "'Marck Script', 'Segoe Print', cursive",
  'Fira Sans Condensed': "'Fira Sans Condensed', 'Arial Narrow', 'Segoe UI', sans-serif",
};
const SYSTEM = '"Segoe UI Variable", "Segoe UI", system-ui, sans-serif';
export const fontStack = (name: string | null, fallback = SYSTEM) => (name ? FALLBACK[name] ?? `'${name}', ${fallback}` : fallback);

// ---- CSS variables ---------------------------------------------------------------------------------
export const hex = (n: number) => '#' + n.toString(16).padStart(6, '0');

export function cssVars(id: PresetId, accentOverride: number | null = null): Record<string, string> {
  const t = PRESETS[id];
  const f = t.fonts;
  const accent = accentOverride ?? t.accent;
  const c = t.corner;
  return {
    '--color-side-top': hex(t.sidebarTop), '--color-side-bottom': hex(t.sidebarBottom),
    '--color-content-top': hex(t.contentTop), '--color-content-bottom': hex(t.contentBottom),
    '--color-surface': hex(t.surface), '--color-line': hex(t.divider),
    '--color-ink': hex(t.textPrimary), '--color-ink-2': hex(t.textSecondary), '--color-ink-3': hex(t.textMuted),
    '--color-accent': hex(accent), '--color-accent-2': hex(t.accent2), '--color-on-accent': hex(t.onAccent), '--color-ornament': hex(t.ornament),
    '--color-fade': t.light ? '#000000' : '#ffffff',                 // base of faint hovers and fills
    '--font-sans': fontStack(f.body),
    '--font-title': fontStack(f.title ?? f.display, fontStack(f.body)),
    '--font-display': fontStack(f.display, fontStack(f.body)),
    '--font-label': fontStack(f.label, fontStack(f.body)),
    '--sq-body-scale': String(f.bodyScale),
    '--sq-display-scale': String(f.displayScale),
    '--radius-md': `${c * 0.5}px`, '--radius-lg': `${c * (2 / 3)}px`, '--radius-xl': `${c}px`,
    '--radius-2xl': `${c * (4 / 3)}px`, '--radius-3xl': `${c * 2}px`,
    'color-scheme': t.light ? 'light' : 'dark',
  };
}

// ---- contrast (used by the tests, like the Mac self-test) -------------------------------------------
export function luminance(h: number): number {
  const ch = (v: number) => { const c = v / 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4; };
  return 0.2126 * ch((h >> 16) & 255) + 0.7152 * ch((h >> 8) & 255) + 0.0722 * ch(h & 255);
}
export function contrast(a: number, b: number): number {
  const la = luminance(a), lb = luminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

// ---- the person's choices ----------------------------------------------------------------------------
export type EffectsLevel = 'full' | 'calm' | 'off';
export const EFFECTS: { id: EffectsLevel; title: string }[] = [{ id: 'full', title: 'Полные' }, { id: 'calm', title: 'Спокойные' }, { id: 'off', title: 'Выкл.' }];

export function loadPreset(kv: KeyValue): PresetId {
  try { const v = kv.get('sq.preset') as PresetId | null; return v && PRESET_IDS.includes(v) ? v : DEFAULT_PRESET; } catch { return DEFAULT_PRESET; }
}
export function savePreset(kv: KeyValue, p: PresetId) { try { kv.set('sq.preset', p); } catch { /* storage may be unavailable */ } }
export function loadEffects(kv: KeyValue): EffectsLevel {
  try { const v = kv.get('sq.effects') as EffectsLevel | null; return v === 'full' || v === 'calm' || v === 'off' ? v : 'full'; } catch { return 'full'; }
}
export function saveEffects(kv: KeyValue, e: EffectsLevel) { try { kv.set('sq.effects', e); } catch { /* storage may be unavailable */ } }

// ---- page headings (Mac: the `switch SQDesign.preset` at the top of each page) -----------------------
export type HeadPage = 'home' | 'catalog' | 'library' | 'history' | 'settings';
export interface Head { kicker: string; title: string; lead?: string }

/** "Доброй ночи" → "ночи", for the greeting line. */
export const greetingWord = (g: string) => g.split(' ').slice(1).join(' ');
const EN_GREETING: Record<string, string> = { ночи: 'Good night', утро: 'Good morning', день: 'Good afternoon', вечер: 'Good evening' };
export const englishGreeting = (g: string) => EN_GREETING[greetingWord(g)] ?? 'Good evening';

/** What the heading of a page says in a preset. `hello` is "Доброй ночи, Имя" (Library) and the greeting parts (Home). */
export function pageHead(page: HeadPage, preset: PresetId, ctx: { greeting?: string; name?: string } = {}): Head {
  const p = shapeOf(preset);
  const g = ctx.greeting ?? 'Добрый вечер', name = ctx.name ?? '';
  const hello = name ? `${g}, ${name}` : g;
  const word = greetingWord(g), first = g.split(' ')[0];
  switch (page) {
    case 'catalog':
      return p === 'gothic' ? { kicker: '+ DISCOVER · ОТКРЫВАЙ НОВОЕ', title: 'Catalog' }
        : p === 'cute' ? { kicker: 'открывай новое ^_^', title: 'каталог' }
        : p === 'classic' ? { kicker: 'ОТКРЫВАЙ НОВОЕ', title: 'Каталог' }
        : { kicker: 'Открывай новое', title: 'Каталог' };
    case 'history':
      return p === 'gothic' ? { kicker: '+ PLAY LOG · ЖУРНАЛ ПРОСЛУШИВАНИЙ', title: 'History' }
        : p === 'cute' ? { kicker: 'что ты слушал(а) x_x', title: 'история' }
        : p === 'classic' ? { kicker: 'ЖУРНАЛ', title: 'История' }
        : p === 'ribs' ? { kicker: '', title: 'История болезни' }
        : { kicker: 'Журнал', title: 'История' };
    case 'settings':
      return p === 'gothic' ? { kicker: '+ SETUP · ПРИЛОЖЕНИЕ', title: 'Settings' }
        : p === 'cute' ? { kicker: 'подкрути под себя ^_^', title: 'настройки' }
        : p === 'classic' ? { kicker: 'ПРИЛОЖЕНИЕ', title: 'Настройки' }
        : { kicker: 'Приложение', title: 'Настройки' };
    case 'library':
      return p === 'gothic' ? { kicker: hello.toUpperCase(), title: 'Library' }
        : p === 'cute' ? { kicker: hello.toLowerCase() + ' ^_^', title: 'библиотека' }
        : p === 'classic' ? { kicker: 'БИБЛИОТЕКА', title: hello }
        : p === 'ribs' ? { kicker: hello, title: 'Библиотека' }
        : { kicker: 'Библиотека', title: hello };
    case 'home':
      return p === 'gothic' ? { kicker: 'THE CURRENT · ЛИЧНАЯ РЕКА · 24/7', title: `${englishGreeting(g)}, `, lead: name }
        : p === 'cute' ? { kicker: 'личная речка · течёт 24/7 ~', title: `${first.toLowerCase()} ${word}, ${name} >_<` }
        : p === 'classic' ? { kicker: 'ЛИЧНАЯ РЕКА · ТЕЧЁТ 24/7', title: `${first} `, lead: `${word}, ${name}` }
        : { kicker: 'Личная река · течёт 24/7', title: `${first} ${word}, ${name}` };
  }
}

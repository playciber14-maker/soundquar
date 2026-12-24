import { createContext, useCallback, useContext, useEffect, useLayoutEffect, useMemo, useState, type ReactNode } from 'react';
import { PRESETS, cssVars, isPlain, shapeOf, loadEffects, loadPreset, saveEffects, savePreset, type EffectsLevel, type PresetId, type Tokens } from '../lib/design';
import { webStorage } from '../lib/store';
import { pixelPolygon } from '../lib/shapes';
import { dressed, loadSeason, saveSeason, untilMidnight, type SeasonMode } from '../ribs/season';

/** Writes a look onto <html>: colours, fonts, corner, light or dark. Everything on the page follows. */
export function applyDesign(preset: PresetId, root: HTMLElement = document.documentElement) {
  for (const [k, v] of Object.entries(cssVars(preset))) root.style.setProperty(k, v);
  for (const n of [2, 3, 4, 5]) root.style.setProperty(`--sq-px${n}`, pixelPolygon(n));   // stepped pixel corners (Creepy cute)
  root.dataset.preset = shapeOf(preset);
  if (isPlain(preset)) root.dataset.plain = preset; else delete root.dataset.plain;
}

interface Ctx {
  /** "На рёбрах": the New Year outfit, the person's choice and whether it is on today. */
  season: SeasonMode; setSeason: (m: SeasonMode) => void; newYear: boolean;
  preset: PresetId; tokens: Tokens; setPreset: (p: PresetId) => void; effects: EffectsLevel; setEffects: (e: EffectsLevel) => void;
}
const DesignContext = createContext<Ctx | null>(null);

export function DesignProvider({ children }: { children: ReactNode }) {
  const kv = useMemo(() => webStorage(), []);
  const [preset, setP] = useState<PresetId>(() => loadPreset(kv));
  const [effects, setE] = useState<EffectsLevel>(() => loadEffects(kv));
  const [season, setS] = useState<SeasonMode>(() => loadSeason(kv));
  const [today, setToday] = useState(() => new Date());
  // the outfit comes and goes by itself: looked at again at midnight
  useEffect(() => { const id = setTimeout(() => setToday(new Date()), Math.min(untilMidnight(new Date()) + 1000, 3_600_000)); return () => clearTimeout(id); }, [today]);
  const newYear = dressed(season, today);
  useLayoutEffect(() => { applyDesign(preset); document.documentElement.dataset.effects = effects; }, [preset, effects]);
  // The other window of the app (the mini player) follows a look chosen in Settings: the shared storage tells it.
  useEffect(() => {
    const on = () => { setP(loadPreset(kv)); setE(loadEffects(kv)); setS(loadSeason(kv)); };
    window.addEventListener('storage', on);
    return () => window.removeEventListener('storage', on);
  }, [kv]);
  const setPreset = useCallback((p: PresetId) => { setP(p); savePreset(kv, p); }, [kv]);
  const setEffects = useCallback((e: EffectsLevel) => { setE(e); saveEffects(kv, e); }, [kv]);
  const setSeason = useCallback((m: SeasonMode) => { setS(m); setToday(new Date()); saveSeason(kv, m); }, [kv]);
  const value = useMemo(() => ({ season, setSeason, newYear, preset, tokens: PRESETS[preset], setPreset, effects, setEffects }), [season, setSeason, newYear, preset, setPreset, effects, setEffects]);
  return <DesignContext.Provider value={value}>{children}</DesignContext.Provider>;
}

export function useDesign(): Ctx {
  const c = useContext(DesignContext);
  if (!c) throw new Error('useDesign outside DesignProvider');
  return c;
}

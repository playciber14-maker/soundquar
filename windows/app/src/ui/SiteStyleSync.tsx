import { useEffect, useRef, useSyncExternalStore } from 'react';
import { useDesign } from './design';
import { buildSiteStyle, SiteStyleStore } from '../lib/sitestyle';
import { apiLogSet, customCssRead, customCssWrite, inTauri, siteStyle } from '../lib/tauri';
import { loadApiLog } from '../lib/apilog';
import { webStorage } from '../lib/store';

let store: SiteStyleStore | null = null;
/** The one holder of the site-look settings (Settings changes it, this component sends it to the site window). */
export function siteStyleStore(): SiteStyleStore { return (store ??= new SiteStyleStore(webStorage())); }

/** Writes the user's CSS to custom.css (after a short pause while typing). Used by the Settings editor. */
export const customFile = {
  modified: 0,
  timer: 0 as unknown as ReturnType<typeof setTimeout>,
  save(text: string) {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => { void customCssWrite(text).then((m) => { this.modified = m; }).catch(() => undefined); }, 400);
  },
};

/** Sends the site stylesheet to the site window whenever the style, theme, accent or CSS changes, and watches custom.css for edits made elsewhere. */
export function SiteStyleSync() {
  const { preset } = useDesign();
  const st = siteStyleStore();
  const s = useSyncExternalStore(st.subscribe, st.get);
  const first = useRef(true);

  useEffect(() => {
    if (!inTauri()) return undefined;
    const css = buildSiteStyle(preset, s);
    const t = setTimeout(() => { void siteStyle(css.page, css.frames).catch(() => undefined); }, first.current ? 0 : 150);
    first.current = false;
    return () => clearTimeout(t);
  }, [preset, s]);

  useEffect(() => {
    if (!inTauri()) return undefined;
    let dead = false;
    const pull = async () => {
      try {
        const f = await customCssRead();
        if (dead || !f || f.modified === customFile.modified) return;
        customFile.modified = f.modified;
        st.set({ customCSS: f.text });
      } catch { /* the file may be busy; try again in a second */ }
    };
    void pull();
    const id = setInterval(() => { void pull(); }, 1000);
    return () => { dead = true; clearInterval(id); };
  }, [st]);

  useEffect(() => { if (inTauri()) void apiLogSet(loadApiLog(webStorage())).catch(() => undefined); }, []);
  return null;
}

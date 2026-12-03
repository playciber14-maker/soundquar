import { useEffect, useRef } from 'react';
import type { PlayerStore } from '../lib/store';
import type { Page } from './nav';

/** The shortcuts of the Mac menu, with Ctrl instead of Command: Ctrl+K search, Ctrl+, settings, Ctrl+Alt+P play/pause,
 *  Ctrl+Right / Ctrl+Left next / previous, Alt+Left / Alt+Right back / forward. */
export function useShortcuts(a: { store: PlayerStore; focusSearch: () => void; goTo: (p: Page) => void; back: () => void; forward: () => void }) {
  const ref = useRef(a);
  ref.current = a;
  useEffect(() => {
    const on = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      const typing = !!t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.isContentEditable);
      const k = e.key.toLowerCase(), c = ref.current;
      if (e.ctrlKey && !e.altKey && !e.shiftKey && k === 'k') { e.preventDefault(); c.focusSearch(); return; }
      if (e.ctrlKey && !e.altKey && k === ',') { e.preventDefault(); c.goTo('settings'); return; }
      if (e.ctrlKey && e.altKey && k === 'p') { e.preventDefault(); c.store.togglePlay(); return; }
      if (typing) return;
      if (e.ctrlKey && !e.altKey && e.key === 'ArrowRight') { e.preventDefault(); c.store.next(); return; }
      if (e.ctrlKey && !e.altKey && e.key === 'ArrowLeft') { e.preventDefault(); c.store.previous(); return; }
      if (e.altKey && !e.ctrlKey && e.key === 'ArrowLeft') { e.preventDefault(); c.back(); return; }
      if (e.altKey && !e.ctrlKey && e.key === 'ArrowRight') { e.preventDefault(); c.forward(); }
    };
    window.addEventListener('keydown', on);
    return () => window.removeEventListener('keydown', on);
  }, []);
}

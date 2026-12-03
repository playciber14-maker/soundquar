import { useCallback, useState } from 'react';
import type { PlaylistRef } from '../lib/playlist';

export type Page = 'home' | 'catalog' | 'library' | 'history' | 'settings';
export const PAGE_TITLES: Record<Page, string> = {
  home: 'Главная', catalog: 'Каталог', library: 'Библиотека', history: 'История', settings: 'Настройки',
};
/** Where "open on the site" leads for each section. */
export const SITE_PATHS: Record<Exclude<Page, 'settings'>, string> = {
  home: '/', catalog: '/discover', library: '/you/library', history: '/you/history',
};

/** One visited screen: a section, or a playlist opened from a section. */
export interface Entry { page: Page; playlist?: PlaylistRef }
const same = (a: Entry, b: Entry) => a.page === b.page && a.playlist?.id === b.playlist?.id;

/** The visited screens, with back and forward (like a browser). */
export function useNav(start: Page = 'home', startPlaylist?: PlaylistRef) {
  const [st, setSt] = useState({ stack: [startPlaylist ? { page: start, playlist: startPlaylist } : { page: start }] as Entry[], at: 0 });
  const push = useCallback((e: Entry) => setSt((s) => (same(s.stack[s.at], e) ? s : { stack: [...s.stack.slice(0, s.at + 1), e], at: s.at + 1 })), []);
  const go = useCallback((p: Page) => push({ page: p }), [push]);
  const openPlaylist = useCallback((ref: PlaylistRef) => setSt((s) => {
    const cur = s.stack[s.at];
    const e = { page: cur.page, playlist: ref };
    return same(cur, e) ? s : { stack: [...s.stack.slice(0, s.at + 1), e], at: s.at + 1 };
  }), []);
  const back = useCallback(() => setSt((s) => ({ ...s, at: Math.max(0, s.at - 1) })), []);
  const forward = useCallback(() => setSt((s) => ({ ...s, at: Math.min(s.stack.length - 1, s.at + 1) })), []);
  const cur = st.stack[st.at];
  return { page: cur.page, playlist: cur.playlist ?? null, at: st.at, go, openPlaylist, back, forward, canBack: st.at > 0, canForward: st.at < st.stack.length - 1 };
}

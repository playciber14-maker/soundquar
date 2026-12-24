// Can the window be seen? The page itself does not notice on Windows when its window is minimised or hidden to the tray
// (WebView2 goes on drawing), so the Rust side says so (seen.rs); document.hidden covers the rest.
import { listenApp } from './tauri';

let window_ = true;
const subs = new Set<() => void>();
const now = () => window_ && !(typeof document !== 'undefined' && document.hidden);
let last = now(), started = false;
const check = () => { const v = now(); if (v !== last) { last = v; subs.forEach((f) => f()); } };
function start() {
  if (started || typeof document === 'undefined') return;
  started = true;
  document.addEventListener('visibilitychange', check);
  listenApp('window-seen', (x) => { if (typeof x === 'boolean') { window_ = x; check(); } });
}
export const windowSeen = (): boolean => { start(); return last; };
export function onWindowSeen(f: () => void): () => void { start(); subs.add(f); return () => { subs.delete(f); }; }
/** For checks in a browser. */
export function pretendSeen(v: boolean) { window_ = v; check(); }

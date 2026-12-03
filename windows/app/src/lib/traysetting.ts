// "Closing the window hides the app to the tray": the choice is kept here, the Rust side only gets a flag.
import type { KeyValue } from './store';

const KEY = 'sq.closeToTray';

/** On unless the person turned it off. */
export function loadCloseToTray(kv: KeyValue): boolean {
  try { return kv.get(KEY) !== '0'; } catch { return true; }
}
export function saveCloseToTray(kv: KeyValue, on: boolean) {
  try { kv.set(KEY, on ? '1' : '0'); } catch { /* storage may be unavailable */ }
}

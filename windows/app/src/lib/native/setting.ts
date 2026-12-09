// "Play in the app (beta)": off unless the person turned it on. The Rust side needs no flag: the choice is read when a play starts.
import type { KeyValue } from '../store';

const KEY = 'sq.native';

export function loadNative(kv: KeyValue): boolean {
  try { return kv.get(KEY) === '1'; } catch { return false; }
}
export function saveNative(kv: KeyValue, on: boolean) {
  try { kv.set(KEY, on ? '1' : '0'); } catch { /* storage may be unavailable */ }
}

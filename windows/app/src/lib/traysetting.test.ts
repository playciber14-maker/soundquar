import { describe, expect, test } from 'vitest';
import { loadCloseToTray, saveCloseToTray } from './traysetting';
import type { KeyValue } from './store';

const mem = (): KeyValue => { const d: Record<string, string> = {}; return { get: (k) => (k in d ? d[k] : null), set: (k, v) => { d[k] = v; } }; };

describe('close to tray setting', () => {
  test('is on by default, remembers off and on', () => {
    const kv = mem();
    expect(loadCloseToTray(kv)).toBe(true);
    saveCloseToTray(kv, false);
    expect(loadCloseToTray(kv)).toBe(false);
    saveCloseToTray(kv, true);
    expect(loadCloseToTray(kv)).toBe(true);
  });
  test('broken storage does not break anything', () => {
    const bad: KeyValue = { get: () => { throw new Error('x'); }, set: () => { throw new Error('x'); } };
    expect(loadCloseToTray(bad)).toBe(true);
    expect(() => saveCloseToTray(bad, false)).not.toThrow();
  });
});

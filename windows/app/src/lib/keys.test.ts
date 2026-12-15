import { describe, expect, test } from 'vitest';
import { handlePlayerKey, parseSystemKey, routeSystemKey, type SystemKey } from './keys';

const ALL: SystemKey[] = ['play', 'pause', 'toggle', 'next', 'previous'];

describe('the tray and the media keys', () => {
  test('only the five names are taken', () => {
    for (const k of ALL) expect(parseSystemKey(k)).toBe(k);
    for (const bad of ['', 'Play', 'stop', 'seekTo', 'toggleLike', null, undefined, 1, {}, ['toggle']]) expect(parseSystemKey(bad)).toBeNull();
  });
  test('while the site plays, every key is the site command it was before', () => {
    for (const k of ALL) for (const playing of [true, false]) expect(routeSystemKey(k, false, playing)).toEqual({ to: 'site', name: k });
  });
  test('while the own player plays, the keys are the player bar buttons', () => {
    expect(routeSystemKey('toggle', true, true)).toEqual({ to: 'own', action: 'togglePlay' });
    expect(routeSystemKey('toggle', true, false)).toEqual({ to: 'own', action: 'togglePlay' });
    expect(routeSystemKey('next', true, true)).toEqual({ to: 'own', action: 'next' });
    expect(routeSystemKey('previous', true, false)).toEqual({ to: 'own', action: 'previous' });
  });
  test('Play and Pause of the media panel only act when they change something', () => {
    expect(routeSystemKey('play', true, false)).toEqual({ to: 'own', action: 'togglePlay' });
    expect(routeSystemKey('play', true, true)).toEqual({ to: 'none' });
    expect(routeSystemKey('pause', true, true)).toEqual({ to: 'own', action: 'togglePlay' });
    expect(routeSystemKey('pause', true, false)).toEqual({ to: 'none' });
  });
  test('the event handler passes checked keys only', () => {
    const got: SystemKey[] = [];
    const p = { systemKey: (k: SystemKey) => { got.push(k); } };
    expect(handlePlayerKey(p, 'next')).toBe(true);
    expect(handlePlayerKey(p, 'eval(1)')).toBe(false);
    expect(handlePlayerKey(p, { name: 'next' })).toBe(false);
    expect(got).toEqual(['next']);
  });
});

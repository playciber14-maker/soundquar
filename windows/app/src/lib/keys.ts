// The tray entries and the media keys (Windows' media panel, the keyboard's Play/Pause, Next, Previous). The Rust side
// (tray.rs, media.rs) sends them to this window as the "player-key" event. While the app's own player has a session they are the
// player bar's buttons (as in the mini player); before anything was started they are passed on as a plain command, which the
// own player's transport ignores (0.8.0: the site never plays).

export type SystemKey = 'play' | 'pause' | 'toggle' | 'next' | 'previous';

const KEYS: readonly SystemKey[] = ['play', 'pause', 'toggle', 'next', 'previous'];

/** The event's payload, or null when it is not one of the five names. */
export function parseSystemKey(x: unknown): SystemKey | null {
  return typeof x === 'string' && (KEYS as readonly string[]).includes(x) ? (x as SystemKey) : null;
}

export type KeyRoute =
  | { to: 'own'; action: 'togglePlay' | 'next' | 'previous' }
  | { to: 'site'; name: SystemKey }
  | { to: 'none' };

/** Where a key goes. `ownActive`: the app's own player has a session (playing or paused); `playing`: what the player bar shows. */
export function routeSystemKey(key: SystemKey, ownActive: boolean, playing: boolean): KeyRoute {
  if (!ownActive) return { to: 'site', name: key };
  switch (key) {
    case 'toggle': return { to: 'own', action: 'togglePlay' };
    case 'play': return playing ? { to: 'none' } : { to: 'own', action: 'togglePlay' };
    case 'pause': return playing ? { to: 'own', action: 'togglePlay' } : { to: 'none' };
    case 'next': return { to: 'own', action: 'next' };
    case 'previous': return { to: 'own', action: 'previous' };
  }
}

/** The event handler: a checked key goes to the store (PlayerStore.systemKey); anything else is dropped. */
export function handlePlayerKey(p: { systemKey(k: SystemKey): void }, payload: unknown): boolean {
  const k = parseSystemKey(payload);
  if (!k) return false;
  p.systemKey(k);
  return true;
}

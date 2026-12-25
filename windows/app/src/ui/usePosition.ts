import { useEffect, useReducer, useSyncExternalStore } from 'react';
import type { PlayerLike } from '../lib/mini';
import { displayPosition } from '../lib/player';

/** The position in seconds, smooth between the site's reports. Only the components that call it redraw. */
export function usePosition(s: Pick<PlayerLike, 'subscribeClock' | 'getClock'>, hz: number) {
  const clock = useSyncExternalStore(s.subscribeClock, s.getClock);
  const [, tick] = useReducer((n: number) => n + 1, 0);
  useEffect(() => {
    if (!clock.playing) return;
    const id = setInterval(tick, 1000 / hz);
    return () => clearInterval(id);
  }, [clock, hz]);
  // counted here, not kept: another track never shows the old one's place, not even for one frame
  return { pos: displayPosition(clock.position, clock.at, Date.now(), clock.playing, clock.duration), duration: clock.duration };
}

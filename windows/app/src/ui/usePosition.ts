import { useEffect, useState, useSyncExternalStore } from 'react';
import type { PlayerLike } from '../lib/mini';
import { displayPosition } from '../lib/player';

/** The position in seconds, smooth between the site's reports. Only the components that call it redraw. */
export function usePosition(s: Pick<PlayerLike, 'subscribeClock' | 'getClock'>, hz: number) {
  const clock = useSyncExternalStore(s.subscribeClock, s.getClock);
  const [pos, setPos] = useState(() => displayPosition(clock.position, clock.at, Date.now(), clock.playing, clock.duration));
  useEffect(() => {
    const tick = () => setPos(displayPosition(clock.position, clock.at, Date.now(), clock.playing, clock.duration));
    tick();
    if (!clock.playing) return;
    const id = setInterval(tick, 1000 / hz);
    return () => clearInterval(id);
  }, [clock, hz]);
  return { pos, duration: clock.duration };
}

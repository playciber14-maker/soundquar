// The small window's page: no player of its own. The main window sends what plays ("mini-state"); the buttons send commands back
// ("mini-command"), which the main window checks (lib/mini.ts). In a browser preview it shows invented data.
import { useEffect, useMemo, useState, useSyncExternalStore } from 'react';
import { MotionConfig } from 'motion/react';
import { RemotePlayer, parseMiniBars, type MiniBars, type MiniSnapshot, type PlayerLike } from './lib/mini';
import { EMPTY_STATE } from './lib/player';
import { PlayerStore } from './lib/store';
import { mockTransport } from './lib/mock';
import { previewWaveform } from './lib/preview';
import { emitApp, inTauri, listenApp, miniBack, miniClose } from './lib/tauri';
import { MiniWindowView } from './ui/MiniPlayer';

const { position: _p, ...emptyTrack } = EMPTY_STATE;
void _p;

export function MiniApp() {
  const p = useMemo<PlayerLike>(() => {
    if (!inTauri()) {
      const q = new URLSearchParams(location.search);
      return new PlayerStore(mockTransport({ playing: q.get('paused') === null, position: Number(q.get('pos') ?? 42), liked: q.get('liked') !== null }));
    }
    return new RemotePlayer((c) => { void emitApp('main', 'mini-command', c).catch(() => undefined); },
      { track: emptyTrack, hasTrack: false, skipping: false, starting: false, notice: null, volume: 0.6, muted: false, shuffleWanted: false, repeatWanted: 'off', queueOpen: false });
  }, []);
  const url = useSyncExternalStore(p.subscribeView, p.getView).track.url;
  const [waves, setWaves] = useState<MiniBars[]>([]);        // the last few: the next track's comes before the track
  const bars = useMemo(() => (inTauri() ? waves.find((w) => w.url === url)?.bars ?? [] : previewWaveform(url.length)), [waves, url]);
  useEffect(() => listenApp('mini-bars', (x) => { const b = parseMiniBars(x); if (b) setWaves((w) => [b, ...w.filter((o) => o.url !== b.url)].slice(0, 3)); }), []);
  useEffect(() => {
    if (!(p instanceof RemotePlayer)) return undefined;
    const off = listenApp('mini-state', (x) => { if (x && typeof x === 'object' && 'view' in x && 'clock' in x) p.receive(x as MiniSnapshot); });
    // The listener is set up a moment later than this line runs: ask until the main window has answered.
    const hello = () => { void emitApp('main', 'mini-hello').catch(() => undefined); };
    hello();
    const id = setInterval(() => { if (p.ready) clearInterval(id); else hello(); }, 400);
    return () => { off(); clearInterval(id); };
  }, [p]);
  return (
    <MotionConfig reducedMotion="user">
      <div className="h-full w-full">
        <MiniWindowView s={p} bars={bars} onClose={() => void miniClose().catch(() => undefined)} onBack={() => void miniBack().catch(() => undefined)} />
      </div>
    </MotionConfig>
  );
}

import { useEffect, useState } from 'react';

/** The waveform bars of the playing track (empty until loaded, or when the site gives none). */
export function useWaveform(waveformFor: (trackUrl: string) => Promise<number[]>, trackUrl: string | null): number[] {
  const [state, setState] = useState<{ url: string | null; bars: number[] }>({ url: null, bars: [] });
  useEffect(() => {
    if (!trackUrl) { setState({ url: null, bars: [] }); return; }
    let alive = true;
    waveformFor(trackUrl).then((bars) => { if (alive) setState({ url: trackUrl, bars }); }, () => { if (alive) setState({ url: trackUrl, bars: [] }); });
    return () => { alive = false; };
  }, [waveformFor, trackUrl]);
  return state.url === trackUrl ? state.bars : [];
}

// Words that belong to the playing track: when the track changes, the old ones slide up and out and the new ones come in from
// below (Mac: Design/Flow/FlowSwap.swift). The old ones are a copy over the new ones that nobody can press or hear read out.
import { useRef, useState, type ReactNode } from 'react';
import type { FlowSource } from '../../lib/flow';
import { freshWave } from './run';
import { useFlowMotion } from './useFlowMotion';

/** A long mixing leaves time to read; a plain change is over as fast as its cover. */
export const NAME_SECONDS = { mixing: 0.7, short: 0.35 };

export function NameSwap({ flow, id, className = '', children }: { flow: FlowSource; id: string; className?: string; children: ReactNode }) {
  const { motion } = useFlowMotion();
  const last = useRef<{ id: string; words: ReactNode }>({ id, words: children });
  const drawn = useRef(flow.getFlow().wave?.id ?? 0);
  const [ghost, setGhost] = useState<{ n: number; id: string; words: ReactNode; seconds: number } | null>(null);
  let now = ghost;
  if (last.current.id !== id) {
    const w = freshWave(flow, drawn.current);
    now = w && motion !== 'none' ? { n: w.id, id, words: last.current.words, seconds: w.mixing ? NAME_SECONDS.mixing : NAME_SECONDS.short } : null;
    if (w) drawn.current = w.id;
    setGhost(now);
  }
  last.current = { id, words: children };
  const move = now && now.id === id ? now : null, kind = motion === 'wave' ? 'move' : 'fade';
  return (
    <div className={`relative ${className}`}>
      <div key={move ? `new ${move.n}` : 'new'} data-swap={move ? kind : undefined} className="sq-name-in" style={move ? { animationDuration: `${move.seconds}s` } : undefined}>{children}</div>
      {move && (
        <div key={`old ${move.n}`} data-swap={kind} aria-hidden className="sq-name-out pointer-events-none absolute inset-0 select-none" style={{ animationDuration: `${move.seconds}s` }}
          onAnimationEnd={(e) => { if (e.target === e.currentTarget) setGhost((g) => (g?.n === move.n ? null : g)); }}>{move.words}</div>
      )}
    </div>
  );
}

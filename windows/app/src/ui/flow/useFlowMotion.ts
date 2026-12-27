import { motionMode } from '../../lib/backdrop';
import { useCovered } from '../covered';
import { useDesign } from '../design';
import { useHidden, useReduceMotion } from '../LiveBackdrop';
import type { FlowMotion } from './run';

/** How much the change of a track may move now: the effects setting, the system's wish for less motion, and whether the window can be seen. */
export function useFlowMotion(): { motion: FlowMotion; calm: boolean } {
  const { effects } = useDesign();
  const reduce = useReduceMotion(), hidden = useHidden() || useCovered();
  const m = motionMode(effects, reduce, hidden);
  return { motion: hidden ? 'none' : m === 'run' ? 'wave' : 'fade', calm: effects === 'calm' };
}

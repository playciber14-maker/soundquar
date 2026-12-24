import type { XRayModel } from './model';

/** Where things are in one X-ray view. Everything is in mockup units; `unit` turns them into CSS pixels. */
export interface Stage {
  w: number; h: number;                                        // the view, CSS pixels
  unit: number; ox: number; oy: number;                        // CSS pixels: where unit (0, 0) is
  record: { x: number; y: number; scale: number } | null;
  films: boolean;
  spine: { x: number; y: number; w: number; h: number; gain: number; grain: number; radius: number } | null;
  ground: number;                                              // what the light comes through: the table or a rail
}

/** Draws one frame of a model into a picture on the page. */
export interface Painter {
  /** False: this one only makes still pictures (no graphics card). */
  readonly alive: boolean;
  paint(m: XRayModel, s: Stage, scale: number, groove: Float32Array, to: CanvasRenderingContext2D): void;
}
export const LAMPS: readonly (readonly [number, number, number])[] = [[0.89, 0.2, 0.13], [0.95, 0.64, 0.11], [0.15, 0.68, 0.4]];

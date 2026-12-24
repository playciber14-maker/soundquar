// Words in the pencil's hand (Mac: PencilTitle in Pages/RibsTable.swift). Letters the handwriting does not have put the whole
// text into the theme's plain face; long titles get smaller, then break into two lines.

import { useEffect, useState } from 'react';

/** What "Marck Script" can write (its character table). */
const LETTERS = /^[\u0020-\u007e\u00a1-\u00a3\u00a5-\u00a9\u00ab\u00ae-\u00b1\u00b4-\u00b5\u00b7-\u00b8\u00bb\u00bf-\u0131\u0133-\u0149\u014c-\u017e\u0192\u01fc-\u01ff\u0218-\u0219\u02c6-\u02c7\u02d8-\u02dd\u0401-\u040c\u040e-\u044f\u0451-\u045c\u045e-\u045f\u0490-\u0491\u1e80-\u1e85\u1ef2-\u1ef3\u2013-\u2014\u2018-\u201a\u201c-\u201e\u2020-\u2022\u2026\u2030\u2039-\u203a\u2044\u20ac\u2116\u2248\u2264-\u2265]*$/;
export const canWrite = (s: string) => LETTERS.test(s);
export const HAND = "'Marck Script', 'Segoe Print', cursive";
export const PLAIN = "'Fira Sans Condensed', 'Arial Narrow', 'Segoe UI', sans-serif";
/** The face for a short text by hand, and its size against the asked one. */
export const handStyle = (s: string, size: number) => (canWrite(s) ? { fontFamily: HAND, fontSize: size, fontWeight: 400 } : { fontFamily: PLAIN, fontSize: size * 0.8, fontWeight: 400 });

let ruler: CanvasRenderingContext2D | null | undefined;
/** The width of a text at 100 px, in px per px of font size. */
export function widthOf(s: string, hand: boolean): number {
  if (ruler === undefined) ruler = typeof document === 'undefined' ? null : document.createElement('canvas').getContext('2d');
  if (!ruler) return s.length * 0.5;
  ruler.font = hand ? `100px ${HAND}` : `600 100px ${PLAIN}`;
  return ruler.measureText(s).width / 100 - 0.02 * s.length;            // the title is set 2 % tighter
}

export interface Fit { hand: boolean; size: number; lines: string[]; width: number }
/** `measure`: the width of a text for one px of font size. */
export function fitTitle(raw: string, size: number, width: number, measure: (s: string, hand: boolean) => number = widthOf): Fit {
  const s = raw.trim().replace(/\s+/g, ' '), hand = canWrite(s), full = hand ? size : size * 0.66, one = measure(s, hand) * full;
  if (one <= width) return { hand, size: full, lines: [s], width: one };
  if (width / one >= 0.68) return { hand, size: (full * width) / one, lines: [s], width };
  // two lines, broken where the longer one is shortest
  const words = s.split(' ');
  let best = [s], most = one;
  for (let i = 1; i < words.length; i++) {
    const a = words.slice(0, i).join(' '), b = words.slice(i).join(' '), w = Math.max(measure(a, hand), measure(b, hand)) * full;
    if (w < most) { most = w; best = [a, b]; }
  }
  const z = Math.min(full * 0.64, Math.max(full * 0.36, (full * width) / most));
  return { hand, size: z, lines: best, width: Math.min(width, (most * z) / full) };
}
/** Lines of the faces, against their size. */
export const lineOf = (hand: boolean) => (hand ? 1.249 : 1.2);
/** The height of the whole title, its pencil line included. */
export const titleHeight = (f: Fit) => f.lines.length * lineOf(f.hand) * f.size - (f.lines.length - 1) * f.size * 0.3 + 10 + (f.lines.length > 1 ? 2 : -f.size * 0.13);

/** Re-renders once the pencil's face is loaded: titles are measured before they are drawn. */
export function useHandFont(): boolean {
  const [ok, setOk] = useState(() => typeof document !== 'undefined' && !!document.fonts?.check?.(`20px ${HAND.split(',')[0]}`));
  useEffect(() => {
    if (ok || !document.fonts?.load) return undefined;
    let alive = true;
    void Promise.all([document.fonts.load("20px 'Marck Script'", 'Аа'), document.fonts.load("600 20px 'Fira Sans Condensed'", 'Аа')]).then(() => { if (alive) setOk(true); }, () => undefined);
    return () => { alive = false; };
  }, [ok]);
  return ok;
}

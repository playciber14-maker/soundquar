// The pictures a cover's wave is drawn from: loaded ones are kept for a while, a cover without a picture gets its stand-in.
const kept = new Map<string, Promise<HTMLImageElement | null>>();

/** The picture at `src`, ready to be drawn; null when it cannot be loaded (then it is asked for again the next time). */
export function picture(src: string): Promise<HTMLImageElement | null> {
  const old = kept.get(src);
  if (old) { kept.delete(src); kept.set(src, old); return old; }
  const p = new Promise<HTMLImageElement | null>((done) => {
    const img = new Image();
    img.onload = () => { img.decode().then(() => done(img), () => done(img)); };
    img.onerror = () => { kept.delete(src); done(null); };
    img.src = src;
  });
  kept.set(src, p);
  if (kept.size > 12) kept.delete(kept.keys().next().value!);
  return p;
}

const NOTE = 'M9 18V6l10-2v12M9 18a3 3 0 1 1-3-3 3 3 0 0 1 3 3zm10-2a3 3 0 1 1-3-3 3 3 0 0 1 3 3z';
export interface Stand { from: string; to: string; down: boolean; note: string }

/** `make` paints a canvas of the view's size once. */
export function painted(w: number, h: number, make: (g: CanvasRenderingContext2D) => void): HTMLCanvasElement {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  const g = c.getContext('2d');
  if (g) make(g);
  return c;
}

/** The stand-in of a cover without a picture, as `Cover` shows it. `k`: canvas pixels per point. */
export const standIn = (s: Stand, w: number, h: number, k: number) => painted(w, h, (g) => {
  const l = g.createLinearGradient(0, 0, s.down ? 0 : w, h);
  l.addColorStop(0, s.from); l.addColorStop(1, s.to);
  g.fillStyle = l; g.fillRect(0, 0, w, h);
  const z = (22 * k) / 24;
  g.setTransform(z, 0, 0, z, w / 2 - 12 * z, h / 2 - 12 * z);
  g.strokeStyle = s.note; g.lineWidth = 1.8; g.lineCap = g.lineJoin = 'round';
  g.stroke(new Path2D(NOTE));
});

/** A picture as the cover shows it: filling the square, with the look's filter, in big cells when the look prints it so. */
export function dressed(img: HTMLImageElement, w: number, h: number, filter: string, cells = 0): HTMLCanvasElement {
  const iw = img.naturalWidth || w, ih = img.naturalHeight || h;
  return painted(w, h, (g) => {
    if (cells > 0) {
      const small = painted(cells, cells, (s) => { s.drawImage(img, 0, 0, cells, cells); });
      g.imageSmoothingEnabled = false;
      g.drawImage(small, 0, 0, w, h);
      return;
    }
    const k = Math.max(w / iw, h / ih);
    if (filter && filter !== 'none') g.filter = filter;
    g.imageSmoothingQuality = 'high';
    g.drawImage(img, (w - iw * k) / 2, (h - ih * k) / 2, iw * k, ih * k);
  });
}

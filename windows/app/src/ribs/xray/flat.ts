// The light table without a graphics card: ready pictures of the record and the films, a drawn spine. Nothing moves by itself.
import { FILM, RED, AMBER, GREEN, tone, type Stop } from '../film';
import type { XRayModel } from './model';
import { LAMPS, type Painter, type Stage } from './painter';
import { SCENE, rad } from './pose';

/** One vertebra: a waisted body with a spike above and below. */
function bone(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number) {
  const P = (u: number, v: number): [number, number] => [x + w * u, y + h * v];
  g.beginPath(); g.moveTo(...P(0.5, 0));
  for (const [u, v] of [[0.62, 0.17], [1, 0.2]]) g.lineTo(...P(u, v));
  g.quadraticCurveTo(...P(0.7, 0.5), ...P(1, 0.8));
  for (const [u, v] of [[0.62, 0.83], [0.5, 1], [0.38, 0.83], [0, 0.8]]) g.lineTo(...P(u, v));
  g.quadraticCurveTo(...P(0.3, 0.5), ...P(0, 0.2)); g.lineTo(...P(0.38, 0.17)); g.closePath(); g.fill();
}
const css = (c: readonly Stop[], v: number) => { const [r, g, b] = tone(c, v); return `rgb(${r | 0},${g | 0},${b | 0})`; };

export class FlatPainter implements Painter {
  readonly alive = false;
  private pictures = new Map<string, HTMLImageElement>();
  /** `onPicture`: a picture has loaded, draw again. */
  constructor(private readonly onPicture: () => void) {}
  private picture(name: string): HTMLImageElement | null {
    let i = this.pictures.get(name);
    if (!i) { i = new Image(); i.onload = this.onPicture; i.src = `/ribs/still/${name}.webp`; this.pictures.set(name, i); }
    return i.complete && i.naturalWidth > 0 ? i : null;
  }

  paint(m: XRayModel, s: Stage, scale: number, _groove: Float32Array, g: CanvasRenderingContext2D) {
    const k = s.unit * scale, year = m.newYear ? 'winter' : 'summer';
    g.setTransform(1, 0, 0, 1, 0, 0); g.globalCompositeOperation = 'source-over'; g.globalAlpha = 1;
    g.fillStyle = `#${s.ground.toString(16).padStart(6, '0')}`; g.fillRect(0, 0, g.canvas.width, g.canvas.height);
    g.setTransform(k, 0, 0, k, s.ox * scale, s.oy * scale);
    g.globalCompositeOperation = 'multiply';                                     // film on a light table
    if (s.record) { const i = this.picture(`record-${year}`), d = 480 * s.record.scale; if (i) g.drawImage(i, s.record.x, s.record.y, d, d); }
    if (s.films) for (const f of m.films) {
      const z = SCENE[f.scene], i = this.picture(`${f.scene}-${year}`);
      if (!i || f.gone) continue;
      g.save(); g.translate(f.x + z.w / 2, f.y - 12); g.rotate(rad(z.tilt)); g.drawImage(i, -z.w / 2, 0, z.w, z.h); g.restore();
    }
    if (s.spine && m.spine.n > 0) {
      const b = s.spine, n = m.spine.n, pw = b.w / n;
      g.fillStyle = css(FILM, 0.05); g.beginPath(); g.roundRect(b.x, b.y, b.w, b.h, b.radius); g.fill();
      g.globalCompositeOperation = 'source-over';
      for (let j = 0; j < n; j++) {
        const h = b.h * (0.24 + 0.72 * m.spine.amp[j]), on = m.spine.lit[j] > 0.5, lamp = m.newYear ? [RED, AMBER, GREEN][j % 3] : RED;
        g.fillStyle = css(on ? lamp : FILM, (on ? 0.56 : 0.58) + (j === m.hoverVertebra ? 0.12 : 0));
        bone(g, b.x + (j + 0.1) * pw, b.y + (b.h - h) / 2, pw * 0.8, h);
      }
    }
    g.globalCompositeOperation = 'source-over';
    if (s.record && m.newYear) {
      const r = s.record, small = r.scale * k < 0.75, size = small ? 1.4 : 1;
      g.setTransform(k * r.scale, 0, 0, k * r.scale, (s.ox + r.x * s.unit) * scale, (s.oy + r.y * s.unit) * scale);
      g.strokeStyle = 'rgb(7,18,32)'; g.lineWidth = 1.6;
      for (const c of m.cord) { g.beginPath(); c.forEach((p, i) => (i ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1]))); g.stroke(); }
      for (const l of m.lamps) {
        const c = LAMPS[l.color].map((v) => Math.round(255 * v * (0.35 + 0.65 * Math.min(1, l.b * 1.15)))), at = l.pos;
        if (l.b > 0.05) { const q = g.createRadialGradient(at[0], at[1], 0, at[0], at[1], 22 * size); q.addColorStop(0, `rgba(${c.join()},${0.5 * l.b})`); q.addColorStop(1, `rgba(${c.join()},0)`); g.fillStyle = q; g.fillRect(at[0] - 22 * size, at[1] - 22 * size, 44 * size, 44 * size); }
        g.fillStyle = `rgb(${c.join()})`; g.beginPath(); g.ellipse(at[0], at[1] + 1.5, 3.9 * size, 5.2 * size, 0, 0, 7); g.fill();
      }
    }
    g.setTransform(1, 0, 0, 1, 0, 0);
  }
}

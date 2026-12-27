// The playing track with what the big screen draws of it: the cover, its colours and the whole picture of its sound.
import { artworkSized, type Track } from '../lib/models';
import { BAR, lettersOn, mainColour, readable, rgb, tint, type RGB } from './colour';
import type { PlainId, Tokens } from '../lib/design';

export interface CoverLook {
  image: HTMLImageElement;
  /** The cover turned over at its right edge; null: the picture may not be read (then the played sound has one colour). */
  fringe: HTMLCanvasElement | null;
  accent: RGB; on: RGB;
}
/** The colours of the look the screen is drawn in. */
export interface Paper { id: PlainId; ground: RGB; ink: RGB; muted: RGB; surface: RGB; bar: RGB; onAccent: RGB }
export const paperOf = (id: PlainId, t: Tokens): Paper => ({ id, ground: rgb(t.contentTop), ink: rgb(t.textPrimary), muted: rgb(t.textMuted), surface: rgb(t.surface), bar: BAR[id], onAccent: rgb(t.onAccent) });

const kept = new Map<string, Promise<HTMLImageElement | null>>();
/** A picture whose pixels may be read. The site's picture server allows that; one that does not is still shown. */
export function picture(src: string): Promise<HTMLImageElement | null> {
  const old = kept.get(src);
  if (old) { kept.delete(src); kept.set(src, old); return old; }
  const get = (cors: boolean) => new Promise<HTMLImageElement | null>((done) => {
    const img = new Image();
    if (cors) img.crossOrigin = 'anonymous';
    img.onload = () => { img.decode().then(() => done(img), () => done(img)); };
    img.onerror = () => done(null);
    img.src = src;
  });
  const p = get(!src.startsWith('data:')).then((i) => i ?? (src.startsWith('data:') ? null : get(false))).then((i) => { if (!i) kept.delete(src); return i; });
  kept.set(src, p);
  if (kept.size > 8) kept.delete(kept.keys().next().value!);
  return p;
}

/** The middle square of a picture, `n` × `n`; `turned`: as in a mirror. */
function square(img: HTMLImageElement, n: number, turned = false): [HTMLCanvasElement, CanvasRenderingContext2D] | null {
  const c = document.createElement('canvas'); c.width = c.height = n;
  const g = c.getContext('2d', { willReadFrequently: true });
  if (!g) return null;
  const w = img.naturalWidth || n, h = img.naturalHeight || n, k = n / Math.min(w, h);
  if (turned) { g.translate(n, 0); g.scale(-1, 1); }
  g.imageSmoothingQuality = 'high';
  g.drawImage(img, (n - w * k) / 2, (n - h * k) / 2, w * k, h * k);
  return [c, g];
}
/** `known`: the accent found from a smaller copy of the same cover, so that it does not change when a sharper one comes. */
export function lookOf(image: HTMLImageElement, p: Paper, known: RGB | null): CoverLook {
  try {
    const small = known ? null : square(image, 48), main = small ? mainColour(small[1].getImageData(0, 0, 48, 48).data) : null;
    const accent = known ?? (main ? readable(main, p.ground) : p.ink), n = 400, big = square(image, n, true);
    if (!big) return { image, fringe: null, accent, on: lettersOn(accent) };
    const d = big[1].getImageData(0, 0, n, n);
    tint(d.data, p.ground, p.bar, accent);
    big[1].putImageData(d, 0, 0);
    // a canvas that was read lives in the computer's memory: painted with sixty times a second, it would go to the graphics card
    // every time (half a processor core). A fresh one stays there.
    const fringe = document.createElement('canvas'); fringe.width = fringe.height = n;
    fringe.getContext('2d')?.drawImage(big[0], 0, 0);
    return { image, fringe, accent, on: lettersOn(accent) };
  } catch { return { image, fringe: null, accent: p.ink, on: p.onAccent }; }          // the pixels may not be read
}

export class NowSong {
  look: CoverLook | null = null;
  /** Loudness, 0...1, as finely as SoundCloud has it (1800 values); null: on its way, empty: there is none. */
  samples: number[] | null = null;
  /** There is no cover to wait for. */
  failed = false;
  /** The small cover of the player bar: seen at once, while the sharp one is on its way. */
  quick: HTMLImageElement | null = null;
  private subs = new Set<() => void>(); private dead = false;
  /** `duration`: seconds, as the player says (a little different from what SoundCloud says). */
  constructor(readonly key: number, readonly track: Track, public duration: number) {}

  subscribe(f: () => void): () => void { this.subs.add(f); return () => { this.subs.delete(f); }; }
  private tell() { if (!this.dead) this.subs.forEach((f) => f()); }

  load(paper: Paper, samples: () => Promise<number[]>) {
    const cover = this.track.artworkUrl ?? this.track.artistAvatarUrl, middle = artworkSized(cover, 't500x500'), big = artworkSized(cover, 't1080x1080');
    this.failed = !cover;
    const take = (i: HTMLImageElement | null) => { if (i && !this.dead) { this.look = lookOf(i, paper, this.look?.accent ?? null); this.tell(); } return !!i; };
    if (middle) void (async () => {
      const small = await picture(middle).then(take), sharp = big && big !== middle ? await picture(big).then(take) : false;
      if (!small && !sharp) { this.failed = true; this.tell(); }
    })();
    samples().then((s) => { this.samples = s; this.tell(); }, () => { this.samples = []; this.tell(); });
  }
  stop() { this.dead = true; this.subs.clear(); }
}

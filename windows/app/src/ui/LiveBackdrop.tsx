import { useEffect, useMemo, useRef, useState, useSyncExternalStore, type CSSProperties, type ReactNode } from 'react';
import { counts, motionMode, rnd, slowFactor, type Motion } from '../lib/backdrop';
import type { Tint } from './useAmbience';
import type { PresetId } from '../lib/design';
import { onWindowSeen, windowSeen } from '../lib/seen';
import { cornerThorns, tribalCorner, sparkle, butterfly } from '../lib/shapes';
import { useDesign } from './design';
import { Sprite } from './ornaments';

// The moving background of every page (Mac: LiveBackdrop.swift): fog, thorns and symbols for Gothic; a dot screen, pixel hearts
// and a little blood for Creepy cute; sky, clouds, chrome drops and sparkles for Y2K; neon corners and glitch streaks for Glitchcore.

const sec = (n: number) => `${n.toFixed(2)}s`;

/** True while the person's system asks for less motion. */
export function useReduceMotion(): boolean {
  const [r, setR] = useState(() => typeof matchMedia !== 'undefined' && matchMedia('(prefers-reduced-motion: reduce)').matches);
  useEffect(() => {
    if (typeof matchMedia === 'undefined') return;
    const m = matchMedia('(prefers-reduced-motion: reduce)'), on = () => setR(m.matches);
    m.addEventListener('change', on);
    return () => m.removeEventListener('change', on);
  }, []);
  return r;
}
/** True while the window cannot be seen (hidden to the tray, minimised or on another desktop). */
export function useHidden(): boolean {
  return !useSyncExternalStore(onWindowSeen, windowSeen);
}

/** Sparse grey speckle, drawn once: photocopy noise. */
let noiseUrl: string | null = null;
function noise(): string {
  if (noiseUrl !== null) return noiseUrl;
  try {
    const c = document.createElement('canvas'); c.width = c.height = 200;
    const g = c.getContext('2d');
    if (!g) return (noiseUrl = '');
    for (let i = 0; i < 1500; i++) {
      const white = rnd(i, 21) < 0.65;
      g.fillStyle = white ? `rgba(255,255,255,${0.1 + 0.15 * rnd(i, 24)})` : 'rgba(0,0,0,0.4)';
      g.fillRect(Math.floor(rnd(i, 22) * 200), Math.floor(rnd(i, 23) * 200), 1.5, 1.5);
    }
    noiseUrl = `url(${c.toDataURL()})`;
  } catch { noiseUrl = ''; }
  return noiseUrl;
}

const glowBg = (x: string, y: string, r: number, color: string, a: number) =>
  `radial-gradient(circle ${r}px at ${x} ${y}, rgba(${color},${a}) 0%, rgba(${color},${(a * 0.35).toFixed(3)}) 55%, rgba(${color},0) 100%)`;

function Glow({ x, y, r, color, a, pulse = false, style }: { x: string; y: string; r: number; color: string; a: number; pulse?: boolean; style?: CSSProperties }) {
  return <div className={pulse ? 'sq-fill sq-glow' : 'sq-fill'} style={{ background: glowBg(x, y, r, color, a), ...style }} />;
}

/** A field of pieces that drift endlessly: each is drawn twice, one screen apart, in a field twice as tall. */
function Field({ items, seconds, up = false, mask }: { items: { x: number; y: number; node: ReactNode }[]; seconds: number; up?: boolean; mask?: string }) {
  return (
    <div className="sq-fill" style={mask ? { WebkitMaskImage: mask, maskImage: mask } : undefined}>
      <div className={`sq-field ${up ? 'up' : ''}`} style={{ animationDuration: sec(seconds) }}>
        {[0, 50].flatMap((off) => items.map((it, i) => <span key={`${off}-${i}`} style={{ left: `${it.x}%`, top: `${it.y / 2 + off}%` }}>{it.node}</span>))}
      </div>
    </div>
  );
}

/** Thorns or hooks in the four corners, drawn from a path in a 100 x 100 box. */
function Corners({ d, size, fill, stroke, strokeOpacity, flash, strokeWidth }: { d: string; size: number; fill: string; stroke: string; strokeOpacity: number; flash: string; strokeWidth: number }) {
  const spots: CSSProperties[] = [{ left: 0, top: 0 }, { right: 0, top: 0, transform: 'scaleX(-1)' }, { left: 0, bottom: 0, transform: 'scaleY(-1)' }, { right: 0, bottom: 0, transform: 'scale(-1,-1)' }];
  return (
    <>
      {spots.map((s, k) => (
        <svg key={k} className="sq-thorn" width={size} height={size} viewBox="0 0 100 100" style={{ position: 'absolute', ...s }} aria-hidden>
          <path className="fill" d={d} fill={fill} style={{ animationDelay: `${1.2 + 0.15 * k}s` }} />
          <path className="line" d={d} fill="none" stroke={stroke} strokeOpacity={strokeOpacity} strokeWidth={strokeWidth} pathLength={1} vectorEffect="non-scaling-stroke" style={{ animationDelay: `${0.15 * k}s` }} />
          <path className="flash" d={d} fill={flash} />
        </svg>
      ))}
    </>
  );
}

const vignette = (a: number) => `radial-gradient(circle farthest-corner at 50% 45%, transparent 60%, rgba(0,0,0,${a}) 100%)`;
const halftone = (a: number) => ({
  backgroundImage: `radial-gradient(circle, rgba(255,255,255,${a}) 1.6px, transparent 2.1px)`, backgroundSize: '8px 8px',
  WebkitMaskImage: 'radial-gradient(ellipse at 50% 50%, transparent 52%, #000 100%)', maskImage: 'radial-gradient(ellipse at 50% 50%, transparent 52%, #000 100%)',
} as CSSProperties);

function Gothic({ w, h, calm, slow }: { w: number; h: number; calm: boolean; slow: number }) {
  const n = counts('gothic', calm).glyphs!;
  const glyphs = ['+', '†', '✠', '·', '+', '×', '·'];
  const size = Math.min(260, Math.min(w, h) * 0.32);
  return (
    <>
      <Glow x="50%" y="-10%" r={Math.max(w, h) * 0.5} color="255,255,255" a={0.07} pulse />
      {[0, 1].map((band) => (
        <Field key={band} seconds={(h / (5 + 7 * band)) * slow}
          items={Array.from({ length: n }, (_, i) => ({
            x: rnd(500 + band * 40 + i, 1) * 96, y: rnd(500 + band * 40 + i, 2) * 100,
            node: <span className="font-label" style={{ display: 'block', fontSize: 10 + 7 * rnd(500 + band * 40 + i, 3), color: `rgba(204,204,204,${0.22 + 0.2 * rnd(i, 4)})`, animation: `sqtwinkle ${sec(2 + 3 * rnd(i, 5))} ease-in-out ${sec(-rnd(i, 6) * 5)} infinite alternate` }}>{glyphs[(i + band * 3) % glyphs.length]}</span>,
          }))} />
      ))}
      <Corners d={cornerThorns(100, 100)} size={size} fill="#292929" stroke="#d9d9d9" strokeOpacity={0.6} flash="rgba(255,255,255,.85)" strokeWidth={0.8} />
      <div className="sq-fill" style={halftone(0.09)} />
      <div className="sq-fill" style={{ backgroundImage: noise(), opacity: calm ? 0.1 : 0.14 }} />
      {!calm && (
        <>
          <div className="sq-occ" style={{ left: 0, right: 0, top: h * 0.32, height: 26, background: '#000', animationName: 'sqcopier', animationDuration: '25s', animationDelay: '9s', ['--dx' as string]: '-10px' }} />
          <div className="sq-occ" style={{ left: 0, right: 0, top: h * 0.36, height: 10, backgroundImage: noise(), backgroundColor: 'rgba(255,255,255,.25)', animationName: 'sqcopier', animationDuration: '25s', animationDelay: '9s', ['--dx' as string]: '14px' }} />
        </>
      )}
      <div className="sq-fill" style={{ background: vignette(0.7) }} />
    </>
  );
}

function Cute({ w, h, calm, slow }: { w: number; h: number; calm: boolean; slow: number }) {
  const n = counts('cute', calm).rising!;
  const faces = ['x_x', '>_<', 'XD', 'rawr', '<3', ':3', 'T_T'];
  const mask = 'linear-gradient(to bottom, transparent 0%, #000 70%)';
  const pink = '#ff4f9a', ink = '#1c1418';
  return (
    <>
      <Glow x="15%" y="-5%" r={Math.max(w, h) * 0.55} color="255,79,154" a={0.16} pulse />
      <div className="sq-fill" style={{ backgroundImage: 'radial-gradient(circle, rgba(255,79,154,.11) 1.3px, transparent 1.6px)', backgroundSize: '7px 7px' }} />
      {[0, 1].map((band) => (
        <Field key={band} up mask={mask} seconds={(h / (12 + 10 * band)) * slow}
          items={Array.from({ length: n }, (_, i) => {
            const face = (i + band) % 3 === 0;
            return {
              x: rnd(700 + band * 50 + i, 1) * 96, y: rnd(700 + band * 50 + i, 2) * 100,
              node: (
                <span style={{ display: 'block', animation: `sqsway ${sec(2.2 + rnd(i, 14) * 2)} ease-in-out ${sec(-rnd(i, 15) * 4)} infinite alternate` }}>
                  {face
                    ? <span className="font-label" style={{ fontSize: 13 + 5 * rnd(i, 20), color: i % 2 === 0 ? pink : ink, opacity: 0.35 }}>{faces[(i + band) % faces.length]}</span>
                    : <Sprite id={i % 4 === 1 ? 'stitchedHeart' : 'heart'} pixel={2 + (i % 3)} style={{ opacity: 0.75 }} />}
                </span>
              ),
            };
          })} />
      ))}
      {!calm && (
        <>
          <div className="sq-occ" style={{ left: 0, top: 0, animationName: 'sqfly25', animationDuration: '40s', animationDelay: '6s',
            ['--x0' as string]: `${-w * 0.1}px`, ['--y0' as string]: `${h * 0.3}px`, ['--x1' as string]: `${w * 0.25}px`, ['--y1' as string]: `${h * 0.22}px`, ['--x2' as string]: `${w * 0.5}px`, ['--y2' as string]: `${h * 0.3}px`,
            ['--x3' as string]: `${w * 0.75}px`, ['--y3' as string]: `${h * 0.2}px`, ['--x4' as string]: `${w * 1.12}px`, ['--y4' as string]: `${h * 0.26}px` }}>
            <div style={{ animation: 'sqflapy .22s ease-in-out infinite alternate', transformOrigin: 'center' }}><Sprite id="eyeHeart" pixel={4} /></div>
          </div>
          {[0, 1].map((k) => {
            const x = w * (0.3 + 0.4 * k) + 30 * rnd(k, 30), cycle = 34 + 9 * k, first = 14 + 11 * k;
            return (
              <div key={k}>
                <div className="sq-occ" style={{ left: x - 2, top: 0, width: 4, background: '#c4002f', animationName: 'sqtrail', animationDuration: sec(cycle), animationDelay: sec(first) }} />
                <div className="sq-occ" style={{ left: x - 7.5, top: 0, animationName: 'sqdrip', animationDuration: sec(cycle), animationDelay: sec(first), ['--fall1' as string]: `${h * 0.35}px`, ['--fall2' as string]: `${h * 0.7}px` }}><Sprite id="drop" pixel={3} /></div>
              </div>
            );
          })}
          <div className="sq-occ sq-fill" style={{ animationName: 'sqshort', animationDuration: '23s', animationDelay: '17s' }}>
            {[0, 1, 2, 3].map((b) => <div key={b} style={{ position: 'absolute', left: rnd(b, 40) * w, top: h * (0.3 + 0.4 * rnd(b, 41)), width: 40 + 120 * rnd(b, 42), height: 6 + 10 * rnd(b, 43), background: b % 2 === 0 ? 'rgba(255,79,154,.5)' : 'rgba(28,20,24,.5)' }} />)}
          </div>
        </>
      )}
    </>
  );
}

function Y2K({ w, h, calm, slow }: { w: number; h: number; calm: boolean; slow: number }) {
  const c = counts('y2k', calm);
  const navy = '#0b3a9e', pink = '#ff8ad8', lav = '#c9b8ff';
  return (
    <>
      <Glow x="86%" y="4%" r={Math.max(w, h) * 0.42} color="255,255,255" a={0.95} pulse />
      <Glow x="10%" y="100%" r={Math.max(w, h) * 0.5} color="201,184,255" a={0.28} />
      {Array.from({ length: c.clouds! }, (_, i) => {
        const cw = w * (0.28 + 0.2 * rnd(900 + i, 1)), ch = cw * 0.32;
        return (
          <div key={i} style={{ left: rnd(900 + i, 2) * w - cw / 2, top: h * (0.06 + 0.5 * rnd(900 + i, 3)) - ch / 2, width: cw, height: ch, animation: `sqcloud ${sec((60 + 40 * rnd(i, 5)) * slow)} ease-in-out ${sec(-rnd(i, 6) * 60)} infinite alternate`, willChange: 'transform' }}>
            {[0, 1, 2, 3].map((k) => {
              const rr = ch * (0.7 + 0.25 * rnd(i * 7 + k, 4));
              return <div key={k} style={{ position: 'absolute', left: cw * (0.2 + 0.2 * k) - rr, top: ch * (0.5 + 0.12 * (k % 2)) - rr, width: rr * 2, height: rr * 2, borderRadius: '50%', background: 'radial-gradient(circle, rgba(255,255,255,.75), rgba(255,255,255,.26) 55%, rgba(255,255,255,0))' }} />;
            })}
          </div>
        );
      })}
      {Array.from({ length: c.blobs! }, (_, i) => {
        const bw = 50 + 80 * rnd(950 + i, 1), rot = -0.25 + 0.5 * rnd(950 + i, 5);
        return (
          <div key={i} style={{ left: w * (0.08 + 0.84 * rnd(950 + i, 2)) - bw / 2, top: h * (0.12 + 0.75 * rnd(950 + i, 3)), width: bw, height: bw * 0.53, borderRadius: '50%', opacity: 0.55 + 0.3 * rnd(950 + i, 4), ['--rot' as string]: `${rot}rad`,
            background: 'linear-gradient(180deg,#f4f8ff 0%,#8fb4ea 38%,#1f3f8a 52%,#c9d6ea 62%,#6f86ad 100%)', animation: `sqbob ${sec((5 + 4 * rnd(i, 6)) * slow)} ease-in-out ${sec(-rnd(i, 7) * 6)} infinite alternate`, willChange: 'transform' }}>
            <div style={{ position: 'absolute', left: '19%', top: '6%', width: '34%', height: '16%', borderRadius: '50%', background: 'rgba(255,255,255,.85)' }} />
          </div>
        );
      })}
      {Array.from({ length: c.sparkles! }, (_, i) => {
        const sz = 8 + 16 * rnd(1000 + i, 1), col = [navy, '#fff', pink, navy][i % 4], dur = sec(1.4 + 2.2 * rnd(i, 4));
        return (
          <svg key={i} width={sz} height={sz * 1.2} viewBox={`0 0 ${sz} ${sz * 1.2}`} aria-hidden style={{ left: rnd(1000 + i, 2) * w, top: rnd(1000 + i, 3) * h, animation: `sqtwinkle2 ${dur} ease-in-out ${sec(-rnd(i, 5) * 3)} infinite alternate`, opacity: 0.85 }}>
            <path d={sparkle(sz, sz * 1.2)} fill={col} />
          </svg>
        );
      })}
      {c.butterfly && (
        <div className="sq-occ" style={{ left: 0, top: 0, animationName: 'sqfly30', animationDuration: '40s', animationDelay: '8s',
          ['--x0' as string]: `${-w * 0.05}px`, ['--y0' as string]: `${h * 0.62}px`, ['--x1' as string]: `${w * 0.2}px`, ['--y1' as string]: `${h * 0.45}px`, ['--x2' as string]: `${w * 0.42}px`, ['--y2' as string]: `${h * 0.55}px`,
          ['--x3' as string]: `${w * 0.66}px`, ['--y3' as string]: `${h * 0.32}px`, ['--x4' as string]: `${w * 1.08}px`, ['--y4' as string]: `${h * 0.4}px` }}>
          <svg width="34" height="30" viewBox="0 0 34 30" aria-hidden style={{ animation: 'sqflap .18s ease-in-out infinite alternate' }}><path d={butterfly(34, 30)} fill={lav} stroke={navy} strokeWidth="1.2" /></svg>
        </div>
      )}
      <div className="sq-fill" style={{ backgroundImage: noise(), opacity: 0.06 }} />
    </>
  );
}

function Glitch({ w, h, calm, slow }: { w: number; h: number; calm: boolean; slow: number }) {
  const size = Math.min(240, Math.min(w, h) * 0.3);
  const green = '#39ff6a', violet = '#b026ff';
  return (
    <>
      <Glow x="50%" y="105%" r={Math.max(w, h) * 0.6} color="176,38,255" a={0.42} pulse />
      <div className="sq-fill" style={{ animation: `sqbreathe ${sec(6 * slow)} ease-in-out infinite alternate` }}><Glow x="5%" y="5%" r={Math.max(w, h) * 0.35} color="57,255,106" a={0.1} /></div>
      <Corners d={tribalCorner(100, 100)} size={size} fill="#12061a" stroke={green} strokeOpacity={0.7} flash="rgba(57,255,106,.75)" strokeWidth={1.2} />
      <div className="sq-fill" style={{ ...halftone(0.07), opacity: 0.8 }} />
      {!calm && (
        <>
          {[0, 1, 2, 3, 4].map((k) => (
            <div key={k} className="sq-occ" style={{ left: w * 0.3, top: h * (0.2 + 0.6 * rnd(1100 + k, 3)), width: w * (0.4 + 0.6 * rnd(1100 + k, 1)), height: 3 + 14 * rnd(1100 + k, 2),
              background: k % 2 === 0 ? 'rgba(57,255,106,.55)' : 'rgba(176,38,255,.55)', animationName: 'sqblink2', animationDuration: '20s', animationDelay: sec(6 + 0.04 * k), ['--dx' as string]: `${(k - 2) * 24}px` }} />
          ))}
          <div className="sq-occ" style={{ left: w * 0.7 - 110, top: h * 0.3 - 48, width: 220, height: 96, background: 'rgba(10,4,16,.9)', border: `1px solid ${green}`, boxShadow: `0 0 14px ${violet}`, animationName: 'sqerror', animationDuration: '47s', animationDelay: '21s' }}>
            <div className="font-label" style={{ height: 18, background: green, color: '#000', fontSize: 11, padding: '2px 6px' }}>error.exe</div>
            <div className="font-label" style={{ color: green, fontSize: 12, padding: '14px 12px' }}>!! signal lost</div>
          </div>
        </>
      )}
      <div className="sq-fill" style={{ background: vignette(0.6) }} />
    </>
  );
}

/** The glow in the cover's colour. Another colour comes in over the old one, which leaves meanwhile: only opacities move. */
function TintedGlow({ tint, moves }: { tint: Tint; moves: boolean }) {
  const [was, setWas] = useState<{ n: number; now: Tint; old: string | null }>({ n: 0, now: tint, old: null });
  const own = '180,76,240', ball = (c: string): CSSProperties => ({ position: 'absolute', inset: 0, borderRadius: '50%', background: glowBall(c) });
  let s = was;
  if (was.now !== tint) { s = { n: was.n + 1, now: tint, old: moves && tint.seconds > 0 ? was.now.color ?? own : null }; setWas(s); }
  const time = { animationDuration: sec(tint.seconds) };
  return (
    <div className="sq-glow" style={{ position: 'absolute', inset: 0 }}>
      {s.old && <div key={`old ${s.n}`} className="sq-tint-out" style={{ ...ball(s.old), ...time }} onAnimationEnd={() => setWas((x) => (x.n === s.n ? { ...x, old: null } : x))} />}
      <div key={`new ${s.n}`} className={s.old ? 'sq-tint-in' : undefined} style={{ ...ball(tint.color ?? own), ...(s.old ? time : {}) }} />
    </div>
  );
}
const glowBall = (c: string) => `radial-gradient(circle, rgba(${c},0.14), rgba(${c},0.05) 55%, rgba(${c},0))`;

function Classic({ w, h, slow, tint, moves }: { w: number; h: number; slow: number; tint: Tint; moves: boolean }) {
  return (
    <>
      {[null, '109,40,217', '219,39,119'].map((c, i) => (
        <div key={i} style={{ left: w * (0.2 + 0.3 * i) - Math.max(w, h) * 0.35, top: h * (0.25 + 0.2 * (i % 2)) - Math.max(w, h) * 0.35, width: Math.max(w, h) * 0.7, height: Math.max(w, h) * 0.7, borderRadius: '50%',
          background: c ? glowBall(c) : undefined, animation: `sqcloud ${sec(40 * slow)} ease-in-out ${sec(-i * 13)} infinite alternate`, willChange: 'transform' }}>{!c && <TintedGlow tint={tint} moves={moves} />}</div>
      ))}
    </>
  );
}

const OWN: Tint = { color: null, seconds: 0 };
/** The background of every page. `tint` is the playing cover's colour (Classic only). */
export function LiveBackdrop({ tint = OWN }: { tint?: Tint }) {
  const { preset, effects } = useDesign();
  const reduce = useReduceMotion(), hidden = useHidden();
  const mode: Motion = motionMode(effects, reduce, hidden);
  const ref = useRef<HTMLDivElement>(null);
  const [size, setSize] = useState({ w: 1000, h: 700 });
  useEffect(() => {
    const el = ref.current;
    if (!el || typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(([e]) => {
      const w = Math.round(e.contentRect.width), h = Math.round(e.contentRect.height);
      // rebuild when the size really changes, not on every pixel of a live resize
      setSize((s) => (Math.abs(s.w - w) > 40 || Math.abs(s.h - h) > 40 ? { w, h } : s));
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  const calm = effects === 'calm', slow = slowFactor(calm);
  const layers = useMemo(() => {
    const p = { w: size.w, h: size.h, calm, slow };
    const by: Record<PresetId, ReactNode> = { gothic: <Gothic {...p} />, cute: <Cute {...p} />, y2k: <Y2K {...p} />, glitch: <Glitch {...p} />, ribs: null, classic: <Classic {...p} tint={tint} moves={mode === 'run'} />, black: null, white: null, gray: null };
    return by[preset];
  }, [preset, size.w, size.h, calm, slow, tint, mode]);
  return <div ref={ref} className="sq-live" data-motion={mode} aria-hidden>{layers}</div>;
}

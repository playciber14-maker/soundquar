// Small maths kit for the X-ray atlas (from the mockup's lib/kit.mjs).
export const rng=seed=>()=>{seed|=0;seed=seed+0x6D2B79F5|0;let t=Math.imul(seed^seed>>>15,1|seed);t=t+Math.imul(t^t>>>7,61|t)^t;return((t^t>>>14)>>>0)/4294967296};
export const lerp=(a,b,t)=>a+(b-a)*t;export const clamp=(v,a=0,b=1)=>Math.max(a,Math.min(b,v));
export const smooth=(a,b,x)=>{const t=clamp((x-a)/(b-a));return t*t*(3-2*t)};
export function noise2(seed){const g=new Map();const rnd=(i,j)=>{const k=i+','+j;if(!g.has(k)){const r=rng((i*73856093)^(j*19349663)^(seed*83492791));r();g.set(k,r())}return g.get(k)};
 return(x,y)=>{const i=Math.floor(x),j=Math.floor(y);const u=x-i,v=y-j;const s=u*u*(3-2*u),t=v*v*(3-2*v);return lerp(lerp(rnd(i,j),rnd(i+1,j),s),lerp(rnd(i,j+1),rnd(i+1,j+1),s),t)*2-1}}
/* ---------- content ---------- */

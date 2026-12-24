// The shaders of the light table (Mac: Design/XRay/XRayShaders.swift). A real X-ray adds up what the ray crosses, and so do
// these: bones are drawn additively into a density picture (red = bone, green = heart, alpha = flesh, which takes the
// maximum), and the film pass turns density into the blue tone curve.

const NOISE = `
float h12(vec2 p){ vec3 q = fract(vec3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
float vn(vec2 p){ vec2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
  return mix(mix(h12(i), h12(i + vec2(1,0)), f.x), mix(h12(i + vec2(0,1)), h12(i + vec2(1,1)), f.x), f.y) * 2. - 1.; }
uniform sampler2D uRamp;
vec3 ramp(float v, float r){ return texture(uRamp, vec2(clamp(v, 0., 1.) * (255. / 256.) + .5 / 256., (r + .5) / 4.)).rgb; }`;

// ---- bones into the density picture, all of one picture in one call ----
export const PART_V = `
layout(location=0) in vec2 a; layout(location=1) in vec4 iRect; layout(location=2) in vec4 iAff; layout(location=3) in vec4 iPlace; layout(location=4) in vec4 iPiv;
uniform vec2 uFb, uAt, uDS, uShift; uniform float uZoom; out vec2 v; flat out vec3 k;
void main(){ vec2 q = iPlace.zw + a * iRect.zw / 2. - iPiv.xy;
  vec2 p = (vec2(iAff.x * q.x + iAff.y * q.y, iAff.z * q.x + iAff.w * q.y) + iPlace.xy) * uZoom + uShift;
  v = (iRect.xy + a * iRect.zw) / uAt; k = vec3(uDS.x * iPiv.z, iPiv.w, uDS.y); gl_Position = vec4(p / uFb * 2. - 1., 0, 1); }`;
export const PART_F = `
in vec2 v; flat in vec3 k; uniform sampler2D uA; out vec4 o;
void main(){ vec2 t = texture(uA, v).rg; t *= t; float b = t.r * k.x; o = vec4(b, b * k.y, 0, t.g * k.z); }`;

// ---- a sheet of film, a record, the spine: quads on the table, multiplied onto the light ----
export const QUAD_V = `
layout(location=0) in vec2 a; uniform vec2 uSize, uPos, uPivot, uStage; uniform float uRot, uScale; out vec2 v;
void main(){ v = a * uSize; vec2 q = (v - uPivot) * uScale; float c = cos(uRot), s = sin(uRot); vec2 p = uPos + vec2(c * q.x - s * q.y, s * q.x + c * q.y);
  gl_Position = vec4(p.x / uStage.x * 2. - 1., 1. - p.y / uStage.y * 2., 0, 1); }`;
export const FILM_F = `
in vec2 v; uniform sampler2D uF; uniform vec2 uSize; uniform float uGain, uGrain, uSeed, uHot, uHeart, uMode, uAA, uSpin; uniform float uGroove[96]; out vec4 o;${NOISE}
void main(){ vec4 t = texture(uF, v / uSize); float d = t.r + t.a; float k = 1. + uHot * .16;
  float x = .02 + 1. - exp(-uGain * k * d); x += vn(v / 22.) * .018 + (h12(floor(v * 2.) + uSeed) - .5) * uGrain / 254.; vec3 c = ramp(x, 0.);
  if (uHeart > 0.) { float h = smoothstep(.0, 2.1, t.g) * min(uHeart, 1.); c = mix(c, ramp(x * (1. + uHeart * .16) + .05 * uHeart, 1.), h); }
  float m;
  if (uMode < .5) { vec2 q = max(max(7. - v, v - (uSize - 7.)), 0.); m = max(q.x, q.y) <= 0. ? 1. : 1. - smoothstep(7. - uAA, 7. + uAA, length(q)); }
  else { vec2 q = v - uSize * .5; float r = length(q);
    if (uMode < 1.5) { float a = atan(q.y, q.x), s = 3.14159265 / 14.; float f = cos(s * .5) / cos(mod(a, s) - s * .5); float R = (uSize.x * .5 - 1.) * mix(f, 1., .45);
      m = (1. - smoothstep(R - uAA, R + uAA, r)) * smoothstep(6. - uAA, 6. + uAA, r);
      float g = (232. - r) / 1.7, i = floor(g + .5);
      if (i >= 0. && i < 96.) { float w = 1. - smoothstep(.45 - uAA * .5, .45 + uAA * .8, abs(g - i) * 1.7); float sh = pow(abs(cos(a + .62 + uSpin)), 26.);
        c = mix(c, vec3(.894, .957, .973), w * uGroove[int(i)] * (1. + 1.7 * sh)); } }
    else { float e = uSize.x * .5 - .5; m = (1. - smoothstep(e - uAA, e + uAA, r)) * smoothstep(uSize.x * .025 - uAA, uSize.x * .025 + uAA, r); } }
  o = vec4(mix(vec3(1), c, m), 1); }`;

// every vertebra has two texels: A = (height, lit, dy, tilt), B = (flash, lamp row, hover, brightness)
export const SPINE_F = `
in vec2 v; uniform highp sampler2D uV; uniform vec2 uSize; uniform float uN, uGain, uGrain, uAA, uRad; out vec4 o;${NOISE}
void main(){ float h = uSize.y, pw = uSize.x / uN; int i = int(clamp(floor(v.x / pw), 0., uN - 1.));
  vec4 A = texelFetch(uV, ivec2(i * 2, 0), 0), B = texelFetch(uV, ivec2(i * 2 + 1, 0), 0); float a = A.x, hh = h * (.1 + .36 * a);
  float y = v.y - A.z, x = v.x - A.w * (y - h * .5), u = (x - (float(i) + .5) * pw) / (pw * .4), w = (y - h * .5) / hh; float waist = 1. - .2 * (1. - w * w), e = abs(u) / waist, d = 0.;
  if (abs(w) < 1. && e < 1.) { float cap = 1. - pow(abs(w), 14.), sd = 1. - pow(e, 9.);
    d = (5. + 5.5 * pow(e, 5.) + 5. * pow(abs(w), 7.)) * min(cap * 1.3, 1.) * min(sd * 1.4, 1.);
    float er = length(vec2(u / .42, (abs(w) - .44) / .2)); if (er < 1.35) d += er > .7 ? 3.6 * (1. - abs(er - 1.02) / .34) : -1.8;
    d += 3. * exp(-(u * u * 7. + w * w * 26.)); }
  float top = (abs(y - h * .5) - hh) / (h * (.05 + .1 * a));
  if (top >= 0. && top < 1. && a > .06) { float s = abs(u + .25) / (.42 * (1. - top * .5)); if (s < 1.) d += 5.2 * (1. - s * s) * (1. - top * .6); }
  float cord = (v.y - h * .5) / (h * .44); cord *= cord; d += .55 * exp(-cord * cord * cord);
  float z = .02 + 1. - exp(-uGain * max(d, 0.)); z += vn(v / 22.) * .018 + (h12(floor(v * 2.)) - .5) * uGrain / 254.;
  vec3 c = ramp(z * (1. + B.z * .22), 0.); c = mix(c, ramp(z * B.w * (1. + B.x * .2 + B.z * .14), B.y + 1.), A.y);
  // the lamp that has just come on spills a little light on its neighbours
  for (int k = -1; k <= 1; k++) { int j = i + k; if (j < 0 || j >= int(uN)) continue; vec4 b = texelFetch(uV, ivec2(j * 2 + 1, 0), 0); if (b.x < .004) continue;
    vec2 g = (v - vec2((float(j) + .5) * pw, h * .5)) / vec2(pw * .95, h * .34); c += ramp(.62, b.y + 1.) * b.x * .26 * exp(-dot(g, g)); }
  vec2 q = max(max(uRad - v, v - (uSize - uRad)), 0.); float m = max(q.x, q.y) <= 0. ? 1. : 1. - smoothstep(uRad - uAA, uRad + uAA, length(q));
  o = vec4(mix(vec3(1), c, m), 1); }`;

// ---- the garland: a cord and lamps ----
export const LINE_V = `layout(location=0) in vec2 a; uniform vec2 uStage; void main(){ gl_Position = vec4(a.x / uStage.x * 2. - 1., 1. - a.y / uStage.y * 2., 0, 1); }`;
export const LINE_F = `out vec4 o; void main(){ o = vec4(.027, .07, .125, 1); }`;
export const BULB_V = `
layout(location=0) in vec2 a; layout(location=1) in vec4 iC; layout(location=2) in vec2 iPos; uniform vec2 uStage; uniform float uS; out vec2 v; flat out vec4 c;
void main(){ v = (a - .5) * 64.; vec2 p = iPos + v * uS; c = iC; gl_Position = vec4(p.x / uStage.x * 2. - 1., 1. - p.y / uStage.y * 2., 0, 1); }`;
export const BULB_F = `
in vec2 v; flat in vec4 c; uniform float uAA; out vec4 o;
float el(vec2 p, vec2 r){ return (length(p / r) - 1.) * min(r.x, r.y); }
void main(){ float r = length(v - vec2(0, 1.5)), g = max(0., 1. - r / 28.);
  vec4 q = vec4(c.rgb * (.72 * g * g * g + .42 * exp(-r * r / 60.)) * c.a * 1.15, 0);
  float cap = max(abs(v.x) - 2.2, abs(v.y + 4.6) - 2.), body = el(v - vec2(0, 1.5), vec2(3.9, 5.2));
  vec3 glass = mix(c.rgb * .3 + vec3(.03, .05, .07), c.rgb, clamp(c.a * 1.15, 0., 1.)); vec2 f = (v - vec2(0, 2.2)) / vec2(1.9, 2.8);
  glass += vec3(1., .86, .66) * exp(-dot(f, f)) * c.a * c.a * .75;
  float m = 1. - smoothstep(-uAA, uAA, body); q = q * (1. - m) + vec4(glass * m, m);
  float hl = 1. - smoothstep(-uAA, uAA, el(v - vec2(-1.1, -.2), vec2(1.1, 1.8))); q.rgb += vec3(.55) * hl * m * .8;
  float k = 1. - smoothstep(-uAA, uAA, cap); o = q * (1. - k) + vec4(vec3(.027, .07, .125) * k, k); }`;

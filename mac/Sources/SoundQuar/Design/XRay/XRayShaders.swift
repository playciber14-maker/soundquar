/// The shaders of the light table (ported from the approved mockup). A real X-ray adds up what the ray crosses, and so do these:
/// bones are drawn additively into a density picture (red = bone, green = heart, alpha = flesh, which takes the maximum),
/// and the film pass turns density into the blue tone curve. Compiled when the app runs: there is no offline compiler here.
enum XRayShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    static float h12(float2 p){ float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    static float vn(float2 p){ float2 i = floor(p), f = fract(p); f = f * f * (3. - 2. * f);
      return mix(mix(h12(i), h12(i + float2(1,0)), f.x), mix(h12(i + float2(0,1)), h12(i + float2(1,1)), f.x), f.y) * 2. - 1.; }
    static float3 ramp(texture2d<float> R, float v, float r){ constexpr sampler s(filter::linear, address::clamp_to_edge);
      return R.sample(s, float2(clamp(v, 0., 1.) * (255. / 256.) + .5 / 256., (r + .5) / 4.)).rgb; }
    static float sq(float x){ return x * x; }

    // ---- bones into the density picture ----
    struct Part { float4 rect, aff; float2 t, off, piv, k; };
    struct PartG { float2 fb, atlas, ds, shift; float zoom, pad; };
    struct PV { float4 pos [[position]]; float2 v; float b, h, s; };
    vertex PV partV(uint vid [[vertex_id]], uint iid [[instance_id]], constant Part *P [[buffer(0)]], constant PartG &g [[buffer(1)]]){
      constant Part &u = P[iid]; float2 a = float2(vid & 1, vid >> 1);
      float2 q = u.off + a * u.rect.zw / 2. - u.piv;
      float2 p = (float2(u.aff.x * q.x + u.aff.y * q.y, u.aff.z * q.x + u.aff.w * q.y) + u.t) * g.zoom + g.shift;
      PV o; o.v = (u.rect.xy + a * u.rect.zw) / g.atlas; o.pos = float4(p.x / g.fb.x * 2. - 1., 1. - p.y / g.fb.y * 2., 0, 1);
      o.b = g.ds.x * u.k.x; o.h = u.k.y; o.s = g.ds.y; return o; }
    fragment float4 partF(PV i [[stage_in]], texture2d<float> A [[texture(0)]]){
      constexpr sampler s(filter::linear, address::clamp_to_edge); float2 t = A.sample(s, i.v).rg; t *= t; float b = t.r * i.b;
      return float4(b, b * i.h, 0, t.g * i.s); }

    // ---- a sheet of film, a record, the spine: quads on the table, multiplied onto the light ----
    struct Quad { float2 size, pos, pivot, stage; float rot, scale; };
    struct QV { float4 pos [[position]]; float2 v; };
    static QV place(uint vid, constant Quad &u){ QV o; o.v = float2(vid & 1, vid >> 1) * u.size; float2 q = (o.v - u.pivot) * u.scale;
      float c = cos(u.rot), s = sin(u.rot); float2 p = u.pos + float2(c * q.x - s * q.y, s * q.x + c * q.y);
      o.pos = float4(p.x / u.stage.x * 2. - 1., 1. - p.y / u.stage.y * 2., 0, 1); return o; }
    vertex QV quadV(uint vid [[vertex_id]], constant Quad &u [[buffer(0)]]){ return place(vid, u); }

    struct Film { float gain, grain, seed, hot, heart, mode, aa, spin; };
    fragment float4 filmF(QV i [[stage_in]], constant Quad &q0 [[buffer(0)]], constant Film &u [[buffer(1)]], constant float *groove [[buffer(2)]],
                          texture2d<float> F [[texture(0)]], texture2d<float> R [[texture(1)]]){
      constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
      float2 v = i.v, size = q0.size; float4 t = F.sample(s, v / size); float d = t.r + t.a; float k = 1. + u.hot * .16;
      float x = .02 + 1. - exp(-u.gain * k * d); x += vn(v / 22.) * .018 + (h12(floor(v * 2.) + u.seed) - .5) * u.grain / 254.;
      float3 c = ramp(R, x, 0.);
      if (u.heart > 0.) { float h = smoothstep(.0, 2.1, t.g) * min(u.heart, 1.); c = mix(c, ramp(R, x * (1. + u.heart * .16) + .05 * u.heart, 1.), h); }
      float m;
      if (u.mode < .5) { float2 q = max(max(7. - v, v - (size - 7.)), 0.); m = max(q.x, q.y) <= 0. ? 1. : 1. - smoothstep(7. - u.aa, 7. + u.aa, length(q)); }
      else { float2 q = v - size * .5; float r = length(q);
        if (u.mode < 1.5) {
          float a = atan2(q.y, q.x), st = 3.14159265 / 14.; float am = a - st * floor(a / st); float f = cos(st * .5) / cos(am - st * .5);
          float Rr = (size.x * .5 - 1.) * mix(f, 1., .45);
          m = (1. - smoothstep(Rr - u.aa, Rr + u.aa, r)) * smoothstep(6. - u.aa, 6. + u.aa, r);
          float g = (232. - r) / 1.7, gi = floor(g + .5);
          if (gi >= 0. && gi < 96.) { float w = 1. - smoothstep(.45 - u.aa * .5, .45 + u.aa * .8, abs(g - gi) * 1.7); float sh = pow(abs(cos(a + .62 + u.spin)), 26.);
            c = mix(c, float3(.894, .957, .973), w * groove[int(gi)] * (1. + 1.7 * sh)); }
        } else { float e = size.x * .5 - .5; m = (1. - smoothstep(e - u.aa, e + u.aa, r)) * smoothstep(size.x * .025 - u.aa, size.x * .025 + u.aa, r); } }
      return float4(mix(float3(1), c, m), 1); }

    // every vertebra: a = (height, lit, dy, tilt), b = (flash, lamp row, hover, run)
    struct Spine { float n, gain, grain, aa, rad; };
    fragment float4 spineF(QV i [[stage_in]], constant Quad &q0 [[buffer(0)]], constant Spine &u [[buffer(1)]], constant float4 *V [[buffer(2)]],
                           texture2d<float> R [[texture(1)]]){
      float2 v = i.v, size = q0.size; float h = size.y, pw = size.x / u.n; int j0 = int(clamp(floor(v.x / pw), 0., u.n - 1.));
      float4 A = V[j0 * 2], B = V[j0 * 2 + 1]; float a = A.x, hh = h * (.1 + .36 * a); float y = v.y - A.z, x = v.x - A.w * (y - h * .5);
      float uu = (x - (float(j0) + .5) * pw) / (pw * .4), w = (y - h * .5) / hh; float waist = 1. - .2 * (1. - w * w); float e = abs(uu) / waist; float d = 0.;
      if (abs(w) < 1. && e < 1.) { float cap = 1. - pow(abs(w), 14.), sd = 1. - pow(e, 9.);
        d = (5. + 5.5 * pow(e, 5.) + 5. * pow(abs(w), 7.)) * min(cap * 1.3, 1.) * min(sd * 1.4, 1.);
        float er = length(float2(uu / .42, (abs(w) - .44) / .2)); if (er < 1.35) d += er > .7 ? 3.6 * (1. - abs(er - 1.02) / .34) : -1.8;
        d += 3. * exp(-(uu * uu * 7. + w * w * 26.)); }
      float top = (abs(y - h * .5) - hh) / (h * (.05 + .1 * a));
      if (top >= 0. && top < 1. && a > .06) { float s = abs(uu + .25) / (.42 * (1. - top * .5)); if (s < 1.) d += 5.2 * (1. - s * s) * (1. - top * .6); }
      float cord = sq((v.y - h * .5) / (h * .44)); d += .55 * exp(-cord * cord * cord);
      float z = .02 + 1. - exp(-u.gain * max(d, 0.)); z += vn(v / 22.) * .018 + (h12(floor(v * 2.)) - .5) * u.grain / 254.;
      float3 c = ramp(R, z * (1. + B.z * .22), 0.); c = mix(c, ramp(R, z * B.w * (1. + B.x * .2 + B.z * .14), B.y + 1.), A.y);
      // the lamp that has just come on spills a little light on its neighbours
      for (int k = -1; k <= 1; k++) { int j = j0 + k; if (j < 0 || j >= int(u.n)) continue; float4 b = V[j * 2 + 1]; if (b.x < .004) continue;
        float2 g = (v - float2((float(j) + .5) * pw, h * .5)) / float2(pw * .95, h * .34); c += ramp(R, .62, b.y + 1.) * b.x * .26 * exp(-dot(g, g)); }
      float2 q = max(max(u.rad - v, v - (size - u.rad)), 0.); float m = max(q.x, q.y) <= 0. ? 1. : 1. - smoothstep(u.rad - u.aa, u.rad + u.aa, length(q));
      return float4(mix(float3(1), c, m), 1); }

    // ---- the garland: a cord and lamps ----
    vertex float4 lineV(uint vid [[vertex_id]], constant float2 *P [[buffer(0)]], constant float2 &stage [[buffer(1)]]){
      return float4(P[vid].x / stage.x * 2. - 1., 1. - P[vid].y / stage.y * 2., 0, 1); }
    fragment float4 lineF(){ return float4(.027, .07, .125, 1); }

    struct Bulb { float4 c; float2 pos, pad; };
    struct BulbG { float2 stage; float size, aa; };
    struct BV { float4 pos [[position]]; float2 v; float3 c; float b; float aa; };
    vertex BV bulbV(uint vid [[vertex_id]], uint iid [[instance_id]], constant Bulb *P [[buffer(0)]], constant BulbG &g [[buffer(1)]]){
      BV o; o.v = (float2(vid & 1, vid >> 1) - .5) * 64.; float2 p = P[iid].pos + o.v * g.size;
      o.pos = float4(p.x / g.stage.x * 2. - 1., 1. - p.y / g.stage.y * 2., 0, 1); o.c = P[iid].c.rgb; o.b = P[iid].c.a; o.aa = g.aa; return o; }
    static float el(float2 p, float2 r){ return (length(p / r) - 1.) * min(r.x, r.y); }
    fragment float4 bulbF(BV i [[stage_in]]){
      float2 v = i.v; float r = length(v - float2(0, 1.5)); float g = max(0., 1. - r / 28.);
      float3 add = i.c * (.72 * g * g * g + .42 * exp(-r * r / 60.)) * i.b * 1.15; float4 c = float4(add, 0);
      float cap = max(abs(v.x) - 2.2, abs(v.y + 4.6) - 2.); float body = el(v - float2(0, 1.5), float2(3.9, 5.2));
      float3 glass = mix(i.c * .3 + float3(.03, .05, .07), i.c, clamp(i.b * 1.15, 0., 1.)); float2 f = (v - float2(0, 2.2)) / float2(1.9, 2.8);
      glass += float3(1., .86, .66) * exp(-dot(f, f)) * i.b * i.b * .75;
      float m = 1. - smoothstep(-i.aa, i.aa, body); c = c * (1. - m) + float4(glass * m, m);
      float hl = 1. - smoothstep(-i.aa, i.aa, el(v - float2(-1.1, -.2), float2(1.1, 1.8))); c.rgb += float3(.55) * hl * m * .8;
      float k = 1. - smoothstep(-i.aa, i.aa, cap); return c * (1. - k) + float4(float3(.027, .07, .125) * k, k); }
    """
}

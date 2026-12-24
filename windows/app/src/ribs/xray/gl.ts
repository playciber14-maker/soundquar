// Draws the light table with WebGL 2 (Mac: XRayEngine.swift, XRayRenderer.swift). One drawing surface for the whole window:
// every view is drawn into its corner and copied to the view's own canvas.
import meta from './parts.json';
import { AMBER, FILM, GREEN, RED, toneTable } from '../film';
import type { XRayModel } from './model';
import { PART_FLOATS, SCENE, SCENES, rad, recordPose, scenePose, type Atlas, type Pose, type Scene } from './pose';
import { LAMPS, type Painter, type Stage } from './painter';
import * as S from './shaders';

type GL = WebGL2RenderingContext;
interface Program { p: WebGLProgram; u: Record<string, WebGLUniformLocation | null> }
interface Density { t: WebGLTexture; f: WebGLFramebuffer; w: number; h: number; mip: boolean }

const atlas: Atlas = meta.parts;

/** A graphics card, not a processor pretending to be one: that draws this table at a few frames a second. */
export function isSoftware(gl: GL): boolean {
  const info = gl.getExtension('WEBGL_debug_renderer_info');
  const name = String(info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER));
  return /swiftshader|llvmpipe|softpipe|basic render|software|warp/i.test(name);
}

function program(gl: GL, vert: string, frag: string): Program {
  const p = gl.createProgram()!;
  for (const [type, src] of [[gl.VERTEX_SHADER, vert], [gl.FRAGMENT_SHADER, frag]] as const) {
    const h = gl.createShader(type)!;
    gl.shaderSource(h, `#version 300 es\nprecision highp float;\n${src}`); gl.compileShader(h);
    if (!gl.getShaderParameter(h, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(h) ?? 'shader');
    gl.attachShader(p, h);
  }
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(p) ?? 'program');
  const u: Program['u'] = {};
  for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) { const n = gl.getActiveUniform(p, i)!.name.replace('[0]', ''); u[n] = gl.getUniformLocation(p, n); }
  return { p, u };
}

export class GLPainter implements Painter {
  readonly alive = true;
  private readonly part; private readonly film; private readonly spine; private readonly line; private readonly bulb;
  private readonly vPart: WebGLVertexArrayObject; private readonly vQuad: WebGLVertexArrayObject; private readonly vLine: WebGLVertexArrayObject; private readonly vBulb: WebGLVertexArrayObject;
  private readonly bPart: WebGLBuffer; private readonly bLine: WebGLBuffer; private readonly bBulb: WebGLBuffer;
  private readonly atlasT: WebGLTexture; private readonly rampT: WebGLTexture; private readonly spineT: WebGLTexture;
  private readonly own = new WeakMap<XRayModel, { disc?: Density; sheets: Partial<Record<Scene, Density>> }>();
  private readonly spineData = new Float32Array(120 * 8);

  private constructor(private readonly gl: GL, private readonly surface: HTMLCanvasElement, picture: TexImageSource) {
    gl.getExtension('OES_texture_float_linear');
    this.part = program(gl, S.PART_V, S.PART_F); this.film = program(gl, S.QUAD_V, S.FILM_F); this.spine = program(gl, S.QUAD_V, S.SPINE_F);
    this.line = program(gl, S.LINE_V, S.LINE_F); this.bulb = program(gl, S.BULB_V, S.BULB_F);
    const corner = gl.createBuffer()!;
    gl.bindBuffer(gl.ARRAY_BUFFER, corner); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([0, 0, 1, 0, 0, 1, 1, 1]), gl.STATIC_DRAW);
    const array = (own?: { b: WebGLBuffer; stride: number; at: [loc: number, size: number, offset: number][] }) => {
      const v = gl.createVertexArray()!;
      gl.bindVertexArray(v); gl.bindBuffer(gl.ARRAY_BUFFER, corner); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
      if (own) { gl.bindBuffer(gl.ARRAY_BUFFER, own.b); for (const [l, n, o] of own.at) { gl.enableVertexAttribArray(l); gl.vertexAttribPointer(l, n, gl.FLOAT, false, own.stride * 4, o * 4); gl.vertexAttribDivisor(l, 1); } }
      return v;
    };
    this.bPart = gl.createBuffer()!; this.bLine = gl.createBuffer()!; this.bBulb = gl.createBuffer()!;
    this.vQuad = array();
    this.vPart = array({ b: this.bPart, stride: PART_FLOATS, at: [[1, 4, 0], [2, 4, 4], [3, 4, 8], [4, 4, 12]] });
    this.vBulb = array({ b: this.bBulb, stride: 6, at: [[1, 4, 0], [2, 2, 4]] });
    this.vLine = gl.createVertexArray()!; gl.bindVertexArray(this.vLine); gl.bindBuffer(gl.ARRAY_BUFFER, this.bLine); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    // the atlas holds numbers, not colours: its bytes are read as they are
    gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    this.atlasT = this.texture(gl.LINEAR); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RG8, gl.RG, gl.UNSIGNED_BYTE, picture);
    this.rampT = this.texture(gl.LINEAR); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 256, 4, 0, gl.RGBA, gl.UNSIGNED_BYTE, toneTable([FILM, RED, AMBER, GREEN]));
    this.spineT = this.texture(gl.NEAREST); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA32F, 240, 1, 0, gl.RGBA, gl.FLOAT, null);
    const e = gl.getError();
    if (e !== gl.NO_ERROR && !gl.isContextLost()) throw new Error(`gl ${e}`);
  }

  /** Null when the computer cannot draw this well: no WebGL 2, no float pictures, or a processor instead of a graphics card. */
  static make(picture: TexImageSource, onLost: () => void): GLPainter | null {
    try {
      const surface = document.createElement('canvas');
      surface.width = surface.height = 16;
      const gl = surface.getContext('webgl2', { alpha: false, antialias: false, depth: false, stencil: false, powerPreference: 'low-power', failIfMajorPerformanceCaveat: true });
      if (!gl || isSoftware(gl) || (!gl.getExtension('EXT_color_buffer_float') && !gl.getExtension('EXT_color_buffer_half_float'))) return null;
      const p = new GLPainter(gl, surface, picture);
      surface.addEventListener('webglcontextlost', (e) => { e.preventDefault(); onLost(); }, { once: true });
      return p;
    } catch { return null; }
  }

  private texture(filter: number, min = filter): WebGLTexture {
    const gl = this.gl, t = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, t);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, min); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    return t;
  }
  /** A picture that densities are added up in (16-bit floats: a ray through several bones goes far above 1). */
  private density(w: number, h: number, mip = false): Density {
    const gl = this.gl, t = this.texture(gl.LINEAR, mip ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR);
    gl.texStorage2D(gl.TEXTURE_2D, mip ? 4 : 1, gl.RGBA16F, w * 2, h * 2);
    const f = gl.createFramebuffer()!;
    gl.bindFramebuffer(gl.FRAMEBUFFER, f); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
    return { t, f, w, h, mip };
  }
  private fill(d: Density, pose: Pose) {
    const { gl, part } = this, u = part.u;
    gl.bindFramebuffer(gl.FRAMEBUFFER, d.f); gl.viewport(0, 0, d.w * 2, d.h * 2); gl.disable(gl.SCISSOR_TEST);
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    gl.useProgram(part.p); gl.bindVertexArray(this.vPart);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.bPart); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(pose.data), gl.DYNAMIC_DRAW);
    gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, this.atlasT);
    gl.uniform1i(u.uA, 0); gl.uniform2f(u.uAt, meta.W, meta.H); gl.uniform2f(u.uDS, meta.D, meta.S); gl.uniform2f(u.uFb, d.w, d.h);
    gl.uniform1f(u.uZoom, pose.zoom); gl.uniform2f(u.uShift, pose.shift[0], pose.shift[1]);
    gl.enable(gl.BLEND); gl.blendEquationSeparate(gl.FUNC_ADD, gl.MAX); gl.blendFunc(gl.ONE, gl.ONE);
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, pose.data.length / PART_FLOATS);
    if (d.mip) { gl.bindTexture(gl.TEXTURE_2D, d.t); gl.generateMipmap(gl.TEXTURE_2D); }
  }

  /** The pictures of a view that is gone. */
  forget(m: XRayModel) {
    const o = this.own.get(m), gl = this.gl;
    if (!o) return;
    for (const d of [o.disc, ...Object.values(o.sheets)]) if (d) { gl.deleteTexture(d.t); gl.deleteFramebuffer(d.f); }
    this.own.delete(m);
  }

  paint(m: XRayModel, s: Stage, scale: number, groove: Float32Array, to: CanvasRenderingContext2D) {
    const gl = this.gl, W = to.canvas.width, H = to.canvas.height;
    if (gl.isContextLost() || W === 0 || H === 0) return;
    let own = this.own.get(m);
    if (!own) { own = { sheets: {} }; this.own.set(m, own); }
    if (s.record) { own.disc ??= this.density(480, 480, true); this.fill(own.disc, recordPose(atlas, m.ribs, m.toys, m.beat, m.newYear)); }
    if (s.films) for (const k of SCENES) {
      if (!m.films.some((f) => f.scene === k) || (!m.scenes[k].dirty && own.sheets[k])) continue;
      own.sheets[k] ??= this.density(SCENE[k].w, SCENE[k].h);
      this.fill(own.sheets[k]!, scenePose(k, atlas, Math.max(0, m.scenes[k].g), m.scenes[k].pend, m.newYear));
      m.scenes[k].dirty = false;
    }

    // the surface only grows: views of different sizes share it
    if (this.surface.width < W || this.surface.height < H) { this.surface.width = Math.max(this.surface.width, W); this.surface.height = Math.max(this.surface.height, H); }
    const top = this.surface.height - H;
    gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.viewport(0, top, W, H); gl.enable(gl.SCISSOR_TEST); gl.scissor(0, top, W, H);
    gl.clearColor((s.ground >> 16 & 255) / 255, (s.ground >> 8 & 255) / 255, (s.ground & 255) / 255, 1); gl.clear(gl.COLOR_BUFFER_BIT);
    const sw = s.w / s.unit, sh = s.h / s.unit, ox = s.ox / s.unit, oy = s.oy / s.unit, px = s.unit * scale, still = m.motion === 'still';
    gl.enable(gl.BLEND); gl.blendEquation(gl.FUNC_ADD); gl.blendFunc(gl.DST_COLOR, gl.ZERO);             // film on a light table: multiplied
    gl.bindVertexArray(this.vQuad);
    gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, this.rampT);
    const quad = (u: Program['u'], w: number, h: number, x: number, y: number, pivot = 0, rot = 0, k = 1) => {
      gl.uniform2f(u.uStage, sw, sh); gl.uniform2f(u.uSize, w, h); gl.uniform2f(u.uPos, x + ox, y + oy); gl.uniform2f(u.uPivot, pivot, 0); gl.uniform1f(u.uRot, rot); gl.uniform1f(u.uScale, k);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    };
    const film = (t: WebGLTexture, o: { gain: number; grain: number; seed?: number; hot?: number; heart?: number; mode: number; aa: number; spin?: number }) => {
      const u = this.film.u;
      gl.useProgram(this.film.p); gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, t); gl.uniform1i(u.uF, 0); gl.uniform1i(u.uRamp, 1);
      gl.uniform1f(u.uGain, o.gain); gl.uniform1f(u.uGrain, o.grain); gl.uniform1f(u.uSeed, o.seed ?? 0); gl.uniform1f(u.uHot, o.hot ?? 0); gl.uniform1f(u.uHeart, o.heart ?? 0);
      gl.uniform1f(u.uMode, o.mode); gl.uniform1f(u.uAA, o.aa); gl.uniform1f(u.uSpin, o.spin ?? 0); gl.uniform1fv(u.uGroove, groove);
      return u;
    };
    const small = s.record !== null && s.record.scale * px < 0.75;                                        // the mini player's record: no grooves, a smooth edge
    if (s.record && own.disc) {
      const u = film(own.disc.t, { gain: small ? 0.17 : 0.15, grain: small ? 4 : 7, heart: m.heart * (1 + m.beat * 0.95), mode: small ? 2 : 1, aa: 0.75 / (px * s.record.scale), spin: still ? 0 : Math.sin(m.spin) * 0.05 });
      quad(u, 480, 480, s.record.x, s.record.y, 0, 0, s.record.scale);
    }
    if (s.films) for (const f of m.films) {
      const z = SCENE[f.scene], t = own.sheets[f.scene];
      if (!t) continue;
      quad(film(t.t, { gain: z.gain(m.newYear), grain: 7, seed: m.scenes[f.scene].g >= 0 ? Math.floor(m.now * 14) % 97 : 0, hot: f.hot, mode: 0, aa: 0.75 / px }), z.w, z.h, f.x + z.w / 2, f.y - 12, z.w / 2, rad(z.tilt) + f.a * 0.06);
    }
    if (s.spine && m.spine.n > 0 && m.spine.n <= 120) {
      const u = this.spine.u, b = s.spine;
      m.spineData(this.spineData);
      gl.useProgram(this.spine.p); gl.activeTexture(gl.TEXTURE2); gl.bindTexture(gl.TEXTURE_2D, this.spineT);
      gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 240, 1, gl.RGBA, gl.FLOAT, this.spineData);
      gl.uniform1i(u.uV, 2); gl.uniform1i(u.uRamp, 1); gl.uniform1f(u.uN, m.spine.n); gl.uniform1f(u.uGain, b.gain); gl.uniform1f(u.uGrain, b.grain); gl.uniform1f(u.uAA, 0.75 / px); gl.uniform1f(u.uRad, b.radius);
      quad(u, b.w, b.h, b.x, b.y);
    }
    if (s.record && m.newYear) {
      const r = s.record, X = r.x + ox, Y = r.y + oy, wire = small ? 0.25 : 0.8;
      gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
      gl.useProgram(this.line.p); gl.uniform2f(this.line.u.uStage, sw, sh); gl.bindVertexArray(this.vLine); gl.bindBuffer(gl.ARRAY_BUFFER, this.bLine);
      for (const c of m.cord) {
        const v = new Float32Array(c.length * 4);
        c.forEach((q, i) => {
          const a = c[Math.max(0, i - 1)], b = c[Math.min(c.length - 1, i + 1)], l = Math.max(0.001, Math.hypot(b[0] - a[0], b[1] - a[1])), nx = (-(b[1] - a[1]) / l) * wire, ny = ((b[0] - a[0]) / l) * wire;
          v.set([X + q[0] * r.scale + nx, Y + q[1] * r.scale + ny, X + q[0] * r.scale - nx, Y + q[1] * r.scale - ny], i * 4);
        });
        gl.bufferData(gl.ARRAY_BUFFER, v, gl.DYNAMIC_DRAW); gl.drawArrays(gl.TRIANGLE_STRIP, 0, c.length * 2);
      }
      const size = small ? (0.3 * r.scale) / 0.2167 : r.scale, d = new Float32Array(m.lamps.length * 6);
      m.lamps.forEach((l, i) => d.set([...LAMPS[l.color], l.b, X + l.pos[0] * r.scale, Y + l.pos[1] * r.scale], i * 6));
      gl.useProgram(this.bulb.p); gl.bindVertexArray(this.vBulb); gl.bindBuffer(gl.ARRAY_BUFFER, this.bBulb); gl.bufferData(gl.ARRAY_BUFFER, d, gl.DYNAMIC_DRAW);
      gl.uniform2f(this.bulb.u.uStage, sw, sh); gl.uniform1f(this.bulb.u.uS, size); gl.uniform1f(this.bulb.u.uAA, 0.6 / (px * size));
      gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, m.lamps.length);
    }
    gl.disable(gl.SCISSOR_TEST);
    to.drawImage(this.surface, 0, 0, W, H, 0, 0, W, H);
  }
}

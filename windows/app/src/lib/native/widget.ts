// Some tracks SoundCloud hands out only encrypted (Mac: Playback/WidgetPage.swift and the last part of NativePlayer.swift).
// The own engine cannot play those, and SoundQuar does not touch the encryption: SoundCloud's own embedded player (the widget any
// website may put on its page) plays them, in a frame nobody sees. It gets its key by itself; the app only gives it the orders of
// the official Widget API: play, pause, jump, volume. `stream.ts` gives such a track the address "soundquar-widget:<id>", and
// `withWidget` opens it here; for the player it is a stream like any other (engine.ts), without the equalizer and the crossfade.
//
// The frame must not take the media keys from the app: "HardwareMediaKeyHandling" is off in the browser flags (src-tauri).
import type { EngineEvent, EnginePort } from './engine';

const SCHEME = 'soundquar-widget:';
export const widgetAddress = (id: number) => SCHEME + id;
export const widgetTrack = (url: string): number | null => (url.startsWith(SCHEME) ? Number(url.slice(SCHEME.length)) : null);

/** What the embedded player tells about one track. Seconds. `ready`: it can be started, `at` is how long it is; `at`: where it is, a few times a second. */
export interface WidgetEvent { kind: 'ready' | 'play' | 'pause' | 'at' | 'end' | 'error'; at: number }
/** One track in the embedded player. */
export interface WidgetTrack {
  onEvent: ((e: WidgetEvent) => void) | null;
  play(): void;
  pause(): void;
  seek(seconds: number): void;
  volume(v: number): void;          // 0..1
  /** Tell where it is now. */
  ask(): void;
  /** For the log, when it refuses: which protection modules this WebView2 has. */
  about?(): string;
  close(): void;
}
export type Widgets = (id: number) => WidgetTrack;

export const OPEN_MS = 15_000;            // the player of SoundCloud has to be there after this long
export const START_MS = 30_000;           // told to play, but not heard after this long
/** The next track, when it is one for this player, is opened this many seconds before it is needed: it takes 1-3 s. */
export const PREPARE_LEAD_S = 20;
const SPARE_MS = 120_000;                 // opened ahead and not needed after all
const MEND_MS = 400, MENDS = 8;           // an order that got lost is given again, this many times

// ---- one track: what it is doing, as the engine would say it -----------------------------------------------------------------
type Tell = (e: EngineEvent) => void;

export class EmbeddedTrack {
  private w: WidgetTrack;
  private tell: Tell | null = null;
  private status: EngineEvent['status'] = 'loading';
  private open = false;                   // it is ready for orders
  private sounds = false;                 // what it said last: playing or paused
  private heardYet = false;               // it has really played since it was opened
  private want = false;
  private place = 0;
  private duration = 0;
  private news = { at: 0, when: -Infinity };                                   // the last news of its position
  private jump: { to: number; when: number; again: number } | null = null;     // where it was sent, until its news agree
  private veiled = false;                 // silent until it is at the right place
  private orderAt = 0;
  private mends = 0;
  private mender: ReturnType<typeof setTimeout> | undefined;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private over = false;
  /** It cannot be used any more (it failed before it was needed, or after). */
  failed = false;

  constructor(readonly id: number, widgets: Widgets, private loud: number, private now: () => number) {
    this.w = widgets(id);
    this.w.onEvent = (e) => this.said(e);
    this.timer = setTimeout(() => this.fail('widget_open', false), OPEN_MS);
  }

  /** From now on it is the track that plays (or stands paused). */
  start(at: number, autoplay: boolean, tell: Tell) {
    this.tell = tell; this.place = at; this.want = autoplay;
    this.report();
    if (this.open) this.go();
  }
  private go() {
    this.news = { at: this.place, when: this.now() };
    if (this.place > 0) this.send(this.place);
    if (this.want) this.order(true); else { this.status = 'paused'; this.report(); }      // "playing" once it is heard
    this.ticks();
  }

  play() {
    this.want = true;
    if (!this.open || !this.tell) return;                    // still opening: it starts by itself then
    if (this.status === 'ended') {                           // it goes back to the start by itself, unless it was moved since
      if (this.jump) this.w.seek(0);
      this.place = 0;
      this.jump = { to: 0, when: this.now(), again: 0 };     // news of the end may still be on its way
    }
    this.news = { at: this.place, when: this.now() };
    this.order(true);
    if (this.status !== 'paused' && this.status !== 'ended') return;
    this.status = this.heardYet ? 'playing' : 'loading';
    this.report();
  }
  pause() {
    this.want = false;
    if (!this.open) return;
    this.place = this.second();
    this.order(false);
    if (this.status === 'ended') return;
    this.status = 'paused';
    this.report();
  }
  seek(to: number) {
    this.place = to;
    if (this.open && this.tell) this.send(to);
  }
  volume(v: number) { this.loud = v; if (this.open && !this.veiled) this.w.volume(v); }
  close() {
    this.over = true; this.tell = null;
    clearTimeout(this.timer); clearTimeout(this.mender);
    this.w.onEvent = null;
    this.w.close();
  }

  /** Where it is now: the last news and the time since. */
  private second(): number {
    if (this.status !== 'playing') return this.place;
    const s = this.news.at + Math.min(3, Math.max(0, this.now() - this.news.when) / 1000);
    return this.duration > 0 ? Math.min(s, this.duration) : s;
  }
  private report(error: EngineEvent['error'] = null) { this.tell?.({ status: this.status, position: this.place, duration: this.duration, error }); }
  private fail(message: string, permanent: boolean) {
    if (this.over || this.failed) return;
    this.failed = true; this.status = 'failed';
    clearTimeout(this.timer); clearTimeout(this.mender);
    this.w.pause();                                          // nothing may sound behind the app's back
    this.report({ message: permanent ? `${message} ${this.w.about?.() ?? ''}`.trim() : message, permanent });
  }

  /** A jump. One given before the first sound sometimes gets lost in there and the track starts from the beginning: it stays silent
   *  until it is where it should be (`heard`). */
  private send(to: number) {
    this.news = { at: to, when: this.now() };
    this.jump = { to, when: this.now(), again: 0 };
    if (!this.heardYet && to > 3 && !this.veiled) { this.veiled = true; this.w.volume(0); }
    this.w.seek(to);
  }
  private order(play: boolean) {
    this.orderAt = this.now(); this.mends = 0;
    clearTimeout(this.mender); this.mender = undefined;
    if (play) this.w.play(); else this.w.pause();
  }

  private said(e: WidgetEvent) {
    if (this.over || this.failed) return;
    switch (e.kind) {
      case 'ready':
        if (this.open) return;
        this.open = true;
        clearTimeout(this.timer);
        if (e.at > 0) this.duration = e.at;
        this.w.volume(this.loud);                            // before the first sound: by itself it starts at full volume
        if (this.tell) this.go();
        return;
      case 'error': if (this.heardYet) this.fail('widget_error', false); else this.fail('refused', true); return;
      case 'play': this.sounds = true; if (this.want) this.heard(e.at); else this.mend(); return;
      case 'pause': this.sounds = false; if (this.want) this.mend(); return;
      case 'at': this.heard(e.at); return;
      case 'end':
        this.sounds = false;
        if (this.status === 'ended' || !this.tell) return;
        if (this.duration > 0 && e.at < this.duration - 5) { this.fail('widget_gave_up', false); return; }      // no end at all
        if (this.duration > 20 && this.place < this.duration - 10) { this.mend(); return; }                     // the end of the round before
        this.finish();
    }
  }

  private heard(s: number) {
    const j = this.jump, now = this.now();
    if (j) {
      const age = now - j.when;
      if (Math.abs(s - j.to) <= 3) { if (age > 2000) this.jump = null; }
      else if (age < 700) return;                            // news from before the jump
      else if (j.again < 3) {                                // the jump got lost
        this.jump = { to: j.to, when: now, again: j.again + 1 };
        this.news = { at: j.to, when: now };
        this.w.seek(j.to);
        return;
      } else this.jump = null;
    }
    const moved = Math.abs(s - this.news.at) > 0.01;         // it says "playing" before there is any sound
    this.news = { at: s, when: moved ? now : this.news.when };
    if (!moved || !this.want || this.status === 'ended') return;
    this.place = s; this.heardYet = true; this.mends = 0;
    if (this.veiled) { this.veiled = false; this.w.volume(this.loud); }
    if (this.status === 'loading' || this.status === 'buffering') { this.status = 'playing'; this.report(); }
  }

  private finish() { this.place = this.duration; this.status = 'ended'; this.report(); }

  private ticks() {
    const left = this.duration > 0 && this.status === 'playing' ? (this.duration - this.second()) * 1000 : 500;
    this.timer = setTimeout(() => { this.tick(); if (!this.over && !this.failed) this.ticks(); }, Math.min(500, Math.max(20, left)));
  }
  private tick() {
    if (this.status === 'loading' && this.want && this.now() - this.orderAt > START_MS) { this.fail('start_timeout', false); return; }
    if (this.status !== 'playing') return;
    const quiet = this.now() - this.news.when;
    this.place = this.second();
    if (quiet > 4000) { this.status = 'buffering'; this.report(); return; }
    if (quiet > 1200) this.w.ask();                          // a page nobody sees can be slow to speak up by itself
    // and slow at the end: the end is known here
    if (this.duration > 0 && this.place >= this.duration - 0.05 && quiet < 3000) {
      this.order(false);
      this.w.seek(0);
      this.finish();
      return;
    }
    this.report();
  }

  /** It plays although it should be paused, or the other way round: the order is given again. A track that never sounds and goes back to
   *  a pause every time is one SoundCloud does not let be played here (that is how it looks without the key). */
  private mend() {
    this.mender ??= setTimeout(() => {
      this.mender = undefined;
      if (this.over || this.failed || !this.tell || this.status === 'ended' || this.sounds === this.want) return;
      if (++this.mends > MENDS) { if (this.want && !this.heardYet) this.fail('refused', true); else this.fail('widget_stopped', false); return; }
      if (this.want) this.w.play(); else this.w.pause();
      this.mend();
    }, MEND_MS);
  }
}

// ---- both players behind one door --------------------------------------------------------------------------------------------
/** The own engine, and SoundCloud's embedded player for the addresses that are for it. Only one of them ever sounds. */
export function withWidget(engine: EnginePort, widgets: Widgets = widgetFrames, now: () => number = () => Date.now()): EnginePort {
  const subs = new Set<(e: EngineEvent) => void>(), emit = (e: EngineEvent) => subs.forEach((f) => f(e));
  let cur: EmbeddedTrack | null = null, spare: { t: EmbeddedTrack; timer: ReturnType<typeof setTimeout> } | null = null, loud = 0.6;
  const drop = () => { const c = cur; cur = null; c?.close(); };
  const takeSpare = () => { const s = spare; spare = null; if (s) clearTimeout(s.timer); return s?.t ?? null; };
  let off: (() => void) | null = null;
  return {
    async load(url, startAt, autoplay) {
      drop();
      const id = widgetTrack(url), ready = takeSpare();
      if (id === null || ready?.id !== id || ready.failed) ready?.close();
      if (id === null) return engine.load(url, startAt, autoplay);
      const t = ready && ready.id === id && !ready.failed ? ready : new EmbeddedTrack(id, widgets, loud, now);
      cur = t;
      t.volume(loud);
      void engine.stop().catch(() => undefined);
      t.start(startAt, autoplay, (e) => { if (cur === t) emit(e); });
      return undefined;
    },
    prepare(url) {
      const id = widgetTrack(url);
      if (id === null || spare?.t.id === id) return;
      takeSpare()?.close();
      spare = { t: new EmbeddedTrack(id, widgets, loud, now), timer: setTimeout(() => takeSpare()?.close(), SPARE_MS) };
    },
    async crossfade(url, seconds) { if (cur || widgetTrack(url) !== null) throw new Error('embedded'); return engine.crossfade(url, seconds); },
    stay: () => engine.stay(),
    async play() { if (cur) cur.play(); else await engine.play(); },
    async pause() { if (cur) cur.pause(); else await engine.pause(); },
    async seek(s) { if (cur) cur.seek(s); else await engine.seek(s); },
    async volume(v) { loud = v; cur?.volume(v); spare?.t.volume(v); await engine.volume(v); },
    async stop() { drop(); await engine.stop(); },
    onEvent(cb) {
      subs.add(cb);
      off ??= engine.onEvent((e) => { if (!cur) emit(e); });          // the engine's last words after its stop are not about this track
      return () => { subs.delete(cb); if (!subs.size) { off?.(); off = null; } };
    },
  };
}

// ---- the frame ---------------------------------------------------------------------------------------------------------------
const HOME = 'https://w.soundcloud.com';
const KINDS: Record<string, WidgetEvent['kind']> = { play: 'play', pause: 'pause', finish: 'end', error: 'error', playProgress: 'at', getPosition: 'at' };
export const widgetPage = (id: number) =>
  `${HOME}/player/?url=${encodeURIComponent(`https://api.soundcloud.com/tracks/${id}`)}&auto_play=false&hide_related=true&show_comments=false`;

/** A message of the embedded player: its name and the milliseconds in it. Null: not one of its messages. */
export function parseWidget(data: unknown): { method: string; ms: number } | null {
  if (typeof data !== 'string' || data.length > 20_000) return null;
  try {
    const m = JSON.parse(data) as { method?: unknown; value?: unknown } | null;
    if (!m || typeof m !== 'object' || typeof m.method !== 'string') return null;
    const v = m.value, n = typeof v === 'object' && v ? (v as { currentPosition?: unknown }).currentPosition : v;
    return { method: m.method, ms: typeof n === 'number' && Number.isFinite(n) ? Math.max(0, n) : 0 };
  } catch { return null; }
}

/** Which protection modules the browser has: without one the official player cannot play such a track either. Only for the log. */
let modules = '';
async function lookModules() {
  const has = async (name: string) => {
    try { await navigator.requestMediaKeySystemAccess(name, [{ initDataTypes: ['cenc'], audioCapabilities: [{ contentType: 'audio/mp4; codecs="mp4a.40.2"' }] }]); return 'yes'; } catch { return 'no'; }
  };
  modules = `widevine=${await has('com.widevine.alpha')} playready=${await has('com.microsoft.playready.recommendation')}`;
}

/** The official player in a frame of this page. It cannot leave its frame or open windows, and it gets no cookies: like on any website,
 *  it does not know whose app this is. */
export const widgetFrames: Widgets = (id) => {
  if (!modules) { modules = 'modules=unknown'; void lookModules(); }
  const f = document.createElement('iframe');
  f.setAttribute('sandbox', 'allow-scripts allow-same-origin');
  (f as HTMLIFrameElement & { credentialless?: boolean }).credentialless = true;
  f.allow = 'autoplay; encrypted-media';
  f.referrerPolicy = 'no-referrer';
  f.title = 'Плеер SoundCloud';
  f.tabIndex = -1;
  f.setAttribute('aria-hidden', 'true');
  f.style.cssText = 'position:fixed;left:-9999px;top:0;width:400px;height:120px;border:0;pointer-events:none';
  const say = (method: string, value?: unknown) => f.contentWindow?.postMessage(JSON.stringify({ method, value }), HOME);
  let told = -Infinity, ready = false;
  const hear = (e: MessageEvent) => {
    if (e.origin !== HOME || !f.contentWindow || e.source !== f.contentWindow) return;
    const m = parseWidget(e.data);
    if (!m) return;
    if (m.method === 'ready') {
      if (ready) return;
      ready = true;
      for (const name of ['play', 'pause', 'finish', 'error', 'playProgress']) say('addEventListener', name);
      say('getDuration');
      return;
    }
    if (m.method === 'getDuration') { one.onEvent?.({ kind: 'ready', at: m.ms / 1000 }); return; }
    const kind = KINDS[m.method];
    if (!kind) return;
    if (m.method === 'playProgress') { if (performance.now() - told < 250) return; told = performance.now(); }      // it comes with every picture
    one.onEvent?.({ kind, at: m.ms / 1000 });
  };
  const one: WidgetTrack = {
    onEvent: null,
    play: () => say('play'),
    pause: () => say('pause'),
    seek: (s) => say('seekTo', Math.round(Math.max(0, s) * 1000)),
    volume: (v) => say('setVolume', Math.round(Math.min(1, Math.max(0, v)) * 10_000) / 100),
    ask: () => say('getPosition'),
    about: () => modules,
    close: () => { window.removeEventListener('message', hear); f.remove(); },
  };
  window.addEventListener('message', hear);
  f.src = widgetPage(id);
  document.body.append(f);
  return one;
};

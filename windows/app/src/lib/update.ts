// Updates (0.9.0), the interface's part. The Rust side (src-tauri/src/updater.rs) reads latest.json of the latest GitHub
// release, checks the signature of the installer with the built-in key and starts it; here: the "Check for updates"
// setting, when to check (about 10 s after start, then every 6 hours), the button's states, and the texts.
// Nothing is installed without the person pressing the button. Errors of automatic checks stay quiet.
// The Mac app does the same in Update/UpdateController.swift.
import type { KeyValue } from './store';

export const UPDATE_FIRST_DELAY_MS = 10_000;
export const UPDATE_INTERVAL_MS = 6 * 60 * 60 * 1000;
/** How often the timer looks whether 6 hours have passed (a sleeping computer does not move timers forward). */
export const UPDATE_TICK_MS = 15 * 60 * 1000;

const KEY = 'sq.updateCheck';
const ATTEMPT_KEY = 'sq.updateAttempt', LATER_KEY = 'sq.updateLater', TOLD_KEY = 'sq.updateTold';
/** "Позже" on the card: that version keeps quiet for a day (0.16.0). */
export const UPDATE_LATER_MS = 24 * 60 * 60 * 1000;

/** "Check for updates": on unless the person turned it off. */
export function loadUpdateChecks(kv: KeyValue): boolean {
  try { return kv.get(KEY) !== '0'; } catch { return true; }
}
export function saveUpdateChecks(kv: KeyValue, on: boolean) {
  try { kv.set(KEY, on ? '1' : '0'); } catch { /* storage may be unavailable */ }
}

/** Plain X.Y.Z only (an optional leading "v"); anything else (pre-releases, words) is not a version. */
export function parseVersion(s: string): [number, number, number] | null {
  const m = /^v?(\d{1,6})\.(\d{1,6})\.(\d{1,6})$/.exec(s.trim());
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null;
}
/** Is `offered` strictly newer than `current`? Compared as numbers: 0.8.10 is newer than 0.8.9. */
export function isNewer(current: string, offered: string): boolean {
  const a = parseVersion(current), b = parseVersion(offered);
  if (!a || !b) return false;
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return b[i] > a[i];
  return false;
}
/** Is it time for an automatic check? */
export function shouldAutoCheck(enabled: boolean, last: number | null, now: number): boolean {
  return enabled && (last === null || now - last >= UPDATE_INTERVAL_MS || now < last);
}

/** The Rust side's error codes (updater.rs, error_code) as text. */
export function updateErrorText(code: unknown): string {
  switch (code) {
    case 'network': return 'Нет связи с сервером обновлений. Проверь интернет и попробуй ещё раз.';
    case 'signature': return 'Подпись обновления не прошла проверку, поэтому оно не установлено. SoundQuar работает как раньше.';
    case 'bad_manifest': return 'Сведения об обновлении повреждены, поэтому оно не установлено.';
    // the latest release has no latest.json (releases before 0.9.0, or one published without it): nothing to offer
    case 'not_found': return 'Обновлений пока нет.';
    case 'bad_file': return 'Файл обновления повреждён, поэтому оно не установлено.';
    case 'insecure': return 'Адрес обновления небезопасен, поэтому оно не установлено.';
    case 'installer': return 'Не удалось запустить установщик обновления. Скачай новую версию со страницы релизов SoundQuar на GitHub.';
    case 'no_update': return 'Обновление больше не доступно. Проверь ещё раз.';
    default: return 'Не удалось обновить SoundQuar. Попробуй ещё раз.';
  }
}

/** Remembers which version the app tried to install, so after the restart it can tell whether that worked. */
export function markAttempt(kv: KeyValue, version: string) {
  try { kv.set(ATTEMPT_KEY, version); } catch { /* storage may be unavailable */ }
}
export function clearAttempt(kv: KeyValue) {
  try { kv.set(ATTEMPT_KEY, ''); } catch { /* storage may be unavailable */ }
}
/** At start: a text if the last update did not install (the running version is still older), otherwise null. Forgets the attempt. */
export function attemptResult(kv: KeyValue, current: string): string | null {
  let v: string | null = null;
  try { v = kv.get(ATTEMPT_KEY); } catch { return null; }
  if (!v) return null;
  clearAttempt(kv);
  return isNewer(current, v) ? `Обновление ${v} не установилось. SoundQuar работает в версии ${current}. Попробуй ещё раз или скачай новую версию со страницы релизов на GitHub.` : null;
}

/** How long the card about `version` still keeps quiet, in ms; 0: it may be shown. A clock set back does not make the day longer. */
export function laterLeft(kv: KeyValue, version: string, now: number): number {
  try {
    const x = JSON.parse(kv.get(LATER_KEY) || 'null') as { version?: unknown; until?: unknown } | null, left = typeof x?.until === 'number' ? x.until - now : 0;
    return x?.version === version && left > 0 && left <= UPDATE_LATER_MS ? left : 0;
  } catch { return 0; }
}
/** What is new, without its own heading: the card has one. */
export function newsOf(notes: string): string {
  const lines = notes.trim().split(/\r?\n/);
  if (lines.length > 1 && /^#*\s*что нового/i.test(lines[0])) lines.shift();
  return lines.join('\n').trim();
}

export interface UpdateOffer { version: string; notes: string }
export type UpdatePhase =
  | { kind: 'idle' }
  | { kind: 'downloading'; fraction: number | null }
  | { kind: 'installing' }
  | { kind: 'failed'; message: string };
export interface UpdateView {
  current: string;
  offer: UpdateOffer | null;      // the button shows only with an offer
  /** The card about it is on the screen: until it is installed or put off for a day. */
  card: boolean;
  phase: UpdatePhase;
  checking: boolean;
  manualResult: string | null;    // the answer to "Check now"
  enabled: boolean;
}
export interface UpdateProgress { phase: 'download' | 'install'; done: number; total: number | null }

export interface UpdateDeps {
  current: string;
  kv: KeyValue;
  /** The newest version on offer, or null. Rejects with an error code. */
  check: () => Promise<UpdateOffer | null>;
  /** Downloads, checks and starts the installer; the app then quits. Rejects with an error code. */
  install: () => Promise<void>;
  now?: () => number;
  /** Can the window be seen? If not, the system's notification tells about a new version, once for each. */
  seen?: () => boolean;
  /** Shows the notification about a version; null takes it away. */
  notice?: (version: string | null) => void;
}

export class UpdateModel {
  private view: UpdateView;
  private subs = new Set<() => void>();
  private last: number | null = null;
  private timers: ReturnType<typeof setTimeout>[] = [];
  private busy = false;
  /** How many times the server was asked (tests). */
  fetches = 0;

  constructor(private d: UpdateDeps) {
    this.view = { current: d.current, offer: null, card: false, phase: { kind: 'idle' }, checking: false, manualResult: null, enabled: loadUpdateChecks(d.kv) };
  }
  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  private set(p: Partial<UpdateView>) { this.view = { ...this.view, ...p }; this.subs.forEach((f) => f()); }
  private now() { return this.d.now ? this.d.now() : Date.now(); }

  /** The first check about 10 s after start, then every 6 hours. Nothing if the version is unknown. */
  start() {
    if (!parseVersion(this.d.current) || this.timers.length) return;
    this.timers.push(setTimeout(() => { void this.tick(); }, UPDATE_FIRST_DELAY_MS));
    this.timers.push(setInterval(() => { void this.tick(); }, UPDATE_TICK_MS));
  }
  stop() { this.timers.forEach((t) => { clearTimeout(t); clearInterval(t); }); this.timers = []; }

  /** An automatic check, if it is on and its time has come; a card that was put off comes back here too. */
  async tick() {
    if (this.view.offer && !this.view.card) this.remind();
    if (!shouldAutoCheck(this.view.enabled, this.last, this.now())) return;
    await this.check(false);
  }

  setEnabled(on: boolean) {
    saveUpdateChecks(this.d.kv, on);
    // turned off: the button goes away (unless an install is already running)
    this.set(on ? { enabled: on } : { enabled: on, ...(this.view.phase.kind === 'idle' || this.view.phase.kind === 'failed' ? { offer: null, phase: { kind: 'idle' as const } } : {}) });
    this.remind();
  }

  /** Asks the server. `manual`: from "Check now" (works even with automatic checks off), says what it found. */
  async check(manual: boolean) {
    if (this.busy || this.view.checking || !parseVersion(this.d.current)) return;
    if (this.view.phase.kind === 'downloading' || this.view.phase.kind === 'installing') return;
    this.set({ checking: true, ...(manual ? { manualResult: null } : {}) });
    this.last = this.now();
    this.fetches++;
    try {
      const o = await this.d.check();
      const offer = o && isNewer(this.d.current, o.version) ? { version: o.version, notes: o.notes.slice(0, 4000) } : null;
      this.set({
        checking: false, offer,
        phase: offer && this.view.offer?.version === offer.version ? this.view.phase : { kind: 'idle' },
        ...(manual ? { manualResult: offer ? `Доступно обновление ${offer.version}.` : 'Установлена последняя версия.' } : {}),
      });
      this.remind();
    } catch (e) {
      // automatic checks stay quiet about errors
      this.set({ checking: false, ...(manual ? { manualResult: updateErrorText(e) } : {}) });
    }
  }

  // ---- the card and the notification ----
  private remind() {
    const { offer, card } = this.view;
    if (!offer) { if (card) this.set({ card: false }); this.d.notice?.(null); return; }
    if (laterLeft(this.d.kv, offer.version, this.now()) > 0) { if (card) this.set({ card: false }); return; }
    if (!card) this.set({ card: true });
    if (this.d.seen?.() !== false) return;
    try { if (this.d.kv.get(TOLD_KEY) === offer.version) return; this.d.kv.set(TOLD_KEY, offer.version); } catch { return; }      // it could not be remembered: better no notification than one every six hours
    this.d.notice?.(offer.version);
  }
  /** "Позже": the card is back in a day, or at once with a newer version. The button in the top bar stays. */
  later() {
    const { offer, phase } = this.view;
    if (!offer || this.busy) return;
    try { this.d.kv.set(LATER_KEY, JSON.stringify({ version: offer.version, until: this.now() + UPDATE_LATER_MS })); } catch { /* storage may be unavailable: gone until the next check */ }
    this.set({ card: false, ...(phase.kind === 'failed' ? { phase: { kind: 'idle' as const } } : {}) });
    this.d.notice?.(null);
  }
  /** The notification was clicked: the card, even if it was put off. */
  showCard() {
    try { this.d.kv.set(LATER_KEY, ''); } catch { /* storage may be unavailable */ }
    if (this.view.offer && !this.view.card) this.set({ card: true });
  }

  /** Only from the button. On success the app quits for the installer; on failure it keeps running and says why. */
  async install() {
    const offer = this.view.offer;
    if (!offer || this.busy) return;
    this.busy = true;
    this.set({ phase: { kind: 'downloading', fraction: null } });
    markAttempt(this.d.kv, offer.version);
    try {
      await this.d.install();
    } catch (e) {
      clearAttempt(this.d.kv);
      this.set({ phase: { kind: 'failed', message: updateErrorText(e) } });
    } finally {
      this.busy = false;
    }
  }

  /** Progress events from the Rust side (update-progress). */
  progress(p: UpdateProgress) {
    if (!this.busy) return;
    if (p.phase === 'install') this.set({ phase: { kind: 'installing' } });
    else this.set({ phase: { kind: 'downloading', fraction: p.total ? Math.min(1, p.done / p.total) : null } });
  }

  /** Previews only: show an offer without asking anything. */
  showPreview(offer: UpdateOffer, card = false) { this.set({ offer, card }); }
}

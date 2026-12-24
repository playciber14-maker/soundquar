// "Access to SoundCloud" (0.11.0), the interface's part. The Rust side (src-tauri/src/access.rs) looks whether SoundCloud
// opens from this network and what helps when it does not; here: the choice in Settings, the texts, and the one restart by
// itself when a way was found right after the start. Nothing restarts while music plays.
export const ACCESS_MODES = [{ id: 'auto', title: 'Авто' }, { id: 'always', title: 'Всегда' }, { id: 'off', title: 'Выключен' }] as const;
export type AccessMode = (typeof ACCESS_MODES)[number]['id'];
const STATES = ['off', 'checking', 'open', 'spare', 'helped', 'restart', 'nothing', 'proxy', 'offline', 'failed'] as const;
export type AccessState = (typeof STATES)[number];
export interface AccessReport { mode: AccessMode; state: AccessState; active: boolean; covers: boolean; pending: boolean; auto: boolean }

/** How long the message about the restart stays before the app restarts. */
export const RESTART_AFTER_MS = 3500;
export const ACCESS_ABOUT = 'Если SoundCloud в твоей сети не открывается, SoundQuar сам найдёт к нему доступ. Касается только SoundCloud, пароль и данные аккаунта эта функция не видит.';

export function parseAccess(x: unknown): AccessReport | null {
  const r = x as Partial<AccessReport> | null;
  if (!r || typeof r !== 'object' || !ACCESS_MODES.some((m) => m.id === r.mode) || !STATES.includes(r.state as AccessState)) return null;
  return { mode: r.mode as AccessMode, state: r.state as AccessState, active: r.active === true, covers: r.covers !== false, pending: r.pending === true, auto: r.auto === true };
}

/** What Settings say about the network. */
export function accessText(r: AccessReport): string {
  switch (r.state) {
    case 'off': return 'SoundQuar соединяется с SoundCloud как обычная программа.';
    case 'checking': return 'Проверяю, открывается ли SoundCloud в этой сети…';
    case 'open': return 'В этой сети SoundCloud открывается сам.';
    case 'spare': return 'SoundCloud сейчас открывается и сам. Доступ через SoundQuar включён на всякий случай.';
    case 'helped': return `Сам SoundCloud в этой сети не открывается. Доступ через SoundQuar включён и работает.${r.covers ? '' : ' Обложки могут не загрузиться.'}`;
    case 'restart': return 'Сам SoundCloud в этой сети не открывается. SoundQuar нашёл к нему доступ.';
    case 'nothing': return 'SoundCloud не открывается в этой сети, и SoundQuar не смог это исправить.';
    case 'proxy': return 'В Windows включён прокси, поэтому «Авто» ничего не меняет.';
    case 'offline': return 'Нет связи с интернетом. Скоро проверю ещё раз.';
    case 'failed': return 'Доступ не включился. Перезапусти SoundQuar.';
  }
}

/** Added to it while something waits for a restart. */
export const pendingText = (r: AccessReport): string => (!r.pending ? '' : r.state === 'restart' ? ' Включится после перезапуска.' : ' Выбор подействует после перезапуска.');

export interface AccessDeps {
  status: () => Promise<unknown>;
  setMode: (m: AccessMode) => Promise<unknown>;
  restart: () => Promise<void>;
  notice: (text: string, seconds: number) => void;
  playing: () => boolean;
}

export class AccessModel {
  private view: AccessReport | null = null;
  private listeners = new Set<() => void>();
  private timer: ReturnType<typeof setTimeout> | undefined;
  constructor(private deps: AccessDeps) {}
  subscribe = (f: () => void) => { this.listeners.add(f); return () => { this.listeners.delete(f); }; };
  getView = () => this.view;

  start() { void this.deps.status().then((x) => { if (!this.view) this.take(x); }, () => undefined); }
  stop() { clearTimeout(this.timer); this.timer = undefined; }

  /** A report from the Rust side: the answer at start, then each `access-state` event. */
  take(x: unknown) {
    const r = parseAccess(x);
    if (!r) return;
    const before = this.view?.state;
    this.view = r;
    this.listeners.forEach((f) => f());
    if (r.state !== 'restart' || r.mode !== 'auto') this.stop();
    if (r.state === before) return;
    if (r.state === 'nothing') this.deps.notice('SoundCloud не открывается в этой сети. Подробнее: Настройки, «Доступ к SoundCloud».', 12);
    if (r.state === 'restart' && r.mode === 'auto') this.offer(r);
  }
  private offer(r: AccessReport) {
    const later = () => this.deps.notice('SoundQuar нашёл доступ к SoundCloud, он включится после перезапуска.', 12);
    if (!r.auto || this.deps.playing()) { later(); return; }
    this.deps.notice('SoundQuar нашёл доступ к SoundCloud и сейчас перезапустится.', RESTART_AFTER_MS / 1000 + 2);
    this.timer = setTimeout(() => {
      this.timer = undefined;
      if (this.deps.playing()) later(); else void this.restart();
    }, RESTART_AFTER_MS);
  }

  async setMode(m: AccessMode) {
    try { this.take(await this.deps.setMode(m)); } catch { this.deps.notice('Не удалось сохранить настройку.', 5); }
  }
  async restart() {
    try { await this.deps.restart(); } catch { this.deps.notice('Не удалось перезапуститься. Закрой SoundQuar и открой снова.', 12); }
  }
  /** A browser preview (?access=helped&mode=auto) shows an invented state and changes nothing. */
  showPreview(state: string | null, mode: string | null) {
    this.view = parseAccess({ mode: mode ?? 'auto', state: state || 'open', active: state === 'helped' || state === 'spare', covers: true, pending: state === 'restart' || (mode === 'always' && state === 'open'), auto: false });
  }
}

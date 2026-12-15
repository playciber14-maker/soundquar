import { useEffect, useState, useSyncExternalStore } from 'react';
import type { LibraryModel } from '../lib/library';
import type { PlayerStore } from '../lib/store';
import { volumePercent } from '../lib/player';
import { PageHeading } from '../ui/PageHead';
import { PresetCard } from '../ui/PresetCard';
import { useDesign } from '../ui/design';
import { EFFECTS, PRESETS, PRESET_IDS, pageHead } from '../lib/design';
import { apiLogSet, customCssRead, discordConfig, inTauri, miniConfig, miniOpen, revealFile, setCloseToTray, siteOpen, siteShow } from '../lib/tauri';
import { MINI_HOTKEY_TEXT, loadMiniSettings, saveMiniSettings, type MiniSettings } from '../lib/mini';
import { webStorage } from '../lib/store';
import { loadCloseToTray, saveCloseToTray } from '../lib/traysetting';
import { CROSSFADE_DEFAULT, CROSSFADE_MAX, CROSSFADE_MIN, loadCrossfade, saveCrossfade } from '../lib/native/setting';
import { isValidClientId, loadDiscord, saveDiscord } from '../lib/discord';
import { SITE_THEMES } from '../lib/sitestyle';
import { loadApiLog, saveApiLog } from '../lib/apilog';
import { customFile, siteStyleStore } from '../ui/SiteStyleSync';

const SWATCHES = ['#b44cf0', '#ff5500', '#3b82f6', '#22c55e', '#ef4444', '#f59e0b', '#ec4899'];
const CHIP_BG: Record<string, string> = { violet: 'linear-gradient(135deg,#3a1a52,#1a0d26)', amoled: '#000', default: '#121212' };

function Switch({ on, label, onClick }: { on: boolean; label: string; onClick: () => void }) {
  return (
    <button type="button" role="switch" aria-checked={on} aria-label={label} onClick={onClick}
      className={`relative h-6 w-11 rounded-full transition-colors ${on ? 'bg-accent' : 'bg-fade/15'}`}>
      <span className={`absolute top-0.5 size-5 rounded-full bg-white transition-all ${on ? 'left-[22px]' : 'left-0.5'}`} />
    </button>
  );
}

function Card({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <section className="rounded-2xl border border-line bg-surface/60 p-5">
      <h2 className="mb-4 text-xs font-semibold tracking-[0.16em] text-ink-3 uppercase">{title}</h2>
      <div className="flex flex-col gap-4">{children}</div>
    </section>
  );
}
const Row = ({ label, hint, children }: { label: string; hint?: string; children: React.ReactNode }) => (
  <div className="flex items-center justify-between gap-6">
    <div><div className="text-sm font-medium">{label}</div>{hint && <div className="mt-0.5 max-w-sm text-xs text-ink-3">{hint}</div>}</div>
    <div className="shrink-0">{children}</div>
  </div>
);
const Btn = ({ onClick, children }: { onClick: () => void; children: React.ReactNode }) => (
  <button type="button" onClick={onClick} className="sq-btn sq-btn-ghost px-4 py-2 text-sm">{children}</button>
);

export function Settings({ store: s, library }: { store: PlayerStore; library: LibraryModel }) {
  const v = useSyncExternalStore(s.subscribeView, s.getView);
  const { preset, setPreset, effects, setEffects } = useDesign();
  const [cleared, setCleared] = useState(false);
  const [fade, setFade] = useState(() => loadCrossfade(webStorage()));
  const changeFade = (seconds: number) => { saveCrossfade(webStorage(), seconds); setFade(loadCrossfade(webStorage())); };
  const [toTray, setToTray] = useState(() => loadCloseToTray(webStorage()));
  const [discord, setDiscord] = useState(() => loadDiscord(webStorage()));
  const [discordId, setDiscordId] = useState(discord.clientId);
  const [discordSaved, setDiscordSaved] = useState(false);
  const applyDiscord = (enabled: boolean, id: string) => {
    saveDiscord(webStorage(), enabled, id); setDiscord({ enabled, clientId: id.trim() }); setDiscordSaved(true);
    void discordConfig(enabled, id.trim()).catch(() => undefined);
  };
  const ss = siteStyleStore();
  const site = useSyncExternalStore(ss.subscribe, ss.get);
  const [apiLog, setApiLog] = useState(() => loadApiLog(webStorage()));
  const changeApiLog = () => { const on = !apiLog; setApiLog(on); saveApiLog(webStorage(), on); void apiLogSet(on).catch(() => undefined); };
  // In a browser preview there is no file: the editor is filled once from the file inside the app.
  useEffect(() => { if (inTauri()) void customCssRead().then((f) => { if (f) { customFile.modified = f.modified; ss.set({ customCSS: f.text }); } }).catch(() => undefined); }, [ss]);
  const [mini, setMini] = useState(() => loadMiniSettings(webStorage()));
  const [hotkeyOk, setHotkeyOk] = useState(true);
  const applyMini = (m: MiniSettings) => { setMini(m); saveMiniSettings(webStorage(), m); void miniConfig(m.onTop, m.hotkey).then(setHotkeyOk, () => setHotkeyOk(false)); };
  useEffect(() => { const m = loadMiniSettings(webStorage()); void miniConfig(m.onTop, m.hotkey).then(setHotkeyOk, () => undefined); }, []);
  const changeTray = () => { const on = !toTray; setToTray(on); saveCloseToTray(webStorage(), on); void setCloseToTray(on).catch(() => undefined); };
  return (
    <div className="mx-auto flex max-w-4xl flex-col gap-4 px-8 py-6">
      <PageHeading head={pageHead('settings', preset)} />
      <Card title="Внешний вид">
        <div>
          <div className="mb-3 text-sm font-medium">Стиль приложения</div>
          <div className="flex flex-wrap gap-x-4 gap-y-5">
            {PRESET_IDS.map((id) => <PresetCard key={id} id={id} selected={preset === id} onSelect={() => setPreset(id)} />)}
          </div>
        </div>
        <div>
          <div className="mb-3 text-sm font-medium">Эффекты на фоне</div>
          <div role="radiogroup" aria-label="Эффекты на фоне" className="inline-flex gap-2">
            {EFFECTS.map((e) => (
              <button key={e.id} type="button" role="radio" aria-checked={effects === e.id} onClick={() => setEffects(e.id)}
                className="sq-tab px-4 py-1.5 text-sm font-medium" aria-selected={effects === e.id}>{e.title}</button>
            ))}
          </div>
        </div>
        {preset !== 'classic' ? (
          <p className="text-xs text-ink-3">Страницы soundcloud.com перекрашены под этот стиль: {PRESETS[preset].siteBlurb}. Свой акцентный цвет действует только в «Классике»: у других стилей свои цвета.</p>
        ) : (
          <>
            <div>
              <div className="mb-3 text-sm font-medium">Тема сайта</div>
              <div role="radiogroup" aria-label="Тема сайта" className="flex flex-wrap gap-4">
                {SITE_THEMES.map((t) => (
                  <button key={t.id} type="button" role="radio" aria-checked={site.theme === t.id} onClick={() => ss.set({ theme: t.id })} className="flex flex-col items-center gap-2 text-xs">
                    <span className={`relative block h-[88px] w-[148px] rounded-2xl border ${site.theme === t.id ? 'border-2 border-accent' : 'border-line'}`} style={{ background: CHIP_BG[t.id] }}>
                      <span className="absolute top-3 left-3 h-1.5 w-8 rounded-full bg-accent" />
                      <span className="absolute bottom-3 left-1/2 h-3 w-24 -translate-x-1/2 rounded-full bg-fade/15" />
                    </span>
                    <span className={site.theme === t.id ? 'font-semibold text-ink' : 'text-ink-2'}>{t.name}</span>
                  </button>
                ))}
              </div>
            </div>
            <div>
              <div className="mb-3 text-sm font-medium">Акцентный цвет</div>
              <div className="flex flex-wrap items-center gap-3">
                <button type="button" aria-label="Цвет темы" title="Цвет темы" aria-pressed={!site.useAccent} onClick={() => ss.set({ useAccent: false })}
                  className={`size-[30px] rounded-full border ${!site.useAccent ? 'ring-2 ring-accent ring-offset-2 ring-offset-bg' : ''}`} style={{ background: 'conic-gradient(#b44cf0 0 50%, #ff5500 50% 100%)' }} />
                {SWATCHES.map((c) => (
                  <button key={c} type="button" aria-label={`Акцент ${c}`} aria-pressed={site.useAccent && site.accent === c} onClick={() => ss.set({ accent: c, useAccent: true })}
                    className={`size-[30px] rounded-full ${site.useAccent && site.accent === c ? 'ring-2 ring-accent ring-offset-2 ring-offset-bg' : ''}`} style={{ background: c }} />
                ))}
                <label title="Свой цвет" className="relative size-[30px] cursor-pointer overflow-hidden rounded-full" style={{ background: 'conic-gradient(red, orange, yellow, lime, cyan, blue, magenta, red)' }}>
                  <input type="color" aria-label="Свой цвет" value={site.accent} onChange={(e) => ss.set({ accent: e.target.value, useAccent: true })} className="absolute inset-0 size-full cursor-pointer opacity-0" />
                </label>
              </div>
            </div>
          </>
        )}
        <Row label="Скрыть шапку сайта" hint="У приложения есть своя верхняя панель, шапка сайта её дублирует.">
          <Switch on={site.hideHeader} label="Скрыть шапку сайта" onClick={() => ss.set({ hideHeader: !site.hideHeader })} />
        </Row>
      </Card>
      <Card title="Аккаунт">
        <Row label="Вход в SoundCloud" hint="Откроется окно сайта: войди в аккаунт, потом закрой его. Музыку играет само приложение, окно сайта ей не нужно.">
          <Btn onClick={() => siteOpen('/')}>Войти / открыть сайт</Btn>
        </Row>
        <Row label="Спрятать окно сайта"><Btn onClick={() => siteShow(false)}>Спрятать</Btn></Row>
      </Card>
      <Card title="Воспроизведение">
        <Row label="Громкость" hint="Громкость SoundQuar. Общую громкость Windows она не меняет.">
          <div className="flex items-center gap-3">
            <input type="range" min={0} max={100} value={volumePercent(v.volume)} aria-label="Громкость"
              onChange={(e) => s.setVolume(Number(e.target.value) / 100)} className="w-40 accent-accent" />
            <span className="w-10 text-right text-sm tabular-nums text-ink-2">{volumePercent(v.volume)}%</span>
          </div>
        </Row>
        <Row label="Перемешивание" hint="По умолчанию выключено: плейлист играет по порядку.">
          <button type="button" role="switch" aria-checked={v.shuffleWanted} onClick={() => s.setShuffle(!v.shuffleWanted)}
            className={`relative h-6 w-11 rounded-full transition-colors ${v.shuffleWanted ? 'bg-accent' : 'bg-fade/15'}`}>
            <span className={`absolute top-0.5 size-5 rounded-full bg-white transition-all ${v.shuffleWanted ? 'left-[22px]' : 'left-0.5'}`} />
          </button>
        </Row>
        {inTauri() && (
          <Row label="Плавный переход между треками" hint="Конец одного трека плавно сменяется началом следующего. Не применяется, если трек короткий, он последний в очереди или адрес следующего ещё не получен: тогда трек просто заканчивается.">
            <div className="flex items-center gap-3">
              {fade > 0 && (
                <label className="flex items-center gap-2 text-xs text-ink-3">
                  <input type="range" min={CROSSFADE_MIN} max={CROSSFADE_MAX} step={1} value={fade} aria-label="Длительность перехода, секунд"
                    onChange={(e) => changeFade(Number(e.target.value))} className="w-28 accent-accent" />
                  <span className="w-8 tabular-nums">{fade} с</span>
                </label>
              )}
              <Switch on={fade > 0} label="Плавный переход между треками" onClick={() => changeFade(fade > 0 ? 0 : CROSSFADE_DEFAULT)} />
            </div>
          </Row>
        )}
      </Card>
      {inTauri() && (
        <Card title="Окно">
          <Row label="Закрытие окна сворачивает в трей" hint="Музыка продолжает играть, управлять можно из значка в области уведомлений. Выключено: закрытие окна завершает приложение.">
            <button type="button" role="switch" aria-checked={toTray} aria-label="Закрытие окна сворачивает в трей" onClick={changeTray}
              className={`relative h-6 w-11 rounded-full transition-colors ${toTray ? 'bg-accent' : 'bg-fade/15'}`}>
              <span className={`absolute top-0.5 size-5 rounded-full bg-white transition-all ${toTray ? 'left-[22px]' : 'left-0.5'}`} />
            </button>
          </Row>
        </Card>
      )}
      <Card title="Мини-плеер">
        <Row label="Поверх всех окон" hint="Маленькое окно плеера остаётся над другими программами. Открыть его: кнопка в карточке мини-плеера (Ctrl+Shift+M в окне SoundQuar) или пункт в трее.">
          <Switch on={mini.onTop} label="Мини-плеер поверх всех окон" onClick={() => applyMini({ ...mini, onTop: !mini.onTop })} />
        </Row>
        <Row label={`Открывать по ${MINI_HOTKEY_TEXT} из любой программы`}
          hint={mini.hotkey && !hotkeyOk ? `${MINI_HOTKEY_TEXT} уже занято другой программой: сочетание не работает. Закройте ту программу и включите переключатель снова.` : 'Повторное нажатие закрывает мини-плеер.'}>
          <Switch on={mini.hotkey} label={`Открывать мини-плеер по ${MINI_HOTKEY_TEXT}`} onClick={() => applyMini({ ...mini, hotkey: !mini.hotkey })} />
        </Row>
        {inTauri() && <Row label="Открыть мини-плеер сейчас"><Btn onClick={() => void miniOpen().catch(() => undefined)}>Открыть</Btn></Row>}
      </Card>
      <Card title="Discord">
        <Row label="Показывать в Discord" hint="Название, автор и таймер трека в вашей активности Discord, с обложкой и кнопкой со ссылкой на трек. На паузе статус пропадает.">
          <button type="button" role="switch" aria-checked={discord.enabled} aria-label="Показывать в Discord" onClick={() => applyDiscord(!discord.enabled, discordId)}
            className={`relative h-6 w-11 rounded-full transition-colors ${discord.enabled ? 'bg-accent' : 'bg-fade/15'}`}>
            <span className={`absolute top-0.5 size-5 rounded-full bg-white transition-all ${discord.enabled ? 'left-[22px]' : 'left-0.5'}`} />
          </button>
        </Row>
        <div>
          <div className="mb-2 text-sm font-medium">Application ID</div>
          <form className="flex items-center gap-3" onSubmit={(e) => { e.preventDefault(); applyDiscord(discord.enabled, discordId); }}>
            <input value={discordId} onChange={(e) => { setDiscordId(e.target.value); setDiscordSaved(false); }} spellCheck={false} inputMode="numeric" placeholder="число из портала разработчиков Discord"
              aria-label="Application ID Discord" className="sq-search h-[38px] w-full max-w-sm px-3.5 text-sm text-ink outline-none placeholder:text-ink-3" />
            <button type="submit" className="sq-btn sq-btn-primary px-5 py-2 text-sm font-semibold">Применить</button>
          </form>
          <p className="mt-2 text-xs text-ink-3">
            {discordId.trim() && !isValidClientId(discordId) ? <span className="text-amber-500">Это не похоже на Application ID: он состоит только из цифр. </span> : null}
            {discordSaved && isValidClientId(discordId) ? 'Применено. ' : ''}
            Создай бесплатное приложение на discord.com/developers/applications (его имя будет видно в статусе), скопируй Application ID (это не секрет) и вставь сюда. Приложение Discord должно быть запущено. Данные уходят только в локальный Discord.
          </p>
        </div>
      </Card>
      <Card title="Свой CSS">
        <p className="text-xs text-ink-3">Этот CSS накладывается поверх soundcloud.com. Изменения применяются сразу. Акцентный цвет доступен как var(--cumulus-accent).</p>
        <textarea value={site.customCSS} spellCheck={false} aria-label="Свой CSS" rows={10}
          onChange={(e) => { ss.set({ customCSS: e.target.value }); customFile.save(e.target.value); }}
          className="w-full resize-y rounded-2xl border border-line bg-black/30 p-3 font-mono text-[12.5px] text-ink outline-none" />
        {inTauri() && (
          <div className="flex gap-3">
            <Btn onClick={() => { void revealFile('css').catch(() => undefined); }}>Показать в Проводнике</Btn>
          </div>
        )}
      </Card>
      {inTauri() && (
        <Card title="Дополнительно">
          <Row label="Журнал запросов API" hint="Для отладки. Записываются только пути запросов, названия параметров и полей ответа самого сайта. Значения, токены, cookies и заголовки не пишутся.">
            <Switch on={apiLog} label="Журнал запросов API" onClick={changeApiLog} />
          </Row>
          <div><Btn onClick={() => { void revealFile('log').catch(() => undefined); }}>Показать журнал в Проводнике</Btn></div>
          <Row label="Журнал запуска треков" hint="Плеер записывает в файл play-diag.txt время запуска треков, повторы, причины пропуска трека и ответ на запись истории и лайков: без адресов треков и личных данных. Пришли этот файл, если нужно разобраться.">
            <Btn onClick={() => { void revealFile('logs').catch(() => undefined); }}>Открыть папку журналов</Btn>
          </Row>
        </Card>
      )}
      <Card title="Данные">
        <Row label="Сохранённые данные" hint="Библиотека и История хранятся на этом компьютере, чтобы открываться сразу. Токены и пароли не сохраняются.">
          <Btn onClick={() => { void library.forgetSaved().then(() => setCleared(true)); }}>{cleared ? 'Очищено' : 'Очистить'}</Btn>
        </Row>
      </Card>
      <Card title="О приложении">
        <Row label="SoundQuar для Windows" hint="Версия 0.8.0. Неофициальный клиент SoundCloud: музыку играет само приложение, вход и данные аккаунта — через сайт SoundCloud. Лайки и история прослушиваний записываются в твой аккаунт.">
          {inTauri() && <Btn onClick={() => { window.location.href = '/diag.html'; }}>Диагностика</Btn>}
        </Row>
      </Card>
    </div>
  );
}

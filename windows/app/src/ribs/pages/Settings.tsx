// Settings of "На рёбрах" (Mac: Pages/Ribs/RibsSettings.swift): a skull on the left, its parts are the sections, one of them open
// at a time on the right. The choices themselves live in pages/Settings.tsx, for all the looks of the app.
import { useEffect, useId, useRef, useState, type KeyboardEvent, type ReactNode } from 'react';
import { ACCESS_ABOUT, ACCESS_MODES, type AccessMode, type AccessReport } from '../../lib/access';
import { EFFECTS, PRESETS, PRESET_IDS, hex, type PresetId } from '../../lib/design';
import { webStorage, type KeyValue } from '../../lib/store';
import { useReduceMotion } from '../../ui/LiveBackdrop';
import { PresetMiniature } from '../../ui/PresetCard';
import { useDesign } from '../../ui/design';
import { BoneSlider, BoneSwitch } from '../controls';
import { RIBS } from '../film';
import { useMoves } from '../motion';
import type { Pt } from '../pencil';
import { SEASONS } from '../season';
import { MOST, useRoom } from '../shelf';
import { place } from '../still';
import { DrawnRing, FilmPicture, FilmTitle, HandText, HangingFilm, Leaders, RibsBack, useWidth } from '../things';

/** The sections from top to bottom, each with its place on the film of the skull, 330 x 712. */
export const SECTIONS = [
  { id: 'css', title: 'Свой CSS', bone: [178, 250] }, { id: 'look', title: 'Внешний вид', bone: [222, 366] }, { id: 'updates', title: 'Обновления', bone: [263, 428] },
  { id: 'mini', title: 'Мини-плеер', bone: [190, 460] }, { id: 'discord', title: 'Discord', bone: [238, 556] }, { id: 'extra', title: 'Дополнительно', bone: [178, 634] },
] as const satisfies readonly { id: string; title: string; bone: Pt }[];
export type Section = (typeof SECTIONS)[number]['id'];
const KEY = 'sq.ribs.settings', FILM_W = 330, FILM_H = 712;
/** The section that was open last time. */
export function loadSection(kv: KeyValue): Section { try { const v = kv.get(KEY); return SECTIONS.find((s) => s.id === v)?.id ?? 'look'; } catch { return 'look'; } }

/** Everything the page can change; an entry that is missing has nothing to change here (a preview in a browser). */
export interface SettingsModel {
  hideHeader: boolean; onHideHeader: (v: boolean) => void;
  css: string; onCss: (v: string) => void; showCss?: () => void;
  checks: boolean; onChecks: (v: boolean) => void; version: string; checked: string; checking: boolean; onCheck?: () => void;
  miniTop: boolean; onMiniTop: (v: boolean) => void; miniKey: boolean; onMiniKey: (v: boolean) => void; miniKeyText: string; miniKeyWorks: boolean; openMini?: () => void;
  discord: boolean; onDiscord: (v: boolean) => void;
  access: (AccessReport & { text: string; set: (m: AccessMode) => void; restart: () => void }) | null;
  openSite: () => void; hideSite: () => void;
  volume: number; onVolume: (percent: number) => void; shuffle: boolean; onShuffle: (v: boolean) => void;
  equalizer: { on: boolean; text: string; set: (v: boolean) => void; open: () => void };
  fade?: { value: number; min: number; max: number; start: number; set: (seconds: number) => void };
  tray?: { on: boolean; set: (v: boolean) => void };
  cleared: boolean; onClear: () => void;
  logs?: { on: boolean; set: (v: boolean) => void; show: () => void; folder: () => void };
  diagnostics?: () => void;
}

/** The skull with its jaw apart, so that it can click when another section opens. */
function Skull({ k, dressed, section }: { k: number; dressed: boolean; section: Section }) {
  const jaw = useRef<HTMLDivElement>(null), last = useRef(section), { on } = useMoves(), j = place('skull-jaw');
  useEffect(() => {
    if (last.current === section) return;
    last.current = section;
    if (!on) return;
    const y = (v: number, offset: number) => ({ transform: `translateY(${v * k}px)`, offset, easing: 'ease-in-out' });
    jaw.current?.animate([y(0, 0), y(13, 0.29), y(0, 0.53), y(8, 0.79), y(0, 1)], 340);
  }, [section, on, k]);
  return (
    <div aria-hidden className="relative" style={{ width: FILM_W * k, height: FILM_H * k }}>
      <FilmPicture key={String(dressed)} names={['skull', ...(dressed ? ['skull-horns' as const] : [])]} at={FILM_W * k} />
      <div ref={jaw} className="absolute" style={{ left: j.x * k, top: j.y * k, width: j.w * k, height: j.h * k }}><FilmPicture names={['skull-jaw']} look="light" at={j.w * k} /></div>
    </div>
  );
}

/** How the film and the names stand when there are `h` points from top to bottom next to the page. */
export function skullPlan(h: number) {
  const k = Math.min(1, Math.max(0.62, (h - 23) / FILM_H)), step = Math.min(92, (h - 100) / 6.4), top = 66 * Math.min(1, step / 92);
  return { k, y: (i: number) => top + i * step };
}

function Names({ section, open, size, at, tall }: { section: Section; open: (s: Section) => void; size: number; at?: (i: number) => number; tall?: number }) {
  const list = useRef<HTMLDivElement>(null);
  const keys = (e: KeyboardEvent) => {
    const i = SECTIONS.findIndex((s) => s.id === section), to = { ArrowDown: i + 1, ArrowRight: i + 1, ArrowUp: i - 1, ArrowLeft: i - 1, Home: 0, End: SECTIONS.length - 1 }[e.key];
    if (to === undefined || !SECTIONS[to]) return;
    e.preventDefault(); e.stopPropagation(); open(SECTIONS[to].id);
    list.current?.querySelectorAll<HTMLElement>('[role=tab]')[to]?.focus();
  };
  return (
    <div ref={list} role="tablist" aria-orientation="vertical" aria-label="Разделы настроек" onKeyDown={keys}>
      {SECTIONS.map((s, i) => (
        <button key={s.id} id={`sq-tab-${s.id}`} type="button" role="tab" aria-selected={s.id === section} aria-controls="sq-settings" tabIndex={s.id === section ? 0 : -1} onClick={() => open(s.id)}
          className={`${at ? 'absolute' : 'relative flex items-center'} whitespace-nowrap`} style={at ? { left: 412, top: at(i) - 2 } : { height: tall }}>
          <span className="relative block">{s.id === section && <DrawnRing px={10} py={at ? 5 : 1} width={2.6} seed={9} />}<HandText text={s.title} size={size} className="relative" /></span>
        </button>
      ))}
    </div>
  );
}

export function RibsSettings({ m, onClose }: { m: SettingsModel; onClose: () => void }) {
  const [box, W] = useWidth<HTMLDivElement>(), w = Math.min(W, MOST), room = useRoom(box), [section, setSection] = useState<Section>(() => loadSection(webStorage())), { newYear } = useDesign();
  const open = (s: Section) => { setSection(s); try { webStorage().set(KEY, s); } catch { /* storage may be unavailable */ } };
  const page = (pw: number) => (
    <div id="sq-settings" role="tabpanel" aria-labelledby={`sq-tab-${section}`} className="min-w-0 pb-[30px]" style={{ width: pw }}>
      <div className="mt-3.5 mb-[26px] flex h-20 items-center justify-between gap-2"><h1 className="min-w-0"><HandText text="Настройки" size={pw > 560 ? 64 : 52} /></h1><div className="-mr-3"><RibsBack title="К музыке" onClick={onClose} /></div></div>
      {section === 'look' ? <Look m={m} w={pw} /> : section === 'css' ? <Css m={m} /> : section === 'updates' ? <Updates m={m} /> : section === 'mini' ? <Mini m={m} /> : section === 'discord' ? <Discord m={m} /> : <Extra m={m} narrow={pw < 560} />}
    </div>
  );
  const wide = () => {
    const { k, y } = skullPlan(room);
    return (
      <>
        <div className="sticky top-0 shrink-0" style={{ width: 644, height: Math.max(room, FILM_H * k + 9) }}>
          <HangingFilm w={FILM_W * k} h={FILM_H * k} clips={[83 * k, 253 * k]} style={{ position: 'absolute', left: 36, top: 9 }}><Skull k={k} dressed={newYear} section={section} /></HangingFilm>
          <Leaders lines={SECTIONS.map((s, i) => ({ from: [36 + s.bone[0] * k, 9 + s.bone[1] * k] as const, to: [404, y(i) + 18] as const, bend: i % 2 ? -8 : 8, red: s.id === section }))} />
          <Names section={section} open={open} size={30} at={y} />
        </div>
        {page(w - 680)}
      </>
    );
  };
  const narrow = () => {
    // a low window shows only the face
    const k = 188 / FILM_W, film = Math.min(FILM_H * k, Math.max(0, room - 256));
    return (
      <>
        <div className="sticky top-0 ml-[36px] w-[194px] shrink-0">
          {film > 70 ? <HangingFilm w={188} h={film} clips={[94]} className="mt-[9px] mb-3.5"><div style={{ marginTop: -Math.max(0, Math.min(FILM_H * k - film, 372 * k - film / 2)) }}><Skull k={k} dressed={newYear} section={section} /></div></HangingFilm> : <div className="h-3.5" />}
          <Names section={section} open={open} size={26} tall={36} />
        </div>
        <div className="w-[34px] shrink-0" />
        {page(w - 300)}
      </>
    );
  };
  return <div ref={box}>{W > 0 && room > 0 && <div className="mx-auto flex items-start" style={{ width: w }}>{w >= 1130 ? wide() : narrow()}</div>}</div>;
}

// ---- parts ----
const edge = { borderTop: `1px solid ${hex(RIBS.railEdge)}` };
/** A setting: what it is, what it does, and its control on the right, which reads the explanation out. */
function Row({ title, detail, tight = false, children }: { title: string; detail: string; tight?: boolean; children?: (id: string) => ReactNode }) {
  const id = useId();
  return (
    <div className="flex items-start justify-between gap-6" style={{ ...edge, padding: `15px 0 ${tight ? 6 : 20}px` }}>
      <div className="max-w-[440px]"><div className="text-[17.5px] leading-[1.25] font-semibold text-ink">{title}</div><p id={id} className="mt-[3px] text-[15.5px] leading-[1.3] text-ink-2">{detail}</p></div>
      {children && <div className="flex shrink-0 items-center gap-3.5 pt-1">{children(id)}</div>}
    </div>
  );
}
const Plain = ({ onClick, disabled, by, className = '', children }: { onClick?: () => void; disabled?: boolean; by?: string; className?: string; children: ReactNode }) => (
  <button type="button" onClick={onClick} disabled={disabled} aria-describedby={by} className={`sq-btn sq-btn-ghost px-[22px] py-3 text-[16px] whitespace-nowrap disabled:opacity-45 ${className}`}>{children}</button>
);
const Turn = ({ title, detail, on, set, label = title, tight }: { title: string; detail: string; on: boolean; set: (v: boolean) => void; label?: string; tight?: boolean }) => <Row title={title} detail={detail} tight={tight}>{(id) => <BoneSwitch on={on} onChange={set} label={label} describedBy={id} />}</Row>;
/** A few settings under one name, inside a section. */
const Part = ({ title, children }: { title: string; children: ReactNode }) => <section className="mb-7 last:mb-0"><div className="mb-3"><FilmTitle title={title} /></div>{children}</section>;

/** Choices side by side; the chosen one is dark. */
function Choice<T extends string>({ title, items, value, onChange }: { title: string; items: { id: T; title: string }[]; value: T; onChange: (v: T) => void }) {
  const row = useRef<HTMLDivElement>(null);
  const keys = (e: KeyboardEvent) => {
    const d = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
    if (!d) return;
    e.preventDefault(); e.stopPropagation();
    const to = (items.findIndex((i) => i.id === value) + d + items.length) % items.length;
    onChange(items[to].id); row.current?.querySelectorAll('button')[to]?.focus();
  };
  return (
    <div>
      <div className="mb-2.5"><FilmTitle title={title} /></div>
      <div ref={row} role="radiogroup" aria-label={title} onKeyDown={keys} className="flex gap-1.5">
        {items.map((i) => <button key={i.id} type="button" role="radio" aria-checked={i.id === value} tabIndex={i.id === value ? 0 : -1} onClick={() => onChange(i.id)} className={`h-10 px-[15px] text-[16px] font-semibold whitespace-nowrap ${i.id === value ? 'bg-ink text-white' : 'bg-[#d7e1e5] text-ink hover:bg-[#c9d5da]'}`}>{i.title}</button>)}
      </div>
    </div>
  );
}
/** A look of the app: its little window and its name; the chosen one is circled. */
function PresetTile({ id, width, on, pick }: { id: PresetId; width: number; on: boolean; pick: () => void }) {
  const k = width / 200;
  return (
    <button type="button" aria-pressed={on} aria-label={`Стиль: ${PRESETS[id].title}`} onClick={pick} className="group relative block text-left" style={{ width, zIndex: on ? 1 : 0 }}>
      <span className="relative block" style={{ height: 124 * k }}>
        {on && <DrawnRing px={9} py={8} width={3.2} seed={21} />}
        <span className="block origin-top-left" style={{ width: 200, height: 124, transform: `scale(${k})` }}><PresetMiniature id={id} outline={on ? '2.2px solid var(--color-accent)' : '1px solid rgba(16,32,46,.3)'} /></span>
      </span>
      <span className={`mt-[5px] block text-[16.5px] font-semibold ${on ? 'text-accent' : 'text-ink'}`}>{PRESETS[id].title}</span>
    </button>
  );
}

// ---- the sections ----
function Look({ m, w }: { m: SettingsModel; w: number }) {
  const { preset, setPreset, effects, setEffects, season, setSeason } = useDesign(), still = useReduceMotion(), n = w > 430 ? 3 : 2, tile = Math.min(220, Math.floor((w - 14 * (n - 1)) / n));
  return (
    <>
      <div className="flex flex-wrap gap-[14px]" style={{ maxWidth: tile * n + 14 * (n - 1) }}>{PRESET_IDS.map((id) => <PresetTile key={id} id={id} width={tile} on={preset === id} pick={() => setPreset(id)} />)}</div>
      <div className="flex flex-wrap gap-x-[52px] gap-y-[22px] pt-[26px]">
        <Choice title="Эффекты на фоне" items={EFFECTS} value={effects} onChange={setEffects} />
        <Choice title="Новогодний наряд" items={SEASONS} value={season} onChange={setSeason} />
      </div>
      <p className="pt-3.5 pb-5 text-[15.5px] leading-[1.3] text-ink-2">Ёлка из рёбер, гирлянда, игрушки и счёт дней. По сезону: с 1 декабря по 14 января.{still && <><br />В Windows выключены эффекты анимации, поэтому фон не двигается.</>}</p>
      <Turn title="Скрыть шапку сайта" detail="У приложения есть своя верхняя панель, шапка сайта её дублирует." on={m.hideHeader} set={m.onHideHeader} />
      <Row title="Сайт в этом стиле" detail={`Страницы soundcloud.com перекрашены под этот стиль: ${PRESETS[preset].siteBlurb}. Свой акцентный цвет действует только в «Классике»: у других стилей свои цвета.`} />
    </>
  );
}
const Css = ({ m }: { m: SettingsModel }) => (
  <>
    <p id="sq-css" className="text-[16px] leading-[1.35] text-ink-2">Этот CSS накладывается поверх soundcloud.com. Изменения применяются сразу. Акцентный цвет доступен как var(--cumulus-accent).</p>
    <textarea value={m.css} onChange={(e) => m.onCss(e.target.value)} spellCheck={false} aria-label="Свой CSS" aria-describedby="sq-css" className="sq-well mt-4 block h-[300px] w-full resize-y p-3 font-mono text-[13px] text-ink outline-none focus-visible:border-ink" />
    {m.showCss && <Plain onClick={m.showCss} className="mt-2.5 -ml-[22px]">Показать в Проводнике</Plain>}
  </>
);
const Updates = ({ m }: { m: SettingsModel }) => (
  <>
    <Turn title="Проверять обновления" detail="Раз в несколько часов SoundQuar смотрит, вышла ли новая версия. Тогда в окне появится карточка, а если окна не видно, придёт уведомление. Ставится обновление только по нажатию, после проверки цифровой подписи. Запрос идёт к странице релизов SoundQuar на GitHub, без данных о тебе." on={m.checks} set={m.onChecks} />
    <Row title={`Версия ${m.version}`} detail={m.checked}>{(id) => <Plain onClick={m.onCheck} disabled={!m.onCheck || m.checking} by={id} className="-mt-2 -mr-[22px]">Проверить сейчас</Plain>}</Row>
  </>
);
const Mini = ({ m }: { m: SettingsModel }) => (
  <>
    <Turn title="Поверх всех окон" detail="Маленькое окно плеера остаётся над другими программами. Открыть его: кнопка в карточке мини-плеера (Ctrl+Shift+M в окне SoundQuar) или пункт в трее." label="Мини-плеер поверх всех окон" on={m.miniTop} set={m.onMiniTop} />
    <Turn title={`Открывать по ${m.miniKeyText} из любой программы`} label={`Открывать мини-плеер по ${m.miniKeyText}`} on={m.miniKey} set={m.onMiniKey}
      detail={m.miniKeyWorks ? 'Повторное нажатие закрывает мини-плеер.' : `${m.miniKeyText} уже занято другой программой: сочетание не работает. Закройте ту программу и включите переключатель снова.`} />
    {m.openMini && <Plain onClick={m.openMini} className="-ml-[22px]">Открыть мини-плеер</Plain>}
  </>
);
const Discord = ({ m }: { m: SettingsModel }) => <Turn title="Показывать в Discord" detail="Название, автор, обложка и таймер трека в твоей активности Discord: «Слушает SoundQuar», с кнопкой со ссылкой на трек. Нужно, чтобы приложение Discord было запущено на этом компьютере и показ активности был включён в настройках самого Discord. На паузе статус пропадает, после выключения убирается сразу. Данные уходят только в Discord на этом компьютере." on={m.discord} set={m.onDiscord} />;

function Extra({ m, narrow }: { m: SettingsModel; narrow: boolean }) {
  const long = narrow ? 104 : 150, f = m.fade;
  return (
    <>
      <Part title="Аккаунт">
        <Row title="Вход в SoundCloud" detail="Откроется окно сайта: войди в аккаунт, потом закрой его. Музыку играет само приложение, окно сайта ей не нужно.">{(id) => <button type="button" onClick={m.openSite} aria-describedby={id} className="sq-btn sq-btn-primary px-[22px] py-3 text-[16px] whitespace-nowrap">Открыть сайт</button>}</Row>
        <Row title="Окно сайта" detail="Спрятать его, если оно осталось открытым.">{(id) => <Plain onClick={m.hideSite} by={id} className="-mt-2 -mr-[22px]">Спрятать</Plain>}</Row>
      </Part>
      {m.access && (
        <section className="mb-7">
          <Choice title="Доступ к SoundCloud" items={[...ACCESS_MODES]} value={m.access.mode} onChange={m.access.set} />
          <p className="pt-3 pb-3.5 text-[15.5px] leading-[1.3] text-ink-2">{ACCESS_ABOUT}</p>
          <div className="flex items-start justify-between gap-6" style={{ ...edge, padding: '15px 0 6px' }}>
            <p role="status" className="max-w-[440px] text-[16px] leading-[1.3] text-ink">{m.access.text}</p>
            {m.access.pending && <Plain onClick={m.access.restart} className="-mt-2 -mr-[22px]">Перезапустить</Plain>}
          </div>
        </section>
      )}
      <Part title="Воспроизведение">
        <Row title="Громкость" detail="Громкость SoundQuar. Общую громкость Windows она не меняет.">{() => <><BoneSlider value={m.volume} min={0} max={100} width={long} label="Громкость" text={`${m.volume}%`} onChange={m.onVolume} /><span className="w-11 text-[16px] tabular-nums text-ink">{m.volume}%</span></>}</Row>
        <Turn title="Перемешивание" detail="По умолчанию выключено: плейлист играет по порядку." on={m.shuffle} set={m.onShuffle} />
        <Row title="Эквалайзер" detail={m.equalizer.text}>{(id) => <><Plain onClick={m.equalizer.open} by={id} className="-my-2">Открыть</Plain><BoneSwitch on={m.equalizer.on} onChange={m.equalizer.set} label="Эквалайзер" describedBy={id} /></>}</Row>
        {f && <Row title="Плавный переход между треками" detail="Конец одного трека плавно сменяется началом следующего. Не применяется, если трек короткий, он последний в очереди или адрес следующего ещё не получен: тогда трек просто заканчивается.">
          {(id) => <>{f.value > 0 && <><BoneSlider value={f.value} min={f.min} max={f.max} width={narrow ? 90 : 130} label="Длительность перехода, секунд" text={`${f.value} с`} onChange={f.set} /><span className="w-[34px] text-[16px] tabular-nums text-ink">{f.value} с</span></>}<BoneSwitch on={f.value > 0} onChange={(v) => f.set(v ? f.start : 0)} label="Плавный переход между треками" describedBy={id} /></>}
        </Row>}
      </Part>
      {m.tray && <Part title="Окно"><Turn title="Закрытие окна сворачивает в трей" detail="Музыка продолжает играть, управлять можно из значка в области уведомлений. Выключено: закрытие окна завершает приложение." on={m.tray.on} set={m.tray.set} /></Part>}
      <Part title="Данные"><Row title="Сохранённые данные" detail="Библиотека и История хранятся на этом компьютере, чтобы открываться сразу. Токены и пароли не сохраняются.">{(id) => <Plain onClick={m.onClear} disabled={m.cleared} by={id} className="-mt-2 -mr-[22px]">{m.cleared ? 'Очищено' : 'Очистить'}</Plain>}</Row></Part>
      {m.logs && <Part title="Журналы">
        <Turn title="Журнал запросов API" detail="Для отладки. Записываются только пути запросов, названия параметров и полей ответа самого сайта. Значения, токены, cookies и заголовки не пишутся." on={m.logs.on} set={m.logs.set} tight />
        <Plain onClick={m.logs.show} className="mb-3 -ml-[22px]">Показать журнал в Проводнике</Plain>
        <Row title="Журнал запуска треков" detail="Плеер записывает в файл play-diag.txt время запуска треков, повторы, причины пропуска трека и ответ на запись истории и лайков: без адресов треков и личных данных. Пришли этот файл, если нужно разобраться.">{(id) => <Plain onClick={m.logs!.folder} by={id} className="-mt-2 -mr-[22px]">Открыть папку</Plain>}</Row>
      </Part>}
      <Part title="О приложении"><Row title="SoundQuar для Windows" detail={`Версия ${m.version}. Неофициальный клиент SoundCloud: музыку играет само приложение, вход и данные аккаунта — через сайт SoundCloud. Лайки и история прослушиваний записываются в твой аккаунт.`}>{m.diagnostics && ((id) => <Plain onClick={m.diagnostics} by={id} className="-mt-2 -mr-[22px]">Диагностика</Plain>)}</Row></Part>
    </>
  );
}

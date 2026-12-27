// The equalizer (0.16.0; Mac: Shell/EqualizerPanel.swift): presets on the left, ten sliders on the right with the sound's real curve
// through them. It takes the queue's place above the player bar; over the big screen it stands in the corner.
import { useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from 'react';
import { AnimatePresence, motion, useReducedMotion } from 'motion/react';
import { NAME_LENGTH, OWN_MOST, READY, chosenOwn, eq, firstLetters, isChanged, isFull, isUnsaved, noteOf, titleOf, type EqualizerModel, type Own } from '../lib/equalizer';
import { BoneSwitch } from '../ribs/controls';
import { DrawnRing, FilmClip } from '../ribs/things';
import { QUEUE_PLACE } from '../ribs/Queue';
import { EqualizerBoard, inkOf } from './EqualizerBoard';
import { useDesign } from './design';
import * as I from './icons';

export const useEqualizer = (m: EqualizerModel) => useSyncExternalStore(m.subscribe, m.getView);

/** Its button in the player bar: lit while the equalizer is on. */
export function EqualizerButton({ model }: { model: EqualizerModel }) {
  const { settings: s, open } = useEqualizer(model), on = s.on;
  return (
    <motion.button type="button" whileTap={{ scale: 0.9 }} onClick={model.toggle} aria-label={`Эквалайзер: ${on ? titleOf(s) : 'выключен'}`} aria-expanded={open} title={on ? `Эквалайзер: ${titleOf(s)} (Ctrl+Shift+E)` : 'Эквалайзер (Ctrl+Shift+E)'}
      className={`sq-nav relative grid size-[34px] place-items-center rounded-full transition-colors ${on ? 'text-accent' : open ? 'text-ink' : 'text-ink-2 hover:text-ink'} hover:bg-fade/5`}>
      <I.Sliders size={17} />
      {on && <span aria-hidden className="absolute bottom-0.5 left-1/2 size-1 -translate-x-1/2 rounded-full bg-current" />}
    </motion.button>
  );
}

/** Its place in the window. `over`: on the big screen, which has no player bar. */
export function EqualizerSlot({ model, bar, over = false }: { model: EqualizerModel; bar: boolean; over?: boolean }) {
  const { open } = useEqualizer(model), film = useDesign().preset === 'ribs', still = useReducedMotion();
  const place = over ? { top: 60, right: 24, bottom: 24, zIndex: 35 } : { top: 64, right: film ? QUEUE_PLACE.right : 22, bottom: !bar ? 24 : film ? QUEUE_PLACE.bottom : 150, zIndex: 20 };
  return (
    <AnimatePresence>
      {open && (
        <motion.div key="equalizer" initial={still ? { opacity: 0 } : { opacity: 0, x: 40 }} animate={{ opacity: 1, x: 0 }} exit={still ? { opacity: 0 } : { opacity: 0, x: 40 }} transition={{ type: 'spring', stiffness: 322, damping: 32 }}
          className="pointer-events-none absolute flex w-[min(664px,calc(100%-44px))] items-end" style={place}>
          <EqualizerPanel model={model} />
        </motion.div>
      )}
    </AnimatePresence>
  );
}

/** A small button with words, as "Очистить следующее" in the queue. */
function Small({ children, help, onClick, disabled }: { children: ReactNode; help: string; onClick: () => void; disabled?: boolean }) {
  const film = useDesign().preset === 'ribs';
  return (
    <button type="button" title={help} disabled={disabled} onClick={onClick}
      className={`shrink-0 whitespace-nowrap disabled:opacity-45 ${film ? 'sq-film-btn h-8 px-2 text-[15.5px] font-semibold' : 'rounded-full px-2.5 py-1 text-xs text-ink-2 enabled:hover:bg-fade/10 enabled:hover:text-ink'}`}>{children}</button>
  );
}

/** A field for a preset's name; it takes the keyboard at once. */
function NameField({ prompt, start = '', onDone }: { prompt: string; start?: string; onDone: (name: string) => void }) {
  const ref = useRef<HTMLInputElement>(null), film = useDesign().preset === 'ribs';
  useEffect(() => { ref.current?.focus({ preventScroll: true }); ref.current?.select(); }, []);
  return (
    <form className="min-w-0 flex-1" onSubmit={(e) => { e.preventDefault(); onDone(ref.current?.value ?? ''); }}>
      <input ref={ref} type="text" defaultValue={start} placeholder={prompt} aria-label={prompt} spellCheck={false} autoComplete="off" data-eq-name
        onInput={(e) => { const el = e.currentTarget, v = firstLetters(el.value, NAME_LENGTH); if (v !== el.value) el.value = v; }}
        className={`sq-eq-field h-7 w-full border-[1.5px] px-2 outline-none ${film ? 'text-[16px]' : 'text-[13px]'}`} />
    </form>
  );
}

const sketch = (g: number[]) => `M${g.map((v, i) => `${(0.7 + (i / 9) * 25.6).toFixed(1)} ${(6.5 - (v / 7) * 6.5).toFixed(1)}`).join('L')}`;

/** One preset of the list: its name and a small drawing of what it does. */
function Line({ name, gains, active, dim, onPick, rename, remove }: { name: string; gains: number[]; active: boolean; /** the equalizer is off: the chosen one is not heard */ dim: boolean; onPick: () => void; rename?: () => void; remove?: () => void }) {
  const film = useDesign().preset === 'ribs';
  return (
    <div className="sq-eq-line group relative flex shrink-0 items-center" data-active={(active && !dim) || undefined} data-chosen={active || undefined}>
      {film && active && <span aria-hidden className="absolute inset-0" style={{ opacity: dim ? 0.45 : 1 }}><DrawnRing px={3} py={1} width={2.4} seed={23} /></span>}
      <button type="button" aria-pressed={active} title={name} onClick={onPick} className={`relative flex h-full min-w-0 flex-1 items-center gap-1.5 pl-2.5 text-left ${rename ? 'pr-2.5 group-focus-within:pr-0 group-hover:pr-0' : 'pr-2.5'}`}>
        <span className="min-w-0 flex-1 truncate">{name}</span>
        <svg aria-hidden width="27" height="13" className={`shrink-0 overflow-visible ${rename ? 'group-focus-within:hidden group-hover:hidden' : ''}`}><path d={sketch(gains)} fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" strokeLinejoin="round" opacity={active ? 0.95 : 0.5} /></svg>
      </button>
      {rename && remove && (
        <span className="relative hidden shrink-0 pr-1.5 group-focus-within:flex group-hover:flex">
          <button type="button" aria-label={`Переименовать: ${name}`} title="Переименовать" onClick={rename} className="grid h-6 w-5 place-items-center opacity-70 hover:opacity-100"><I.Pencil size={13} /></button>
          <button type="button" aria-label={`Удалить: ${name}`} title="Удалить" onClick={remove} className="grid h-6 w-5 place-items-center opacity-70 hover:opacity-100"><I.Trash size={13} /></button>
        </span>
      )}
    </div>
  );
}

export function EqualizerPanel({ model }: { model: EqualizerModel }) {
  const v = useEqualizer(model), s = v.settings, { preset } = useDesign(), ink = inkOf(preset), film = preset === 'ribs';
  const [naming, setNaming] = useState<string | null>(null);              // '' : a new preset; otherwise the id of the one that is renamed
  const [asking, setAsking] = useState<string | null>(null);              // the own preset that is about to be deleted
  const list = useRef<HTMLDivElement>(null), changed = isChanged(s), full = isFull(s);

  // Esc first leaves what is being typed or asked
  const leave = () => { if (naming !== null) setNaming(null); else if (asking !== null) setAsking(null); else model.close(); };
  const leaveNow = useRef(leave);
  leaveNow.current = leave;
  useEffect(() => {
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape' && !e.defaultPrevented && !e.isComposing) { e.preventDefault(); leaveNow.current(); } };
    window.addEventListener('keydown', esc);
    return () => window.removeEventListener('keydown', esc);
  }, []);
  // the chosen own preset is in sight when the panel opens and when a new one is saved
  const count = s.own.length, was = useRef(-1);
  useEffect(() => {
    if (count > was.current && chosenOwn(model.getView().settings)) list.current?.querySelector('[data-own] [data-chosen]')?.scrollIntoView({ block: 'nearest', behavior: was.current < 0 ? 'auto' : 'smooth' });
    was.current = count;
  }, [count, model]);

  const own = (o: Own) => {
    if (naming === o.id) return <div key={o.id} className="flex py-px"><NameField prompt="Название" start={o.name} onDone={(n) => { model.change(eq.rename(o.id, n)); setNaming(null); }} /></div>;
    if (asking === o.id) return (
      <div key={o.id} role="alertdialog" aria-label={`Удалить набор «${o.name}»?`} className="sq-eq-line flex shrink-0 items-center gap-0.5 pl-2.5">
        <span className="min-w-0 flex-1 truncate" style={{ color: ink.text }}>Удалить?</span>
        <Small help={`Удалить набор «${o.name}»`} onClick={() => { setAsking(null); model.change(eq.remove(o.id)); }}>Да</Small>
        <Small help="Оставить" onClick={() => setAsking(null)}>Нет</Small>
      </div>
    );
    return <Line key={o.id} name={o.name} gains={o.gains} active={s.chosen === o.id} dim={!s.on} onPick={() => model.change(eq.choose(o.id))}
      rename={() => { setAsking(null); setNaming(o.id); }} remove={() => { setNaming(null); setAsking(o.id); }} />;
  };

  return (
    <section aria-label="Эквалайзер" className={`sq-eq pointer-events-auto relative flex w-full flex-col ${film ? 'sq-queue-film mt-[9px]' : 'sq-panel sq-solid'}`} style={{ height: `min(404px, 100%)`, color: ink.text }}>
      {film && <>
        <span aria-hidden className="sq-film-shadow absolute inset-0 rounded-[6px]" style={{ background: 'linear-gradient(90deg, #071220, #0c1d2e 30%, #0a1826)' }} />
        {['14.5%', '78.3%'].map((x) => <FilmClip key={x} style={{ left: x, top: -7 }} />)}
      </>}
      <header className={`relative flex shrink-0 items-center gap-3 pr-2.5 ${film ? 'h-[58px] pl-6' : 'h-[52px] pl-[18px]'}`}>
        <h2 className={`shrink-0 whitespace-nowrap ${film ? 'text-[24px] font-semibold' : 'text-[17px] font-bold'} ${preset === 'gothic' ? 'uppercase' : ''}`} style={{ fontFamily: film ? undefined : 'var(--font-display)' }}>Эквалайзер</h2>
        <span className={`min-w-0 flex-1 truncate ${film ? 'pt-1 text-[16px]' : 'pt-0.5 text-[12.5px]'}`} style={{ color: ink.soft }}>{s.on ? titleOf(s) : 'Выключен'}</span>
        {film ? <BoneSwitch on={s.on} onChange={(on) => model.change(eq.turn(on))} label="Эквалайзер" />
          : <button type="button" role="switch" aria-checked={s.on} aria-label="Эквалайзер" onClick={() => model.change(eq.turn(!s.on))} className={`relative h-5 w-9 shrink-0 rounded-full transition-colors ${s.on ? 'bg-accent' : 'bg-fade/15'}`}>
            <span className={`absolute top-0.5 size-4 rounded-full bg-white shadow-[0_1px_2px_rgba(0,0,0,.3)] transition-[left] ${s.on ? 'left-[18px]' : 'left-0.5'}`} />
          </button>}
        <button type="button" aria-label="Закрыть эквалайзер (Esc)" title="Закрыть (Esc)" onClick={leave} className={film ? 'sq-film-btn grid h-8 w-[30px] shrink-0 place-items-center' : 'grid size-7 shrink-0 place-items-center rounded-full text-ink-2 hover:bg-fade/10 hover:text-ink'}><I.Close size={15} /></button>
      </header>
      <div className="relative flex min-h-0 flex-1">
        <div ref={list} className={`sq-eq-list flex shrink-0 flex-col gap-px overflow-y-auto pt-[5px] pr-2 pb-6 ${film ? 'w-[228px] pl-3.5' : 'w-[212px] pl-2.5'}`}>
          {READY.map((p) => <Line key={p.key} name={p.name} gains={p.gains} active={s.chosen === p.key} dim={!s.on} onPick={() => model.change(eq.choose(p.key))} />)}
          {count > 0 && <>
            <h3 className={`shrink-0 px-2.5 pt-2.5 pb-[3px] ${film ? 'text-[15px]' : preset === 'gothic' ? 'font-label text-[10.5px] uppercase' : 'text-[11.5px] font-semibold'}`} style={{ color: ink.faint }}>Мои</h3>
            <div data-own className="contents">{s.own.map(own)}</div>
          </>}
        </div>
        <div className="flex min-w-0 flex-1 flex-col gap-2 pr-[18px] pb-3.5 pl-3">
          <EqualizerBoard gains={s.gains} on={s.on} move={(i, g, done) => model.change(g === null ? (x) => x : eq.move(i, g), done)} />
          <div className="flex h-8 shrink-0 items-center gap-2">
            {naming === '' ? <>
              <NameField prompt="Название набора" onDone={(n) => { model.change(eq.save(n)); setNaming(null); }} />
              <Small help="Сохранить набор" onClick={() => { model.change(eq.save(list.current?.closest('section')?.querySelector<HTMLInputElement>('[data-eq-name]')?.value ?? '')); setNaming(null); }}>Сохранить</Small>
              <Small help="Не сохранять" onClick={() => setNaming(null)}>Отмена</Small>
            </> : <>
              <p role="status" className={`min-w-0 flex-1 ${film ? 'text-[15px] leading-4' : 'text-[11.5px] leading-[15px]'}`} style={{ color: ink.soft }}>{noteOf(v)}</p>
              {changed && <Small help={`Запомнить изменения в наборе «${chosenOwn(s)?.name ?? ''}»`} onClick={() => model.change(eq.overwrite())}>Сохранить</Small>}
              {isUnsaved(s) && <Small disabled={full} help={full ? `Уже ${OWN_MOST} своих наборов: удалите лишний` : 'Сохранить ползунки под своим названием'} onClick={() => { setAsking(null); setNaming(''); }}>{changed ? 'Как новый' : 'Сохранить набор'}</Small>}
            </>}
          </div>
        </div>
      </div>
    </section>
  );
}

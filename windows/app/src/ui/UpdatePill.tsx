import { useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { AnimatePresence, motion } from 'motion/react';
import type { UpdateModel } from '../lib/update';
import * as I from './icons';

/** "Доступно обновление X.Y.Z" in the top bar (Mac: Shell/UpdatePill.swift). Shown only when a newer version is on offer.
 *  Its panel: what is new, "Обновить", the download's progress, an error with "Повторить". If music is playing, it first
 *  says that the music will stop and the app will restart. Nothing is installed without pressing the button. */
export function UpdatePill({ updates, isPlaying }: { updates: UpdateModel; isPlaying: () => boolean }) {
  const u = useSyncExternalStore(updates.subscribe, updates.getView);
  const [open, setOpen] = useState(false);
  const [confirm, setConfirm] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const away = (e: PointerEvent) => { if (!box.current?.contains(e.target as Node)) setOpen(false); };
    const esc = (e: KeyboardEvent) => { if (e.key === 'Escape') { e.stopImmediatePropagation(); setOpen(false); } };
    document.addEventListener('pointerdown', away, true);
    window.addEventListener('keydown', esc, true);
    return () => { document.removeEventListener('pointerdown', away, true); window.removeEventListener('keydown', esc, true); };
  }, [open]);
  useEffect(() => { if (!open) setConfirm(false); }, [open]);
  if (!u.offer) return null;

  const ph = u.phase;
  const busy = ph.kind === 'downloading' || ph.kind === 'installing';
  const title = ph.kind === 'downloading' ? (ph.fraction === null ? 'Загрузка обновления…' : `Загрузка ${Math.round(ph.fraction * 100)}%`)
    : ph.kind === 'installing' ? 'Установка…'
    : ph.kind === 'failed' ? 'Обновление не удалось'
    : `Доступно обновление ${u.offer.version}`;
  const go = () => {
    if (!confirm && isPlaying()) { setConfirm(true); return; }
    setConfirm(false);
    void updates.install();
  };

  return (
    <div ref={box} className="relative shrink-0">
      <button type="button" onClick={() => setOpen((o) => !o)} aria-haspopup="dialog" aria-expanded={open} title={title}
        className="sq-update flex h-[30px] items-center gap-1.5 rounded-full bg-accent px-3 text-[12.5px] font-semibold whitespace-nowrap text-on-accent shadow-[0_6px_16px_color-mix(in_srgb,var(--color-accent)_35%,transparent)] transition-transform hover:scale-[1.03]">
        <I.Download size={14} />
        <span>{title}</span>
      </button>
      <AnimatePresence>
        {open && (
          <motion.div role="dialog" aria-label={`Обновление ${u.offer.version}`} initial={{ opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.14 }}
            className="absolute top-full right-0 z-50 mt-2 w-[340px] max-w-[calc(100vw-48px)] rounded-xl border border-line bg-surface p-4 text-sm shadow-[0_10px_30px_rgba(0,0,0,.35)]">
            <div className="font-semibold">SoundQuar {u.offer.version}</div>
            <div className="mt-0.5 text-xs text-ink-3">Сейчас установлена версия {u.current}</div>
            {u.offer.notes.trim() && (
              <div className="mt-3 max-h-[220px] overflow-y-auto text-[12.5px] leading-relaxed whitespace-pre-wrap text-ink-2 select-text">{u.offer.notes.trim()}</div>
            )}
            {ph.kind === 'downloading' && (
              <div className="mt-4" role="progressbar" aria-label="Загрузка обновления" aria-valuemin={0} aria-valuemax={100} aria-valuenow={ph.fraction === null ? undefined : Math.round(ph.fraction * 100)}>
                <div className="h-1.5 overflow-hidden rounded-full bg-fade/10">
                  <div className={`h-full rounded-full bg-accent transition-[width] ${ph.fraction === null ? 'w-1/3 animate-pulse' : ''}`} style={ph.fraction === null ? undefined : { width: `${Math.max(2, ph.fraction * 100)}%` }} />
                </div>
                <div className="mt-1.5 text-xs text-ink-3">Загрузка и проверка подписи…</div>
              </div>
            )}
            {ph.kind === 'installing' && <div className="mt-4 text-xs text-ink-3">Подпись проверена. Запускается установщик, SoundQuar перезапустится.</div>}
            {ph.kind === 'failed' && <div className="mt-4 rounded-lg bg-red-500/15 p-2.5 text-xs text-ink" role="alert">{ph.message}</div>}
            {confirm && !busy && <div className="mt-4 text-xs text-ink-2">Музыка остановится, приложение перезапустится.</div>}
            {!busy && (
              <div className="mt-4 flex flex-wrap justify-end gap-2">
                {confirm && <button type="button" className="sq-btn sq-btn-ghost px-4 py-2 text-sm" onClick={() => setConfirm(false)}>Отмена</button>}
                <button type="button" className="sq-btn sq-btn-primary px-4 py-2 text-sm" onClick={go}>
                  {confirm ? 'Обновить и перезапустить' : ph.kind === 'failed' ? 'Повторить' : 'Обновить'}
                </button>
              </div>
            )}
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

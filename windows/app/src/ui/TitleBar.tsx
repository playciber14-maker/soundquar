import { useEffect, useState } from 'react';

type Win = { minimize(): Promise<unknown>; toggleMaximize(): Promise<unknown>; close(): Promise<unknown>; isMaximized(): Promise<boolean>; onResized(cb: () => void): Promise<() => void> };

/** The window's own title bar (the system one is off): dark like the app, with the usual three buttons on the right.
 *  The empty part drags the window; a double click on it maximizes. Only inside the real app. */
export function TitleBar() {
  const [win, setWin] = useState<Win | null>(null);
  const [max, setMax] = useState(false);
  useEffect(() => {
    let off: (() => void) | undefined, dead = false;
    import('@tauri-apps/api/window').then(async ({ getCurrentWindow }) => {
      const w = getCurrentWindow() as unknown as Win;
      if (dead) return;
      setWin(w);
      const sync = () => { void w.isMaximized().then((m) => { if (!dead) setMax(m); }).catch(() => undefined); };
      sync();
      off = await w.onResized(sync);
      if (dead) off();
    }).catch(() => undefined);
    return () => { dead = true; off?.(); };
  }, []);
  const btn = 'grid h-8 w-[46px] place-items-center text-ink-2 transition-colors hover:text-ink';
  return (
    <div data-tauri-drag-region className="sq-titlebar flex h-8 shrink-0 select-none items-center bg-gradient-to-r from-side-top from-[72px] to-content-top">
      <div data-tauri-drag-region className="pointer-events-none flex-1" />
      <button type="button" aria-label="Свернуть" title="Свернуть" onClick={() => void win?.minimize()} className={`${btn} hover:bg-fade/10`}>
        <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1"><path d="M0 5.5h10" /></svg>
      </button>
      <button type="button" aria-label={max ? 'Восстановить' : 'Развернуть'} title={max ? 'Восстановить' : 'Развернуть'} onClick={() => void win?.toggleMaximize()} className={`${btn} hover:bg-fade/10`}>
        {max
          ? <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1"><path d="M2.5 2.5V.5h7v7h-2M.5 2.5h7v7h-7z" /></svg>
          : <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1"><path d="M.5.5h9v9h-9z" /></svg>}
      </button>
      <button type="button" aria-label="Закрыть" title="Закрыть" onClick={() => void win?.close()} className={`${btn} hover:bg-[#e81123] hover:text-white`}>
        <svg width="10" height="10" viewBox="0 0 10 10" fill="none" stroke="currentColor" strokeWidth="1"><path d="M0 0l10 10M10 0L0 10" /></svg>
      </button>
    </div>
  );
}

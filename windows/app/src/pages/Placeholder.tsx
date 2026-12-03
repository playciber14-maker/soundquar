import type { Page } from '../ui/nav';
import { PAGE_TITLES, SITE_PATHS } from '../ui/nav';
import { siteOpen } from '../lib/tauri';

const WHEN: Record<string, string> = {
  home: 'Главная появится в следующем шаге этапа W3.', catalog: '',
  library: '', history: '',
};

export function Placeholder({ page }: { page: Exclude<Page, 'settings'> }) {
  return (
    <div className="px-8 py-6">
      <h1 className="text-3xl font-bold tracking-tight">{PAGE_TITLES[page]}</h1>
      <p className="mt-3 max-w-md text-ink-2">{WHEN[page]} Пока эту страницу можно открыть на сайте, музыка при этом продолжит играть.</p>
      <button type="button" onClick={() => siteOpen(SITE_PATHS[page])}
        className="sq-btn sq-btn-primary mt-6 px-5 py-2.5 text-sm font-semibold transition-transform">
        Открыть на сайте
      </button>
    </div>
  );
}

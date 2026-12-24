// Russian word forms after a number (Mac: Plural in Pages/RibsTable.swift).
export function form(n: number, one: string, few: string, many: string): string {
  const a = n % 100, b = n % 10;
  return a >= 11 && a <= 14 ? many : b === 1 ? one : b >= 2 && b <= 4 ? few : many;
}
export const days = (n: number) => form(n, 'день', 'дня', 'дней');
export const daysText = (n: number) => `${n} ${days(n)}`;
export const plays = (n: number) => form(n, 'прослушивание', 'прослушивания', 'прослушиваний');
export const tracks = (n: number) => form(n, 'трек', 'трека', 'треков');
/** How long ago, in words: "сейчас", "5 часов", "вчера", "3 дня", "неделя", "2 недели", "месяц". */
export function ago(at: number | null | undefined, now: number): string {
  if (!at) return '';
  const h = Math.floor(Math.max(0, now - at) / 3_600_000), d = Math.floor(h / 24);
  if (h < 1) return 'сейчас';
  if (d < 1) return `${h} ${form(h, 'час', 'часа', 'часов')}`;
  if (d === 1) return 'вчера';
  if (d < 7) return daysText(d);
  if (d < 30) { const w = Math.floor(d / 7); return d < 14 ? 'неделя' : `${w} ${form(w, 'неделя', 'недели', 'недель')}`; }
  const m = Math.floor(d / 30);
  return d < 60 ? 'месяц' : `${m} ${form(m, 'месяц', 'месяца', 'месяцев')}`;
}

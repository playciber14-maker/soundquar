// History of "На рёбрах", "История болезни" (Mac: Pages/Ribs/RibsHistory.swift): one long film down the page, every play is a rib,
// the days are its groups of ribs. In the New Year's days a bulb of the garland hangs on every rib.
import { useMemo, type CSSProperties } from 'react';
import type { LibraryModel, LibraryView } from '../../lib/library';
import { clockTime, type HistoryDay, type HistoryEntry, type Track } from '../../lib/models';
import { formatTime } from '../../lib/player';
import { siteOpen } from '../../lib/tauri';
import { useDesign } from '../../ui/design';
import * as I from '../../ui/icons';
import { RibsTrackRow } from '../cards';
import { Bulb } from '../motion';
import { form } from '../plural';
import { frame, useSpan } from '../shelf';
import { develop, keyOf, place, spineTile, type Name } from '../still';
import { FilmClip, HandText, RibsSync, SmallPrint, Words, useUrl, useWidth } from '../things';

/** Where the spine lies on a film of this width and how long the ribs get: a narrow film shows less of the left side. */
export interface Spine { width: number; x: number; k: number }
export const spineOf = (width: number): Spine => ({ width, x: width >= 300 ? 96 : 44, k: width >= 300 ? 1 : 0.71 });
/** The end of a rib, from the top left corner of its row. */
export const ribEnd = (s: Spine, share: number): [number, number] => [s.x + 178 * s.k * share, 26 + 11.4];
/** How long the rib of play `j` of `n` in one day is: a chest, narrow at both ends; a short day only grows. */
export const ribShare = (j: number, n: number): number => (n < 3 ? 0.72 + 0.1 * j : 0.56 + 0.44 * Math.sin((Math.PI * (j + 0.9)) / (n + 0.8)));

const HEAD = 118, DAY = 68, PLAY = 52, FOOT = 58;
/** One piece of the film with its words: the day's name or a play. `at`: its number among all plays, `next`: the rib its wire goes to. */
export type Piece = { kind: 'day'; key: string; title: string; count: number; first: boolean } | { kind: 'play'; key: string; entry: HistoryEntry; at: number; share: number; next: { share: number; down: number } | null; end: boolean; ring: boolean };
export function pieces(days: HistoryDay[], playing: (t: Track) => boolean = () => false): Piece[] {
  const out: Piece[] = [];
  let k = 0, ringed = false;
  days.forEach((day, d) => {
    const n = day.entries.length;
    out.push({ kind: 'day', key: `day ${day.title}`, title: day.title, count: n, first: d === 0 });
    day.entries.forEach((entry, j) => {
      const next = j + 1 < n ? { share: ribShare(j + 1, n), down: PLAY } : d + 1 < days.length ? { share: ribShare(0, days[d + 1].entries.length), down: PLAY + DAY } : null;
      const ring = !ringed && playing(entry.track);
      if (ring) ringed = true;
      out.push({ kind: 'play', key: `${entry.track.id}-${entry.playedAt}-${k}`, entry, at: k, share: ribShare(j, n), next, end: j === n - 1, ring });
      k++;
    });
  });
  return out;
}
/** Where every piece starts, and the end of the last one. */
export const topsOf = (p: Piece[]): number[] => { const t = [0]; for (const x of p) t.push(t[t.length - 1] + (x.kind === 'day' ? DAY : PLAY)); return t; };

/** A bone laid over the film. */
function Bone({ name, style }: { name: Name; style: CSSProperties }) {
  const url = useUrl(keyOf([name], 'film', 'light'), () => develop([name], 'film', 'light'));
  return url ? <img alt="" aria-hidden draggable={false} src={url} className="pointer-events-none absolute max-w-none" style={style} /> : null;
}
/** Small vertebrae between the days. */
function Vertebrae({ s, at }: { s: Spine; at: number[] }) {
  const p = place('spine');
  return <>{at.map((y) => <Bone key={y} name="spine" style={{ left: s.x - 96 + p.x, top: y - p.h / 2, width: p.w, height: p.h }} />)}</>;
}
/** A play: its vertebra with both ribs and, in the New Year's days, a bulb of the garland on the end. */
function Rib({ s, share, end, next, bulb }: { s: Spine; share: number; end: boolean; next: { share: number; down: number } | null; bulb: number | null }) {
  const l: Name = end ? 'row-l-end' : 'row-l', r: Name = end ? 'row-r-end' : 'row-r', a = place(l), b = place(r), k = s.k * share, [x, y] = ribEnd(s, share);
  const wire = () => { const x1 = ribEnd(s, next!.share)[0], y0 = y + 2, y1 = y + next!.down + 2; return `M${x} ${y0}C${x - 26} ${y0 + (y1 - y0) * 0.45} ${x1 - 26} ${y0 + (y1 - y0) * 0.6} ${x1} ${y1}`; };
  return (
    <>
      <Bone name={l} style={{ left: a.x - 96 + s.x, top: a.y - 14, width: a.w, height: a.h }} />
      <Bone name={r} style={{ left: s.x + (b.x - 96) * k, top: b.y - 14, width: b.w * k, height: b.h }} />
      {bulb !== null && next && <svg aria-hidden className="pointer-events-none absolute inset-0 size-full overflow-visible"><path d={wire()} fill="none" stroke="#04101c" strokeWidth="1.700" /></svg>}
      {bulb !== null && <Bulb index={bulb} x={x} y={y + 9} />}
    </>
  );
}
/** The strip of the film next to a piece: what sticks out at its sides is cut off, what hangs down is not. */
const Strip = ({ s, h, children }: { s: Spine; h: number; children: React.ReactNode }) => <div aria-hidden className="relative shrink-0" style={{ width: s.width, height: h, overflowX: 'clip' }}>{children}</div>;

export function RibsHistory({ model, view: v, days, isPlaying, onPlay }: { model: LibraryModel; view: LibraryView; days: HistoryDay[]; isPlaying: (t: Track) => boolean; onPlay: (t: Track) => void }) {
  const [box, W] = useWidth<HTMLDivElement>(), { w, inner } = frame(W), big = w >= 1000, s = spineOf(big ? 300 : 190);
  const count = days.reduce((n, d) => n + d.entries.length, 0), loading = v.state.kind === 'idle' || v.state.kind === 'loading', refresh = () => void model.refresh();
  return (
    <div ref={box} className="pt-1.5 pb-[34px]">
      {W > 0 && (
        <div className="relative mx-auto" style={{ width: inner }}>
          <Film s={s} />
          <div className="relative flex">
            <Strip s={s} h={HEAD}><Vertebrae s={s} at={[22, 44, 66, 88, 109]} /></Strip>
            <header className="min-w-0 flex-1 pt-2.5 pl-8">
              <div className="flex h-[78px] items-center gap-1">
                <h1 aria-label="История прослушиваний" className="min-w-0 flex-1"><HandText text="История болезни" size={big ? 70 : 54} width={inner - s.width - 120} /></h1>
                <button type="button" aria-label="Обновить" title="Обновить" onClick={refresh} disabled={v.refreshing || loading} className="sq-icon grid size-10 shrink-0 place-items-center text-ink disabled:opacity-40"><I.Refresh size={18} /></button>
                <button type="button" aria-label="Открыть на сайте" title="Открыть на сайте" onClick={() => void siteOpen('/you/history')} className="sq-icon grid size-10 shrink-0 place-items-center text-ink"><I.External size={18} /></button>
              </div>
              <div className="flex items-center gap-[18px] pl-1 whitespace-nowrap">
                <Words>{count === 0 ? 'Что вы слушали недавно' : `${count} ${form(count, 'последнее прослушивание', 'последних прослушивания', 'последних прослушиваний')}`}</Words>
                {(v.refreshing || v.shownFrom !== null || v.refreshError) && <RibsSync refreshing={v.refreshing} shownFrom={v.shownFrom} error={v.refreshError} onRetry={refresh} />}
              </div>
            </header>
          </div>
          {count > 0 ? <Plays s={s} days={days} genres={inner - s.width > 620} isPlaying={isPlaying} onPlay={onPlay} /> : (
            <div className="relative flex">
              <Strip s={s} h={312}><Vertebrae s={s} at={Array.from({ length: 14 }, (_, i) => 13 + i * 21.8)} /></Strip>
              <div role="status" className="flex min-w-0 flex-col items-start gap-1.5 pt-10 pl-9">
                <HandText text={loading ? 'Проявляю снимок…' : v.state.kind === 'failed' ? 'Снимок не вышел' : 'Жалоб нет'} size={40} />
                {v.state.kind === 'failed' ? <><p className="text-[16px] text-accent">{v.state.message}</p><button type="button" onClick={refresh} className="sq-btn sq-btn-ghost -ml-4 px-4 py-2 text-[15px]">Попробовать снова</button></>
                  : <Words>{loading ? 'Загружаю историю…' : 'История прослушиваний пуста. Включи что-нибудь, и здесь вырастет первое ребро.'}</Words>}
              </div>
            </div>
          )}
          <div className="relative flex"><Strip s={s} h={FOOT}><Vertebrae s={s} at={[18, 40]} /></Strip>{count > 0 && <SmallPrint className="pt-5 pl-9">Сайт отдаёт историю только за несколько последних дней.</SmallPrint>}</div>
        </div>
      )}
    </div>
  );
}
/** The film itself behind all the pieces. */
function Film({ s }: { s: Spine }) {
  const url = useUrl(`spine tile ${s.width}`, () => spineTile(s.width, s.x / s.width));
  return (
    <div aria-hidden className="absolute inset-y-0 left-0" style={{ width: s.width }}>
      <div className="sq-film-shadow absolute inset-0 rounded-[5px]" style={{ background: `#08111e ${url ? `url(${url}) 0 0 / ${s.width}px 256px repeat-y` : ''}` }} />
      {[0.22, 0.73].map((f) => <FilmClip key={f} style={{ left: s.width * f, top: -6 }} />)}
    </div>
  );
}
function Plays({ s, days, genres, isPlaying, onPlay }: { s: Spine; days: HistoryDay[]; genres: boolean; isPlaying: (t: Track) => boolean; onPlay: (t: Track) => void }) {
  const { newYear } = useDesign(), all = pieces(days, isPlaying), n = all.length, tops = useMemo(() => topsOf(pieces(days)), [days]);
  const [ref, { start, end }] = useSpan(tops, 5);
  return (
    <div ref={ref} className="relative" style={{ height: tops[n] }}>
      {all.slice(start, end).map((p, i) => (
        <div key={p.key} className="absolute inset-x-0 flex" style={{ top: tops[start + i], height: p.kind === 'day' ? DAY : PLAY }}>
          {p.kind === 'day' ? <>
            <Strip s={s} h={DAY}><Vertebrae s={s} at={p.first ? [13, 35, 56] : [40, 61]} /></Strip>
            <h2 className="flex items-baseline gap-3.5 self-end pb-1 pl-9"><HandText text={p.title} size={36} /><span className="text-[16px] tabular-nums text-ink-3">{p.count}</span></h2>
          </> : <>
            <Strip s={s} h={PLAY}><Rib s={s} share={p.share} end={p.end} next={p.next} bulb={newYear ? p.at : null} /></Strip>
            <div className="flex min-w-0 flex-1 items-center pl-5"><RibsTrackRow track={p.entry.track} lead={clockTime(p.entry.playedAt)} leadWidth={42} genre={genres ? p.entry.track.genre : null} trailing={formatTime(p.entry.track.durationMs / 1000)} playing={isPlaying(p.entry.track)} ringed={p.ring} onPlay={onPlay} /></div>
          </>}
        </div>
      ))}
    </div>
  );
}

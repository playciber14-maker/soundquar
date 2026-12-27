import { art } from './preview';
import type { FlowSignal } from './flow';
import type { SiteState } from './player';
import type { Transport } from './store';
import type { Track } from './models';
import type { QueueEntry } from './native/queue';
import type { QueueSnapshot } from './native/playback';

/** A pretend player for the browser preview (no Tauri): invented tracks that play, pause and skip.
 *  ?mix=6: every change is mixed over so many seconds; ?at=0.5: and stands still there. */
export function mockTransport(opts: { playing?: boolean; position?: number; liked?: boolean } = {}): Transport {
  const cbs = new Set<(m: unknown) => void>();
  const tracks = [
    { title: 'Night Drive', artist: 'Example Artist', duration: 217 },
    { title: 'Glass Rain', artist: 'Another Name', duration: 184 },
  ];
  let idx = 0;
  const s: SiteState = {
    title: tracks[0].title, artist: tracks[0].artist, artwork: art(1) ?? '', url: 'https://soundcloud.com/example/night-drive',
    duration: tracks[0].duration, position: opts.position ?? 42, playing: opts.playing ?? true, liked: opts.liked ?? false,
    canLike: true, shuffle: false, canShuffle: true,
  };
  const emit = () => cbs.forEach((c) => c({ ...s }));
  // the queue screen of a browser preview: invented tracks (?queue=N: how many wait, 12 by default)
  const fake = (id: number, title: string, artist: string, sec: number): Track => ({
    id, title, artist, durationMs: sec * 1000, genre: null, tags: '', artworkUrl: art(id), permalinkUrl: `https://soundcloud.com/example/t${id}`, playbackCount: 0,
    artistAvatarUrl: null, artistId: 1, createdAt: null, displayDate: null, waveformUrl: null,
  });
  const names = ['Glass Rain', 'Low Tide', 'Paper Moons', 'Velvet Static', 'Night Bus', 'Copper Sky', 'Slow Orbit', 'Neon Fog', 'Quiet Engine', 'Salt Lines'];
  const waiting = Math.max(0, Number(new URLSearchParams(typeof location === 'undefined' ? '' : location.search).get('queue') ?? 12) || 0);
  let serial = 0;
  const past: QueueEntry<Track>[] = [];
  const entry = (t: Track, source: QueueEntry<Track>['source'], queued = false): QueueEntry<Track> => ({ key: ++serial, track: t, source, queued });
  // ?long: a mix of an hour and a half; ?piece: SoundCloud plays only 30 seconds; ?name=: another title
  const asked = new URLSearchParams(typeof location === 'undefined' ? '' : location.search);
  if (asked.has('long')) s.duration = 5400;
  if (asked.has('piece')) s.duration = 30;
  if (asked.has('name')) s.title = asked.get('name') ?? '';
  const pretend: Partial<Track> = { title: s.title, durationMs: s.duration * 1000, ...(asked.has('piece') ? { fullMs: 217_000 } : {}) };
  const q: QueueSnapshot = {
    current: entry({ ...fake(1, tracks[0].title, tracks[0].artist, tracks[0].duration), permalinkUrl: s.url, ...pretend }, 'list'),
    upcoming: [
      entry(fake(9001, 'Added By Hand', 'Someone Else', 201), 'other', true),
      ...Array.from({ length: Math.max(0, waiting - 4) }, (_, i) => entry(fake(i + 2, `${names[i % names.length]}${i >= names.length ? ` ${Math.floor(i / names.length) + 1}` : ''}`, 'Example Artist', 150 + (i * 37) % 120), 'list')),
      ...[0, 1, 2].map((i) => entry(fake(8000 + i, `Similar ${names[(i + 3) % names.length]}`, 'Related Artist', 190 + i * 11), 'related')),
    ].slice(0, Math.max(1, waiting)),
    repeat: 'off', continues: true,
  };
  const q0 = new URLSearchParams(typeof location === 'undefined' ? '' : location.search), mix = Number(q0.get('mix') ?? 0) || 0, stands = q0.get('at');
  const tell = (flow: FlowSignal) => cbs.forEach((c) => c({ flow }));
  let mixed = { elapsed: 0, at: 0, runs: false };                                  // how far the mixing has come
  const mixedNow = () => mixed.elapsed + (mixed.runs ? (Date.now() - mixed.at) / 1000 : 0);
  const mixing = (runs: boolean, elapsed = mixedNow()) => { mixed = { elapsed, at: Date.now(), runs }; if (mix && elapsed < mix) tell(runs ? { kind: 'at', elapsed, running: true } : { kind: 'hold' }); };
  /** Told before the state that shows another track, like the own player does. */
  const change = (to: Partial<SiteState>) => {
    tell({ kind: 'began', seconds: mix, tail: mix });
    Object.assign(s, to, { position: mix && stands !== null ? Number(stands) * mix : 0 });
    if (!mix) return;
    if (stands === null) setTimeout(() => mixing(true, 0), 30); else setTimeout(() => tell({ kind: 'at', elapsed: Number(stands) * mix, running: false }), 30);
  };
  const tellNext = () => { const t = q.upcoming[0]?.track; cbs.forEach((c) => c({ coming: t ? { artwork: t.artworkUrl ?? '', url: t.permalinkUrl ?? '' } : null })); };
  const emitQueue = () => cbs.forEach((c) => c({ queue: { ...q, upcoming: [...q.upcoming] } }));
  /** The waiting track at `i` plays; the ones before it are gone. */
  const take = (i: number) => {
    const e = q.upcoming[i];
    if (!e) return;
    if (q.current) past.push(q.current);
    q.current = e; q.upcoming = q.upcoming.slice(i + 1);
    shows(e);
  };
  const shows = (e: QueueEntry<Track>) => {
    change({ title: e.track.title, artist: e.track.artist, artwork: e.track.artworkUrl ?? '', duration: e.track.durationMs / 1000, url: e.track.permalinkUrl ?? '', playing: true });
    emitQueue();
    tellNext();
  };
  setTimeout(() => { emitQueue(); tellNext(); }, 60);
  const timer = setInterval(() => { if (s.playing) { s.position = Math.min(s.duration, s.position + 0.5); emit(); } }, 500);     // as often as the own player reports
  setTimeout(emit, 50);
  void timer;
  return {
    async call(name, args) {
      await new Promise((r) => setTimeout(r, 120));           // the site answers a little later
      if (name === 'command') {
        const c = args?.[0];
        if (c === 'play') { s.playing = true; mixing(true); }
        if (c === 'pause') { s.playing = false; mixing(false); }
        if (c === 'next' && q.upcoming.length && q.current?.track.title === s.title) take(0);
        else if (c === 'previous' && past.length && q.current) { q.upcoming.unshift(q.current); q.current = past.pop()!; shows(q.current); }
        else if (c === 'next' || c === 'previous') {
          idx = (idx + (c === 'next' ? 1 : tracks.length - 1)) % tracks.length;
          change({ ...tracks[idx], url: `https://soundcloud.com/example/${idx ? 'glass-rain' : 'night-drive'}`, artwork: art(idx + 1) ?? '' });
        }
      }
      if (name === 'playTracks') {
        const [list, id] = (args ?? []) as [{ id: number; title: string; artist: string; durationMs: number; permalinkUrl: string | null; artworkUrl?: string | null }[], number];
        const t = list.find((x) => x.id === id) ?? list[0];
        if (t) change({ title: t.title, artist: t.artist, artwork: t.artworkUrl ?? '', duration: t.durationMs / 1000, url: t.permalinkUrl ?? '', playing: true });
        emit();
        cbs.forEach((c) => c({ playResult: 'started' }));
        return;
      }
      if (name === 'playQueued') take(q.upcoming.findIndex((e) => e.key === args?.[0]));
      if (name === 'setRepeat') { q.repeat = args?.[0] as QueueSnapshot['repeat']; emitQueue(); return; }
      if (name === 'removeQueued') { q.upcoming = q.upcoming.filter((e) => e.key !== args?.[0]); emitQueue(); return; }
      if (name === 'clearUpcoming') { q.upcoming = []; emitQueue(); return; }
      if (name === 'moveQueued') {
        const [from, to] = args as [number, number];
        const [e] = q.upcoming.splice(from, 1);
        if (e) q.upcoming.splice(to, 0, e);
        emitQueue();
        return;
      }
      if (name === 'enqueue') {
        const [t, next] = args as [Track, boolean];
        let at = 0;
        if (!next) while (at < q.upcoming.length && q.upcoming[at].queued) at++;
        q.upcoming.splice(at, 0, entry(t, 'other', true));
        emitQueue();
        return;
      }
      if (name === 'toggleLike') s.liked = !s.liked;
      if (name === 'setShuffle') s.shuffle = !!args?.[0];
      if (name === 'seekTo') { mixed = { elapsed: mix, at: 0, runs: false }; tell({ kind: 'ended' }); }
      if (name === 'seekTo') s.position = Number(args?.[0]) * s.duration;
      emit();
    },
    onMessage(cb) { cbs.add(cb); return () => { cbs.delete(cb); }; },
    native: { active: () => true },               // like the own player with a session: "Play next" goes into the queue
  };
}

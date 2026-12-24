import type { SiteState } from './player';
import type { Transport } from './store';
import type { Track } from './models';
import type { QueueEntry } from './native/queue';
import type { QueueSnapshot } from './native/playback';

/** A pretend player for the browser preview (no Tauri): invented tracks that play, pause and skip. */
export function mockTransport(opts: { playing?: boolean; position?: number; liked?: boolean } = {}): Transport {
  const cbs = new Set<(m: unknown) => void>();
  const tracks = [
    { title: 'Night Drive', artist: 'Example Artist', duration: 217 },
    { title: 'Glass Rain', artist: 'Another Name', duration: 184 },
  ];
  let idx = 0;
  const s: SiteState = {
    title: tracks[0].title, artist: tracks[0].artist, artwork: '', url: 'https://soundcloud.com/example/night-drive',
    duration: tracks[0].duration, position: opts.position ?? 42, playing: opts.playing ?? true, liked: opts.liked ?? false,
    canLike: true, shuffle: false, canShuffle: true,
  };
  const emit = () => cbs.forEach((c) => c({ ...s }));
  // the queue screen of a browser preview: invented tracks (?queue=N: how many wait, 12 by default)
  const fake = (id: number, title: string, artist: string, sec: number): Track => ({
    id, title, artist, durationMs: sec * 1000, genre: null, tags: '', artworkUrl: null, permalinkUrl: `https://soundcloud.com/example/t${id}`, playbackCount: 0,
    artistAvatarUrl: null, artistId: 1, createdAt: null, displayDate: null, waveformUrl: null,
  });
  const names = ['Glass Rain', 'Low Tide', 'Paper Moons', 'Velvet Static', 'Night Bus', 'Copper Sky', 'Slow Orbit', 'Neon Fog', 'Quiet Engine', 'Salt Lines'];
  const waiting = Math.max(0, Number(new URLSearchParams(typeof location === 'undefined' ? '' : location.search).get('queue') ?? 12) || 0);
  let serial = 0;
  const entry = (t: Track, source: QueueEntry<Track>['source'], queued = false): QueueEntry<Track> => ({ key: ++serial, track: t, source, queued });
  const q: QueueSnapshot = {
    current: entry(fake(1, tracks[0].title, tracks[0].artist, tracks[0].duration), 'list'),
    upcoming: [
      entry(fake(9001, 'Added By Hand', 'Someone Else', 201), 'other', true),
      ...Array.from({ length: Math.max(0, waiting - 4) }, (_, i) => entry(fake(i + 2, `${names[i % names.length]}${i >= names.length ? ` ${Math.floor(i / names.length) + 1}` : ''}`, 'Example Artist', 150 + (i * 37) % 120), 'list')),
      ...[0, 1, 2].map((i) => entry(fake(8000 + i, `Similar ${names[(i + 3) % names.length]}`, 'Related Artist', 190 + i * 11), 'related')),
    ].slice(0, Math.max(1, waiting)),
    repeat: 'off', continues: true,
  };
  const emitQueue = () => cbs.forEach((c) => c({ queue: { ...q, upcoming: [...q.upcoming] } }));
  /** The waiting track at `i` plays; the ones before it are gone. */
  const take = (i: number) => {
    const e = q.upcoming[i];
    if (!e) return;
    q.current = e; q.upcoming = q.upcoming.slice(i + 1);
    Object.assign(s, { title: e.track.title, artist: e.track.artist, duration: e.track.durationMs / 1000, url: e.track.permalinkUrl ?? '', position: 0, playing: true });
    emitQueue();
  };
  setTimeout(emitQueue, 60);
  const timer = setInterval(() => { if (s.playing) { s.position = Math.min(s.duration, s.position + 1); emit(); } }, 1000);
  setTimeout(emit, 50);
  void timer;
  return {
    async call(name, args) {
      await new Promise((r) => setTimeout(r, 120));           // the site answers a little later
      if (name === 'command') {
        const c = args?.[0];
        if (c === 'play') s.playing = true;
        if (c === 'pause') s.playing = false;
        if (c === 'next' && q.upcoming.length && q.current?.track.title === s.title) take(0);
        else if (c === 'next' || c === 'previous') {
          idx = (idx + (c === 'next' ? 1 : tracks.length - 1)) % tracks.length;
          Object.assign(s, tracks[idx], { position: 0 });
        }
      }
      if (name === 'playTracks') {
        const [list, id] = (args ?? []) as [{ id: number; title: string; artist: string; durationMs: number; permalinkUrl: string | null }[], number];
        const t = list.find((x) => x.id === id) ?? list[0];
        if (t) Object.assign(s, { title: t.title, artist: t.artist, duration: t.durationMs / 1000, url: t.permalinkUrl ?? '', position: 0, playing: true });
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
      if (name === 'seekTo') s.position = Math.round(Number(args?.[0]) * s.duration);
      emit();
    },
    onMessage(cb) { cbs.add(cb); return () => { cbs.delete(cb); }; },
    native: { active: () => true },               // like the own player with a session: "Play next" goes into the queue
  };
}

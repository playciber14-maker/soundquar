import type { SiteState } from './player';
import type { Transport } from './store';

/** A pretend site for the browser preview (no Tauri): one invented track that plays, pauses and skips. */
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
        if (c === 'next' || c === 'previous') {
          idx = (idx + (c === 'next' ? 1 : tracks.length - 1)) % tracks.length;
          Object.assign(s, tracks[idx], { position: 0 });
        }
      }
      if (name === 'toggleLike') s.liked = !s.liked;
      if (name === 'setShuffle') s.shuffle = !!args?.[0];
      if (name === 'seekTo') s.position = Math.round(Number(args?.[0]) * s.duration);
      emit();
    },
    onMessage(cb) { cbs.add(cb); return () => { cbs.delete(cb); }; },
  };
}

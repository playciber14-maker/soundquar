// Fakes for the tests of the app's own player.
import { ApiError, type WriteOp } from '../api';
import type { Track } from '../models';
import type { EngineEvent, EnginePort } from './engine';

export function track(id: number, over: Partial<Track> = {}): Track {
  return {
    id, title: `Track ${id}`, genre: null, tags: '', durationMs: 200_000, artworkUrl: `https://i1.sndcdn.com/art-${id}.jpg`,
    permalinkUrl: `https://soundcloud.com/a/t${id}`, playbackCount: 0, artist: 'Artist', artistAvatarUrl: null, artistId: 1,
    createdAt: null, displayDate: null, waveformUrl: null, ...over,
  };
}

export class FakeEngine implements EnginePort {
  calls: string[] = [];
  loads: { url: string; startAt: number; autoplay: boolean }[] = [];
  volumes: number[] = [];
  seeks: number[] = [];
  failLoad: Error | null = null;
  crossfades: { url: string; seconds: number }[] = [];
  failCrossfade: Error | null = null;
  private cbs = new Set<(e: EngineEvent) => void>();
  async load(url: string, startAt: number, autoplay: boolean) { this.calls.push('load'); if (this.failLoad) throw this.failLoad; this.loads.push({ url, startAt, autoplay }); }
  async crossfade(url: string, seconds: number) { this.calls.push('crossfade'); if (this.failCrossfade) throw this.failCrossfade; this.crossfades.push({ url, seconds }); }
  /** What `stay` answers: the next track has not been heard yet. */
  stays = true;
  async stay() { this.calls.push('stay'); return this.stays; }
  async play() { this.calls.push('play'); }
  async pause() { this.calls.push('pause'); }
  async seek(s: number) { this.calls.push('seek'); this.seeks.push(s); }
  async volume(v: number) { this.calls.push('volume'); this.volumes.push(v); }
  async stop() { this.calls.push('stop'); }
  onEvent(cb: (e: EngineEvent) => void) { this.cbs.add(cb); return () => { this.cbs.delete(cb); }; }
  emit(status: EngineEvent['status'], position = 0, duration = 200, error: EngineEvent['error'] = null) {
    this.cbs.forEach((c) => c({ status, position, duration, error }));
  }
  count(name: string) { return this.calls.filter((c) => c === name).length; }
}

/** Answers like the site's API: a track with its transcodings, and the address of a stream. */
export class FakeApi {
  requests: string[] = [];
  failures: Record<string, Error[]> = {};
  writes: WriteOp[] = [];
  writeFailure: Error | null = null;
  liked: number[] = [];
  idsFailure: Error | null = null;
  related: number[] = [];                       // ids of the tracks that "go well" after any track
  async write(op: WriteOp): Promise<string> {
    if (this.writeFailure) throw this.writeFailure;
    this.writes.push(op);
    return 'ok';
  }
  presets: { preset: string; protocol: string; snipped?: boolean; mime?: string }[] = [{ preset: 'aac_160k', protocol: 'hls' }];
  async json<T>(path: string): Promise<T> {
    this.requests.push(path);
    const q = this.failures[path.split('?')[0]];
    if (q && q.length > 0) throw q.shift()!;
    if (path === '/me') return { id: 777 } as T;
    if (path.startsWith('/me/track_likes/ids')) {
      if (this.idsFailure) throw this.idsFailure;
      return { collection: this.liked, next_href: null } as T;
    }
    if (/^\/tracks\/\d+\/related/.test(path)) {
      return { collection: this.related.map((id) => ({ id, title: `Related ${id}`, duration: 100_000, permalink_url: `https://soundcloud.com/r/${id}`, user: { id: 5, username: 'Rel' } })) } as T;
    }
    let m = /^\/tracks\/(\d+)$/.exec(path);
    if (m) {
      return {
        id: Number(m[1]), track_authorization: 'auth.token-1',
        media: { transcodings: this.presets.map((p) => ({
          url: `https://api-v2.soundcloud.com/media/soundcloud:tracks:${m![1]}/uuid-${p.preset}/stream/${p.protocol}`, preset: p.preset, snipped: p.snipped === true,
          format: { protocol: p.protocol, mime_type: p.mime ?? 'audio/mp4; codecs="mp4a.40.2"' },
        })) },
      } as T;
    }
    m = /^https:\/\/api-v2\.soundcloud\.com\/media\/soundcloud:tracks:(\d+)\//.exec(path);
    if (m) return { url: `https://playback.media-streaming.soundcloud.cloud/${m[1]}/playlist.m3u8?sig=${this.requests.length}` } as T;
    throw new ApiError('http_404');
  }
  count(prefix: string) { return this.requests.filter((r) => r.startsWith(prefix)).length; }
}
export const httpError = (code: number) => new ApiError(`http_${code}`);

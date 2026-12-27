// Finding the address of a track's stream for the app's own player (a port of the Mac StreamPick/StreamResolver).
// The own engine plays only what E0 showed: HLS with AAC in fragmented MP4 ("aac_160k", "aac_96k"). A Go+ track that only
// offers its 30-second preview plays that preview (0.8.0). A track with other formats only (encrypted ones, mostly) goes to
// SoundCloud's own embedded player (widget.ts, 0.16.0).
import type { ApiClient } from '../api';
import { widgetAddress } from './widget';

export interface Transcoding { url: string; preset: string; proto: string; mime: string; snipped: boolean }

export type StreamErrorCode = 'no_media' | 'preview_only' | 'no_format' | 'bad_address';
export class StreamError extends Error {
  constructor(public code: StreamErrorCode) { super(code); this.name = 'StreamError'; }
}

const isObj = (x: unknown): x is Record<string, unknown> => !!x && typeof x === 'object' && !Array.isArray(x);

export function transcodingsOf(track: unknown): Transcoding[] {
  if (!isObj(track) || !isObj(track.media) || !Array.isArray(track.media.transcodings)) return [];
  const out: Transcoding[] = [];
  for (const t of track.media.transcodings) {
    if (!isObj(t) || typeof t.url !== 'string') continue;
    const f = isObj(t.format) ? t.format : {};
    out.push({
      url: t.url, preset: typeof t.preset === 'string' ? t.preset : '', proto: typeof f.protocol === 'string' ? f.protocol : '',
      mime: typeof f.mime_type === 'string' ? f.mime_type : '', snipped: t.snipped === true,
    });
  }
  return out;
}

/** Lower is better; null = the own engine cannot play it. */
export function rank(t: Transcoding): number | null {
  if (t.snipped || t.proto !== 'hls') return null;
  const mime = t.mime.toLowerCase();
  if (mime.includes('ogg') || mime.includes('opus') || mime.includes('mpeg')) return null;
  if (t.preset === 'aac_160k') return 1;
  if (t.preset === 'aac_96k') return 2;
  return null;
}

export function choose(list: Transcoding[]): Transcoding {
  if (list.length === 0) throw new StreamError('no_media');
  let best: Transcoding | null = null, bestRank = Infinity;
  for (const t of list) { const r = rank(t); if (r !== null && r < bestRank) { best = t; bestRank = r; } }
  if (best) return best;
  throw new StreamError(list.every((t) => t.snipped) ? 'preview_only' : 'no_format');
}

/** The best stream to play: the full track when there is one, else its preview (a Go+ track for a listener without Go+). */
export function pick(list: Transcoding[]): { t: Transcoding; preview: boolean } {
  try { return { t: choose(list), preview: false }; } catch (e) {
    if (!(e instanceof StreamError) || e.code !== 'preview_only') throw e;
  }
  let best: Transcoding | null = null, bestRank = Infinity;
  for (const t of list) { const r = rank({ ...t, snipped: false }); if (t.snipped && r !== null && r < bestRank) { best = t; bestRank = r; } }
  if (best) return { t: best, preview: true };
  throw new StreamError('no_format');
}

/** SoundCloud has the sound of this track, but in no format the engine plays: its own embedded player has to take it. */
export const needsWidget = (list: Transcoding[]) => list.length > 0 && !list.some((t) => rank({ ...t, snipped: false }) !== null);

/** The transcoding address with the track's authorisation appended, the way the site does it. */
export function requestTarget(t: Transcoding, authorization: string | undefined): string {
  if (!authorization) return t.url;
  return `${t.url}${t.url.includes('?') ? '&' : '?'}track_authorization=${encodeURIComponent(authorization)}`;
}

export function streamAddressOk(s: unknown): s is string {
  if (typeof s !== 'string' || s.length > 2000) return false;
  let u: URL;
  try { u = new URL(s); } catch { return false; }
  if (u.protocol !== 'https:' || u.username || u.password || u.port) return false;
  const h = u.hostname.toLowerCase();
  return ['soundcloud.cloud', 'sndcdn.com', 'soundcloud.com'].some((d) => h === d || h.endsWith('.' + d));
}

// What the lists of tracks already told about their streams. Memory only, never saved to disk.
const KNOWN_TTL_MS = 600_000;
const KNOWN_MAX = 2000;
const known = new Map<number, { track: unknown; at: number }>();

/** Called for every track the app reads: one that carries its streams does not have to be asked for again. */
export function rememberMedia(track: unknown, now = Date.now()) {
  if (!isObj(track) || typeof track.id !== 'number' || typeof track.track_authorization !== 'string') return;
  if (transcodingsOf(track).length === 0) return;
  known.delete(track.id);
  known.set(track.id, { track: { media: track.media, track_authorization: track.track_authorization }, at: now });
  if (known.size > KNOWN_MAX) known.delete(known.keys().next().value as number);
}
export function forgetMedia() { known.clear(); }

/** A stream to play: its signed address, and whether it is only the 30-second preview of the track. */
export interface Stream { url: string; preview: boolean }

async function addressOf(api: Pick<ApiClient, 'json'>, id: number, track: unknown, urgent: boolean): Promise<Stream> {
  const list = transcodingsOf(track);
  // what a listener without the subscription gets there is up to SoundCloud, as on any page
  if (needsWidget(list)) return { url: widgetAddress(id), preview: list.every((t) => t.snipped) };
  const chosen = pick(list);
  const auth = isObj(track) && typeof track.track_authorization === 'string' ? track.track_authorization : undefined;
  const reply = await api.json<unknown>(requestTarget(chosen.t, auth), urgent);
  const url = isObj(reply) ? reply.url : undefined;
  if (!streamAddressOk(url)) throw new StreamError('bad_address');
  return { url, preview: chosen.preview };
}

/** The stream address of track `id` (see `resolveStreamInfo`). */
export async function resolveStream(api: Pick<ApiClient, 'json'>, id: number, urgent = true, now = Date.now()): Promise<string> {
  return (await resolveStreamInfo(api, id, urgent, now)).url;
}

/** The stream of track `id`. The address is signed and can expire, so it is asked for again for every try. */
export async function resolveStreamInfo(api: Pick<ApiClient, 'json'>, id: number, urgent = true, now = Date.now()): Promise<Stream> {
  const seen = known.get(id);
  if (seen) {
    known.delete(id);                           // used once: a second try always reads the track anew
    if (now - seen.at < KNOWN_TTL_MS) {
      try { return await addressOf(api, id, seen.track, urgent); } catch { /* old data: the full way below */ }
    }
  }
  return addressOf(api, id, await api.json<unknown>(`/tracks/${id}`, urgent), urgent);
}

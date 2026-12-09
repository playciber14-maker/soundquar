import { describe, expect, test } from 'vitest';
import { ApiError } from '../api';
import { StreamError, choose, rank, requestTarget, resolveStream, streamAddressOk, transcodingsOf, type Transcoding } from './stream';
import { FakeApi, httpError } from './testkit';

const t = (preset: string, proto = 'hls', over: Partial<Transcoding> = {}): Transcoding => ({ url: `https://api-v2.soundcloud.com/media/x/${preset}`, preset, proto, mime: 'audio/mp4; codecs="mp4a.40.2"', snipped: false, ...over });

describe('picking a stream', () => {
  test('only full HLS AAC streams, the better one first', () => {
    expect(choose([t('aac_96k'), t('aac_160k')]).preset).toBe('aac_160k');
    expect(choose([t('aac_96k')]).preset).toBe('aac_96k');
    expect(rank(t('aac_160k', 'progressive'))).toBeNull();
    expect(rank(t('mp3_1_0', 'hls', { mime: 'audio/mpeg' }))).toBeNull();
    expect(rank(t('abr_sq'))).toBeNull();
    expect(rank(t('aac_160k', 'hls', { mime: 'audio/ogg; codecs="opus"' }))).toBeNull();
    expect(rank(t('aac_160k', 'hls', { snipped: true }))).toBeNull();
  });
  test('refusals say why', () => {
    expect(() => choose([])).toThrowError(expect.objectContaining({ code: 'no_media' }));
    expect(() => choose([t('aac_160k', 'hls', { snipped: true }), t('aac_96k', 'hls', { snipped: true })])).toThrowError(expect.objectContaining({ code: 'preview_only' }));
    expect(() => choose([t('mp3_1_0', 'hls', { mime: 'audio/mpeg' })])).toThrowError(expect.objectContaining({ code: 'no_format' }));
  });
  test('reads a track and tolerates odd data', () => {
    expect(transcodingsOf({ media: { transcodings: [{ url: 'u', preset: 'aac_160k', snipped: true, format: { protocol: 'hls', mime_type: 'm' } }, { nourl: 1 }, 5] } }))
      .toEqual([{ url: 'u', preset: 'aac_160k', proto: 'hls', mime: 'm', snipped: true }]);
    expect(transcodingsOf(null)).toEqual([]);
    expect(transcodingsOf({ media: 3 })).toEqual([]);
  });
  test('the authorisation is appended and encoded', () => {
    expect(requestTarget(t('x'), undefined)).toBe('https://api-v2.soundcloud.com/media/x/x');
    expect(requestTarget(t('x'), 'a b&c')).toBe('https://api-v2.soundcloud.com/media/x/x?track_authorization=a%20b%26c');
    expect(requestTarget({ ...t('x'), url: 'https://h/p?z=1' }, 'q')).toBe('https://h/p?z=1&track_authorization=q');
  });
  test('only SoundCloud stream hosts over https', () => {
    for (const ok of ['https://playback.media-streaming.soundcloud.cloud/a.m3u8', 'https://cf-hls-media.sndcdn.com/a', 'https://soundcloud.com/a']) expect(streamAddressOk(ok), ok).toBe(true);
    for (const bad of ['http://soundcloud.com/a', 'https://evil.example/a', 'https://soundcloud.com.evil.example/a', 'https://notsoundcloud.com/a', 'https://u:p@soundcloud.com/a', 'https://soundcloud.com:444/a', 'file:///x', '', 5, null]) expect(streamAddressOk(bad), String(bad)).toBe(false);
  });
});

describe('resolving a stream address', () => {
  test('track, then the transcoding with the authorisation', async () => {
    const api = new FakeApi();
    const url = await resolveStream(api, 42);
    expect(url).toMatch(/^https:\/\/playback\.media-streaming\.soundcloud\.cloud\/42\//);
    expect(api.requests[0]).toBe('/tracks/42');
    expect(api.requests[1]).toBe('https://api-v2.soundcloud.com/media/soundcloud:tracks:42/uuid-aac_160k/stream/hls?track_authorization=auth.token-1');
  });
  test('a preview-only track is refused before the second request', async () => {
    const api = new FakeApi();
    api.presets = [{ preset: 'aac_160k', protocol: 'hls', snipped: true }];
    await expect(resolveStream(api, 1)).rejects.toMatchObject({ code: 'preview_only' });
    expect(api.requests).toHaveLength(1);
  });
  test('an address on a foreign host is refused', async () => {
    const api = { json: async (p: string) => (p.startsWith('/tracks') ? { media: { transcodings: [{ url: 'https://api-v2.soundcloud.com/media/x', preset: 'aac_160k', format: { protocol: 'hls', mime_type: 'audio/mp4' } }] } } : { url: 'https://evil.example/a.m3u8' }) } as never;
    await expect(resolveStream(api, 1)).rejects.toBeInstanceOf(StreamError);
  });
  test('API errors pass through', async () => {
    const api = new FakeApi();
    api.failures['/tracks/9'] = [httpError(404)];
    await expect(resolveStream(api, 9)).rejects.toBeInstanceOf(ApiError);
  });
});

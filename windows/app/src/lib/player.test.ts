import { describe, expect, test } from 'vitest';
import {
  clampVolume, displayPosition, formatTime, hasTrack, isSiteState, mergePlaying, normalizeInput,
  playlistRowUrl, playResultMessage, isRetryable, isSuccess, parseSignedIn, playFailMessage, sameExceptPosition, trackInPlaylistUrl, volumeFromPercent, volumePercent,
  EMPTY_STATE,
} from './player';

describe('state', () => {
  test('recognises a bridge state and ignores other messages', () => {
    expect(isSiteState({ ...EMPTY_STATE, title: 'x' })).toBe(true);
    expect(isSiteState({ type: 'tick', title: 'x', playing: false, duration: 1, position: 0 })).toBe(false);
    expect(isSiteState({ playResult: 'started' })).toBe(false);
    expect(isSiteState(null)).toBe(false);
    expect(isSiteState('a')).toBe(false);
  });
  test('a track exists when it has a title', () => {
    expect(hasTrack(EMPTY_STATE)).toBe(false);
    expect(hasTrack({ ...EMPTY_STATE, title: 'a' })).toBe(true);
  });
  test('position alone does not count as a change', () => {
    const a = { ...EMPTY_STATE, title: 'a', duration: 100, position: 1 };
    expect(sameExceptPosition(a, { ...a, position: 50 })).toBe(true);
    expect(sameExceptPosition(a, { ...a, playing: true })).toBe(false);
    expect(sameExceptPosition(a, { ...a, liked: true })).toBe(false);
  });
});

describe('optimistic play/pause', () => {
  test('keeps the chosen value until the page agrees', () => {
    const e = { playing: true, until: 1500 };
    expect(mergePlaying(false, e, 400)).toEqual({ playing: true, expect: e });
    expect(mergePlaying(true, e, 600).expect.playing).toBe(null);
  });
  test('rolls back to the page value when time runs out', () => {
    const r = mergePlaying(false, { playing: true, until: 1500 }, 1500);
    expect(r.playing).toBe(false);
    expect(r.expect.playing).toBe(null);
  });
  test('without an expectation the page value is used', () => {
    expect(mergePlaying(true, { playing: null, until: 0 }, 5).playing).toBe(true);
  });
});

describe('position', () => {
  test('runs between reports while playing, stands while paused', () => {
    expect(displayPosition(10, 1000, 3500, true, 100)).toBeCloseTo(12.5);
    expect(displayPosition(10, 1000, 3500, false, 100)).toBe(10);
  });
  test('never beyond the track or below zero', () => {
    expect(displayPosition(99, 0, 10000, true, 100)).toBe(100);
    expect(displayPosition(-3, 0, 0, false, 100)).toBe(0);
  });
  test('time text', () => {
    expect(formatTime(0)).toBe('0:00');
    expect(formatTime(65)).toBe('1:05');
    expect(formatTime(3725)).toBe('1:02:05');
    expect(formatTime(NaN)).toBe('0:00');
  });
});

describe('volume', () => {
  test('range 0...1, percent both ways', () => {
    expect(clampVolume(-1)).toBe(0);
    expect(clampVolume(3)).toBe(1);
    expect(clampVolume(NaN)).toBe(0.5);
    expect(volumePercent(0.456)).toBe(46);
    expect(volumeFromPercent(150)).toBe(1);
    expect(volumeFromPercent(25)).toBe(0.25);
  });
});

describe('addresses', () => {
  test('accepts soundcloud addresses, with or without scheme', () => {
    expect(normalizeInput('https://soundcloud.com/a/b')).toBe('https://soundcloud.com/a/b');
    expect(normalizeInput('  soundcloud.com/a/b ')).toBe('https://soundcloud.com/a/b');
    expect(normalizeInput('http://m.soundcloud.com/a/b?si=1')).toBe('https://soundcloud.com/a/b?si=1');
    expect(normalizeInput('https://soundcloud.com/a/sets/c')).toBe('https://soundcloud.com/a/sets/c');
  });
  test('refuses everything else', () => {
    for (const bad of ['', '   ', 'hello', 'https://evil.example/soundcloud.com', 'https://soundcloud.com.evil.example/a',
      'https://soundcloud.com/', 'javascript:alert(1)', 'https://on.soundcloud.com/abc', 'a b c', 'https://soundcloud.com/a b'])
      expect(normalizeInput(bad), bad).toBe(null);
  });
  test('track inside a playlist gets ?in=owner/sets/name', () => {
    expect(trackInPlaylistUrl('https://soundcloud.com/art/song', 'https://soundcloud.com/own/sets/mix'))
      .toBe('https://soundcloud.com/art/song?in=own/sets/mix');
    expect(trackInPlaylistUrl('https://soundcloud.com/art/song?in=old/sets/x', 'https://soundcloud.com/own/sets/mix'))
      .toBe('https://soundcloud.com/art/song?in=own/sets/mix');
    expect(trackInPlaylistUrl('https://soundcloud.com/art/song', 'https://soundcloud.com/own/likes'))
      .toBe('https://soundcloud.com/art/song');
  });
  test('row address of a playlist page', () => {
    expect(playlistRowUrl('https://soundcloud.com/art/song', 'https://soundcloud.com/own/sets/mix?x=1'))
      .toBe('https://soundcloud.com/own/sets/mix#sq-row=%2Fart%2Fsong');
    expect(playlistRowUrl('https://soundcloud.com/art/song', 'https://soundcloud.com/own/likes')).toBe(null);
  });
  test('messages for start results', () => {
    expect(playResultMessage('started')).toBe(null);
    expect(playResultMessage('already_playing')).toBe(null);
    expect(playResultMessage('no_button {"a":1}')).toContain('Play');
    expect(playResultMessage('weird')).toContain('weird');
  });
});

describe('failed starts (0.6.2)', () => {
  test('which results are retried', () => {
    for (const c of ['not_started {"a":1}', 'no_button', 'no_navigation {}']) expect(isRetryable(c)).toBe(true);
    for (const c of ['started', 'already_playing', 'no_row 3', 'bad_url', 'host_not_allowed', 'too_big', '', 'not_started_x']) expect(isRetryable(c)).toBe(false);
    expect(isSuccess('started')).toBe(true);
    expect(isSuccess('already_playing')).toBe(true);
    expect(isSuccess('not_started')).toBe(false);
  });
  test('sign-in flag from the end of a result', () => {
    expect(parseSignedIn('not_started {"a":1} auth={"clientId":true,"authHeader":true}')).toBe(true);
    expect(parseSignedIn('no_button {"x":{"y":1}} {"z":2} auth={"clientId":true,"authHeader":false}')).toBe(false);
    expect(parseSignedIn('no_navigation {} auth={}')).toBe(null);
    expect(parseSignedIn('no_navigation {} auth={broken')).toBe(null);
    expect(parseSignedIn('started')).toBe(null);
    expect(parseSignedIn('x auth={"authHeader":"yes"}')).toBe(null);
  });
  test('not_started has its own message, and the final message says where the details are', () => {
    expect(playResultMessage('not_started {"x":1}')).toBe('Нажал Play, но трек не заиграл.');
    const m = playFailMessage('not_started {"x":1}', true);
    expect(m).toContain('Нажал Play, но трек не заиграл.');
    expect(m).toContain('перезагружалась');
    expect(m).toContain('Открыть папку журналов');
    expect(playFailMessage('no_button', false)).not.toContain('перезагружалась');
    expect(playFailMessage('bad_url', false)).toBe('Этот адрес не подходит.');
    expect(playFailMessage('no_row 3', false)).not.toContain('журнал');
  });
});

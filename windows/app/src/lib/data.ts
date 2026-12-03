// Typed reads of the user's SoundCloud data (Mac: SCApi.swift). All of it goes through ApiClient.
import { ApiClient, ApiError } from './api';
import {
  parseArtist, parseTrack as parseTrackJson, parseHistory, parseLibraryPlaylists, parseLikes, parseProfile, parseTrack, pickPlaylistCover,
  type Artist, type HistoryEntry, type LikedTrack, type PlaylistItem, type Track, type UserProfile,
} from './models';

export class DataApi {
  private profile: UserProfile | null = null;
  constructor(public api: ApiClient) {}

  async me(): Promise<UserProfile> {
    if (this.profile) return this.profile;
    const p = parseProfile(await this.api.json('/me'));
    if (!p) throw new ApiError('bad_json');
    return (this.profile = p);
  }
  forgetProfile() { this.profile = null; }

  async likedTracks(maxItems = 500): Promise<LikedTrack[]> {
    const me = await this.me();
    return parseLikes(await this.api.collect(`/users/${me.id}/track_likes`, { maxItems }));
  }
  async playHistory(maxItems = 500): Promise<HistoryEntry[]> {
    return parseHistory(await this.api.collect('/me/play-history/tracks', { maxItems }));
  }
  async libraryPlaylists(maxItems = 300): Promise<PlaylistItem[]> {
    return parseLibraryPlaylists(await this.api.collect('/me/library/all', { maxItems }));
  }
  async followings(maxItems = 300): Promise<Artist[]> {
    const me = await this.me();
    const raw = await this.api.collect(`/users/${me.id}/followings`, { maxItems });
    return raw.map(parseArtist).filter((a): a is Artist => a !== null);
  }
  /** Ids of followed artists the site marks as having unread updates, most recent first. */
  async artistShortcutIds(): Promise<number[]> {
    const raw = await this.api.collect('/me/artist-shortcuts', { pageSize: 50, maxItems: 100 });
    const ids: number[] = [];
    for (const it of raw) {
      const u = (it as { user?: { id?: unknown } } | null)?.user;
      if (u && typeof u.id === 'number') ids.push(u.id);
    }
    return ids;
  }
  /** An artist's newest own tracks (the site returns them newest first). */
  async userTracks(userId: number, limit = 5): Promise<Track[]> {
    const page = await this.api.json<{ collection?: unknown }>(`/users/${userId}/tracks?limit=${limit}&offset=0&linked_partitioning=1`);
    return (Array.isArray(page?.collection) ? page.collection : []).map(parseTrack).filter((t): t is Track => t !== null);
  }
  /** The Discover page's selections (shelves of playlists and the genre charts). */
  async mixedSelections(): Promise<unknown[]> {
    return this.api.collect('/mixed-selections', { pageSize: 10, maxItems: 40 });
  }
  /** Full track objects for bare ids, in the order of `ids` (the site answers up to 50 per call). */
  async tracks(ids: number[]): Promise<Track[]> {
    const by = new Map<number, Track>();
    for (let i = 0; i < ids.length; i += 50) {
      const list = ids.slice(i, i + 50).join('%2C');
      const raw = await this.api.json<unknown>(`/tracks?ids=${list}`);
      for (const j of Array.isArray(raw) ? raw : []) { const t = parseTrackJson(j); if (t) by.set(t.id, t); }
    }
    return ids.map((id) => by.get(id)).filter((t): t is Track => t !== undefined);
  }
  /** One page of the site's search for one kind of result. */
  async search(query: string, kind: 'tracks' | 'playlists' | 'albums' | 'users', limit = 30): Promise<unknown[]> {
    const page = await this.api.json<{ collection?: unknown }>(`/search/${kind}?q=${encodeURIComponent(query)}&limit=${limit}&offset=0&linked_partitioning=1`);
    return Array.isArray(page?.collection) ? page.collection : [];
  }
  /** A SoundCloud-made playlist (mix, chart) with its tracks; the first few come in full, the rest as ids. */
  async systemPlaylist(urn: string): Promise<unknown> {
    return this.api.json<unknown>(`/system-playlists/${encodeURIComponent(urn)}`);
  }
  /** A playlist, album, chart or mix with its tracks: the first few in full, the rest as bare ids. */
  async playlist(id: string, isSystem: boolean): Promise<unknown> {
    return this.api.json<unknown>(isSystem ? `/system-playlists/${encodeURIComponent(id)}` : `/playlists/${encodeURIComponent(id)}`);
  }
  /** A cover for a playlist that has none of its own. */
  async playlistCover(id: number): Promise<string | null> {
    const p = await this.api.json<{ tracks?: unknown }>(`/playlists/${id}`);
    return pickPlaylistCover(Array.isArray(p?.tracks) ? p.tracks : []);
  }
}

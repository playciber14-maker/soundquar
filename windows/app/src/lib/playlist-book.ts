// The user's own playlists for the menus and the "new playlist" card (0.14.0; Mac: PlaylistBook.swift): one object for the whole
// app. The changes themselves are made by PlaylistWriter; here is what is shown, asked and told.
import type { PlaylistItem, Track } from './models';
import { MAX_TRACKS, PlaylistError, cleanTitle, isUnsure, playlistMessage, type PlaylistWriter } from './playlist-writer';

/** The open "new playlist" card. */
export interface Draft {
  track: Track | null;                          // goes into the new playlist first
  title: string;
  isPrivate: boolean;
  saving: boolean;
  error: string | null;
}
export interface BookView {
  draft: Draft | null;
  playlists: PlaylistItem[];
  /** loading: the library has not come yet; failed: it could not be read. */
  shelf: 'loading' | 'ready' | 'failed';
}
export interface BookDeps {
  writer: Pick<PlaylistWriter, 'add' | 'create'>;
  /** A short message over the player. */
  say(text: string, seconds: number): void;
  /** The track is in the playlist now, which has `count` tracks (the library and the open playlist page follow). */
  onAdded(track: Track, playlist: number, count: number): void;
  onCreated(playlist: PlaylistItem, track: Track | null): void;
  /** SoundCloud did not answer a "create": the library is read again, the playlist may be there. */
  onUnsure(): void;
  /** A menu with the playlists opens: the library is loaded if it was not yet. */
  onOpen?(): void;
}

/** Only an answer slower than this is worth a message of its own. */
export const SLOW_MS = 900;

export class PlaylistBook {
  private view: BookView = { draft: null, playlists: [], shelf: 'loading' };
  private subs = new Set<() => void>();
  constructor(private d: BookDeps) {}

  getView = () => this.view;
  subscribe = (cb: () => void) => { this.subs.add(cb); return () => { this.subs.delete(cb); }; };
  private set(patch: Partial<BookView>) { this.view = { ...this.view, ...patch }; this.subs.forEach((f) => f()); }
  private patchDraft(patch: Partial<Draft>) { if (this.view.draft) this.set({ draft: { ...this.view.draft, ...patch } }); }

  /** What the library shows on its "own playlists" shelf now. */
  follow(playlists: PlaylistItem[], shelf: BookView['shelf']) {
    if (playlists !== this.view.playlists || shelf !== this.view.shelf) this.set({ playlists, shelf });
  }
  menuOpens() { this.d.onOpen?.(); }

  /** Puts `track` at the end of `playlist` and tells how it went. */
  async add(track: Track, playlist: PlaylistItem): Promise<void> {
    const name = `«${playlist.title || 'без названия'}»`;
    const waiting = setTimeout(() => this.d.say(`Добавляю в ${name}…`, 40), SLOW_MS);
    let text: string, seconds = 3.5;
    try {
      const r = await this.d.writer.add(track.id, playlist.id);
      if (r.kind === 'added') { text = `Добавлено в ${name}`; this.d.onAdded(track, playlist.id, r.count); }
      else text = `Уже есть в ${name}`;
    } catch (e) {
      if (e instanceof PlaylistError && e.problem === 'full') text = `В ${name} уже ${MAX_TRACKS} треков, больше SoundCloud не разрешает`;
      else { text = `Не добавлено в ${name}. ${playlistMessage(e)}`; seconds = 7; }
    }
    clearTimeout(waiting);
    this.d.say(text, seconds);
  }

  openDraft(track: Track | null = null) { this.set({ draft: { track, title: '', isPrivate: true, saving: false, error: null } }); }
  closeDraft() { if (this.view.draft && !this.view.draft.saving) this.set({ draft: null }); }
  setTitle(title: string) { this.patchDraft({ title, error: null }); }
  setPrivate(isPrivate: boolean) { this.patchDraft({ isPrivate }); }

  /** "Создать" on the card. A failure stays on the card, with what was typed. */
  async create(): Promise<void> {
    const d = this.view.draft;
    if (!d || d.saving) return;
    try { cleanTitle(d.title); } catch (e) { this.patchDraft({ error: playlistMessage(e) }); return; }
    this.patchDraft({ saving: true, error: null });
    try {
      const p = await this.d.writer.create(d.title, d.isPrivate, d.track ? [d.track.id] : []);
      this.d.onCreated(p, d.track);
      this.set({ draft: null });
      this.d.say(d.track ? `Плейлист «${p.title}» создан, трек уже в нём` : `Плейлист «${p.title}» создан`, 4);
    } catch (e) {
      const unsure = isUnsure(e);
      this.patchDraft({
        saving: false,
        error: unsure ? 'SoundCloud не ответил. Прежде чем создавать ещё раз, посмотри в Библиотеке: плейлист мог появиться.' : `Не получилось создать. ${playlistMessage(e)}`,
      });
      if (unsure) this.d.onUnsure();
    }
  }
}

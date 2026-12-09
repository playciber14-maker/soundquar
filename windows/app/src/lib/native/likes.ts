// Which tracks the person likes, for the heart of the own player. The whole list of ids is read once
// (`/me/track_likes/ids`) and kept; it is read again when it is older than `maxAge`, because likes can also change on the site.
// A like made here updates it at once. (A port of the Mac LikeStore.)
export class LikeStore {
  private ids: Set<number> | null = null;
  private loadedAt = 0;
  private loading: Promise<void> | null = null;

  constructor(private fetchIds: () => Promise<Set<number>>, private now: () => number = () => Date.now(), private maxAge = 120_000) {}

  /** True/false when it is known, null when the list could not be read and nothing was saved. */
  async isLiked(id: number): Promise<boolean | null> {
    if (this.ids === null || this.now() - this.loadedAt > this.maxAge) {
      this.loading ??= this.fetchIds().then((s) => { this.ids = s; this.loadedAt = this.now(); }, () => undefined).finally(() => { this.loading = null; });
      await this.loading;
    }
    return this.ids ? this.ids.has(id) : null;          // a failed re-read keeps the older list
  }

  /** A like or unlike that went through. */
  set(id: number, on: boolean) {
    if (on) this.ids?.add(id); else this.ids?.delete(id);
  }
}

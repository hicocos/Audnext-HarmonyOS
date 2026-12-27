import { Client, explain, safeId } from './Site';
import { NowPlaying } from './Player';
import { BookClock } from './Timeline';

export interface FavoriteState {
  assetId: string;
  saved?: boolean;
  issue?: string;
  stale?: boolean;
}

interface TrackMarks {
  media_version_id: string;
  track_ids: string[];
}

interface Album {
  item: string;
  version: string;
  marks?: Set<string>;
  reading?: Promise<void>;
  issue?: string;
  stale?: boolean;
}

// One instance per account. A chapter can span several tracks, so the
// system card and player must both use the track at the media position.
export class TrackFavorites {
  private client: Client;
  private album?: Album;
  private track = '';
  private changing = new Set<string>();
  private closed = false;
  onChange?: (refreshShelf: boolean) => void;

  constructor(client: Client) {
    this.client = client;
  }

  get current(): FavoriteState | undefined {
    const album = this.album;
    if (!album || !this.track) return undefined;
    const assetId = album.item + '/' + album.version + '/' + this.track;
    if (album.issue) return { assetId, issue: album.issue, stale: album.stale };
    return { assetId, saved: album.marks?.has(this.track) };
  }

  follow(state: NowPlaying, clock: BookClock | undefined, enabled: boolean, refresh: boolean = false): void {
    const item = state.book?.item_id;
    const version = state.book?.media_version_id;
    if (this.closed || !enabled || !item || !version || !clock || clock.data.media_version_id !== version) {
      this.album = undefined;
      this.track = '';
      return;
    }
    this.track = state.singleTrack && state.chapter ? state.chapter.chapter_id : clock.track(state.position).track_id;
    if (item === this.album?.item && version === this.album.version &&
      (!refresh || this.changing.has(this.current?.assetId ?? ''))) return;
    this.album = { item, version };
    this.read(this.album).catch(() => {});
  }

  private read(album: Album): Promise<void> {
    if (!album.reading) {
      album.issue = undefined;
      album.stale = false;
      album.reading = this.fetch(album).catch((error: Error) => {
        if (album === this.album && !this.closed) {
          album.issue = explain(error);
          this.onChange?.(false);
        }
        throw error;
      }).finally(() => { album.reading = undefined; });
    }
    return album.reading;
  }

  private async fetch(album: Album): Promise<void> {
    const marks = await this.client.get<TrackMarks>('me/track-favorites/' + safeId(album.item));
    if (album !== this.album) return;
    if (!marks?.media_version_id || !Array.isArray(marks.track_ids)) throw new Error('音频收藏信息不完整，请重新读取');
    if (marks.media_version_id !== album.version) {
      album.stale = true;
      throw new Error('专辑音频已变更，请重新打开后再收藏');
    }
    album.marks = new Set(marks.track_ids);
    this.onChange?.(false);
  }

  private async reload(album: Album): Promise<void> {
    if (this.album && this.album.item === album.item && this.album.version === album.version) {
      this.album = { item: album.item, version: album.version };
      await this.read(this.album).catch(() => {});
    }
  }

  async toggle(assetId: string): Promise<boolean | undefined> {
    const album = this.album;
    if (this.closed || !album || this.changing.has(assetId) || assetId !== this.current?.assetId) return undefined;
    this.changing.add(assetId);
    try {
      if (!album.marks) await this.read(album);
      if (this.album !== album || !album.marks || assetId !== this.current?.assetId) return undefined;
      const track = this.track;
      const added = !album.marks.has(track);
      try {
        await this.client.json<Object>(added ? 'PUT' : 'DELETE',
          'me/track-favorites/' + safeId(album.item) + '/' + safeId(track));
      } catch (e) {
        // A lost response does not tell us whether the station committed.
        await this.reload(album);
        this.onChange?.(true);
        if (this.current?.assetId === assetId && this.current.saved === added) return added;
        throw e;
      }
      if (this.closed) return undefined;
      if (added) album.marks.add(track);
      else album.marks.delete(track);
      // Returning to the same album while a write was in flight may have
      // fetched a pre-write snapshot. Reconcile it with the accepted change.
      if (this.album !== album) await this.reload(album);
      this.onChange?.(true);
      return this.current?.assetId === assetId ? added : undefined;
    } finally {
      this.changing.delete(assetId);
    }
  }

  close(): void {
    this.closed = true;
    this.album = undefined;
    this.onChange = undefined;
  }
}

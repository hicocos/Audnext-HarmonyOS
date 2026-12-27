import { NowPlaying, Player } from './Player';
import { clamp } from './Timeline';

export interface MediaRow {
  id: number;
  title: string;
  subtitle: string;
}

export interface MediaPage {
  active: number;
  title: string;
  rows: MediaRow[];
  changed: boolean;
}

let nextIdentifier = 1;
const COUNT = 50;

function identity(player: Player, state: NowPlaying): string {
  if (state.loading || state.error || state.message === '已听完' || !state.book) return '';
  if (state.singleTrack) {
    return state.queueSize && state.queueIndex >= 0 ? 'list/' + player.orderVersion : '';
  }
  if (player.clock?.data.media_version_id !== state.book.media_version_id || !player.clock) return '';
  return [player.orderVersion, state.book.item_id, state.book.media_version_id].join('/');
}

// Keep a bounded, overlapping page around the active row. Assign never-recycled
// IDs per order so a late system command cannot seek into another book.
export class MediaList {
  private key = '';
  private first = -1;
  private base = 0;
  private rows: MediaRow[] = [];

  current(player: Player, state: NowPlaying): MediaPage | undefined {
    const key = identity(player, state);
    if (!key || key !== identity(player, player.snapshot)) return undefined;
    const sections = player.clock?.sections ?? [];
    const count = state.singleTrack ? state.queueSize : sections.length;
    const selected = state.singleTrack ? state.queueIndex : state.index;
    if (selected < 0 || selected >= count) return undefined;
    const first = clamp(Math.floor(selected / 24) * 24 - 12, 0, Math.max(0, count - COUNT));
    const changed = this.key !== key || first !== this.first;
    if (this.key !== key) {
      this.base = nextIdentifier;
      nextIdentifier += count;
      this.key = key;
    }
    const title = state.singleTrack ? state.queueTitle || '收藏连播' : state.book!.title;
    if (changed) {
      const rows: MediaRow[] = [];
      for (let index = first; index < Math.min(count, first + COUNT); index++) {
        const entry = state.singleTrack ? player.queuedItem(index) : undefined;
        rows.push({ id: this.base + index,
          title: (state.singleTrack ? entry?.title || entry?.album || '第 ' + (index + 1) + ' 集' :
            sections[index].title || '第 ' + (index + 1) + ' 章').slice(0, 180),
          subtitle: (entry?.album || title).slice(0, 140) });
      }
      this.first = first;
      this.rows = rows;
    }
    return { active: this.base + selected, title: title.slice(0, 140), rows: this.rows, changed };
  }

  select(player: Player, id: number): void {
    const state = player.snapshot;
    if (!this.key || identity(player, state) !== this.key || !Number.isSafeInteger(id) ||
      !this.rows.some(row => row.id === id)) return;
    const index = id - this.base;
    if (state.singleTrack) {
      player.selectQueue(index, true);
      return;
    }
    const chapter = player.clock?.sections[index];
    if (!chapter) return;
    player.seekChapter(chapter.start_ms);
    player.play();
  }

  clear(): void {
    this.key = '';
    this.first = -1;
    this.rows = [];
  }
}

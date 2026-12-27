import { Cancellation } from './Cancel';
import { collectionPath, memberKey, playableEntry } from './Library';
import { Collection, Entry, Page, TrackFavorite } from './Models';
import { albumOrder } from './Orders';
import { QueueItem } from './Player';
import { ApiError, Client, safeId } from './Site';

export interface QueueSelection {
  exact: boolean;
  previous: number;
  advance: boolean;
}

export interface OrderSelection {
  items: QueueItem[];
  index: number;
  title?: string;
}

interface Membership {
  media_version_id: string;
  track_ids: string[];
}

interface SavedTracks {
  version: string;
  ids: Set<string>;
}

export function playableFavorite(row: TrackFavorite): boolean {
  return row.playable && row.media_version_id === row.item.media_version_id && row.track.duration_ms > 0 &&
    row.item.permissions?.play !== false && row.item.card?.has_audio !== false;
}

export function favoriteOrder(rows: TrackFavorite[], from: number, exact: boolean): OrderSelection {
  const items: QueueItem[] = [];
  const seen = new Set<string>();
  let selected = -1;
  rows.forEach((row, index) => {
    if (!playableFavorite(row) || seen.has(row.track.track_id)) return;
    seen.add(row.track.track_id);
    if (index === from || (!exact && index > from && selected < 0)) selected = items.length;
    items.push({ itemId: row.item.item_id, track: row.track.track_id, version: row.media_version_id, favorite: true,
      title: row.track.label?.trim() || '第 ' + (row.track.ordinal ?? index + 1) + ' 集',
      album: row.item.title, duration: row.track.duration_ms });
  });
  return { items, index: selected };
}

export function collectionOrder(rows: Entry[], id: string, offline: boolean): QueueItem[] {
  const result: QueueItem[] = [];
  rows.forEach((entry, index) => {
    if (!playableEntry(entry)) return;
    const track = entry.track;
    result.push({
      itemId: entry.item_id, track: track?.track_id, version: entry.media_version_id,
      collection: id, member: memberKey(entry), source: offline ? 'offline' : undefined,
      title: track ? track.label?.trim() || '第 ' + (track.ordinal ?? index + 1) + ' 集' : entry.title,
      album: track ? entry.title : '整本专辑', duration: track?.duration_ms ?? entry.preview?.duration_ms
    });
  });
  return result;
}

async function savedTracks(api: Client, item: string, signal: Cancellation): Promise<SavedTracks> {
  try {
    const marks = await api.get<Membership>('me/track-favorites/' + safeId(item), signal);
    if (!marks.media_version_id || !Array.isArray(marks.track_ids)) throw new Error('收藏信息不完整，请刷新后重试');
    return { version: marks.media_version_id, ids: new Set(marks.track_ids) };
  } catch (error) {
    if (error instanceof ApiError && [403, 404, 410].includes(error.status)) return { version: '', ids: new Set() };
    throw error;
  }
}

// Only cache a membership lookup for the duration of one skip. A later transition
// has to observe unfavorites and list edits made on the web or another device.
export async function resolveOrder(api: Client, items: QueueItem[], index: number, stop: number,
  selection: QueueSelection, signal: Cancellation): Promise<OrderSelection> {
  const request = items[index];
  const id = request.collection;
  if (id) {
    const page = await api.get<Page<Collection>>(collectionPath(id), signal);
    signal.check();
    const list = page.items.find(value => value.collection_id === id);
    if (!list?.items || !list.name) throw new Error('没有找到这个书单，请重新打开');
    const rows = albumOrder(list.items);
    const order = collectionOrder(rows, id, false);
    const key = selection.advance ? items[selection.previous]?.member : request.member;
    const anchor = rows.findIndex(entry => memberKey(entry) === key);
    if (anchor < 0) {
      if (selection.advance) return { items, index: -1 };
      throw new Error('书单已变化，请重新打开');
    }
    const target = selection.advance ? rows.slice(anchor + 1).find(playableEntry) : rows[anchor];
    if (!target || !playableEntry(target)) return { items, index: -1 };
    const selected = memberKey(target);
    return { items: order, index: order.findIndex(entry => entry.member === selected), title: list.name };
  }

  const checked = new Map<string, SavedTracks>();
  const step = selection.previous > index ? -1 : 1;
  const end = stop < 0 ? items.length - 1 : stop;
  for (let i = index; i >= 0 && i <= end; i += step) {
    signal.check();
    const row = items[i];
    if (!row.favorite || !row.track) break;
    let saved = checked.get(row.itemId);
    if (!saved) {
      saved = await savedTracks(api, row.itemId, signal);
      signal.check();
      checked.set(row.itemId, saved);
    }
    if (saved.version === row.version && saved.ids.has(row.track)) return { items, index: i };
    if (selection.exact) break;
  }
  return { items, index: -1 };
}

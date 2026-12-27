import { Book, Collection, Entry, Library, Page, ShelfEntry, Site } from './Models';
import { ApiError, Client, safeId } from './Site';

export interface Notice {
  notification_id: string;
  feedback_id?: string;
  kind?: string;
  title?: string;
  status?: string;
  created_at: string;
  read_at?: string;
}

export interface Inbox {
  unread: number;
  items: Notice[];
}

export interface Message {
  message_id: string;
  title: string;
  body: string;
  created_at: string;
}

export interface Feedback {
  category?: string;
  item_id?: string;
  revision?: number;
  feedback_id: string;
  message: string;
  created_at: string;
  status: string;
  reply?: string;
}

export interface ListeningRow {
  listened_ms: number;
  label?: string;
  title?: string;
  books?: number;
  item_id?: string;
}

export interface Listening {
  start_date?: string;
  days?: number;
  time_zone?: string;
  totals: ListeningRow;
  previous: ListeningRow;
  series: ListeningRow[];
  top: ListeningRow[];
}

export interface Query {
  library?: string;
  text?: string;
  sort?: string;
  entity?: string;
  category?: string;
  progress?: string;
  cursor?: string;
  limit?: number;
  audio?: boolean;
  numbered?: boolean;
}

export function params(values: Record<string, string | undefined>): string {
  const entries: string[] = [];
  for (const key of Object.keys(values)) {
    const value = values[key];
    if (value) entries.push(key + '=' + encodeURIComponent(value));
  }
  return entries.length ? '?' + entries.join('&') : '';
}

export function catalog(q: Query): string {
  const common = {
    limit: String(q.limit ?? 24), library_id: q.library, q: q.text?.trim(), cursor: q.cursor, include_total: q.numbered === false ? undefined : "true"
  };
  if (q.category && !q.entity) return 'discovery/entities' + params({ ...common, kind: q.category });
  const sort = q.category === 'series' ? 'volume' : q.sort === 'relevance' && !common.q ? undefined : q.sort;
  return 'items' + params({
    ...common, sort, cards: 'true', listening: q.progress,
    author_id: q.category === 'authors' ? q.entity : undefined,
    narrator_id: q.category === 'narrators' ? q.entity : undefined,
    series_id: q.category === 'series' ? q.entity : undefined,
    has_audio: q.audio ? 'true' : undefined, availability: q.audio ? 'available' : undefined
  });
}

export async function allPages<T>(api: Client, url: string): Promise<T[]> {
  const items: T[] = [];
  let cursor = '';
  const seen = new Set<string>();
  do {
    if (seen.has(cursor)) throw new Error('站点重复返回了同一页');
    seen.add(cursor);
    const page = await api.get<Page<T>>(url + (cursor ? (url.includes('?') ? '&' : '?') +
      'cursor=' + encodeURIComponent(cursor) : ''));
    if (!Array.isArray(page.items)) throw new Error('列表格式不匹配');
    for (const item of page.items) items.push(item);
    cursor = page.next_cursor ?? '';
  } while (cursor);
  return items;
}

export async function libraries(api: Client): Promise<Library[]> {
  return allPages<Library>(api, 'libraries?limit=100');
}

export async function favorites(api: Client): Promise<Book[]> {
  const entries = await allPages<ShelfEntry>(api, 'me/shelf?limit=60&cards=true&recent=true');
  return entries.map(entry => entry.item);
}

export function isFavorite(book: Book, overrides: Map<string, boolean>): boolean {
  return overrides.get(book.item_id) ?? book.card?.favorite ?? book.favorite ?? false;
}

export function canDownload(site: Site, book: Book): boolean {
  return site.web_download !== false && !site.maintenance && book.availability === 'available' &&
    !!book.media_version_id && book.timeline?.media_version_id === book.media_version_id &&
    book.permissions?.download === true && book.card?.has_audio !== false;
}

export interface DownloadGrant {
  library: string;
  version: string;
}

export function permitted(grants: Map<string, DownloadGrant>, book: Book): boolean {
  const grant = grants.get(book.item_id);
  return !!grant && grant.version === book.media_version_id && grant.library === (book.library_id ?? '');
}

export function collectionPath(id?: string): string {
  return 'me/collections?named_only=true&include_tracks=true' +
    (id ? '&collection_id=' + safeId(id) + '&preview=true' : '&summary=true');
}

export function memberKey(entry: Entry, current: boolean = false): string {
  const track = current && entry.track ? entry.track.track_id : entry.source_track_id ?? entry.track?.track_id;
  return safeId(entry.item_id) + (track !== undefined ? '/' + safeId(track) : '');
}

export function playableEntry(entry: Entry): boolean {
  return entry.track_current !== false && entry.preview?.playable !== false && entry.preview?.has_audio !== false &&
    (!entry.source_track_id || !!entry.track) && (!entry.track || (!!entry.media_version_id && entry.track.duration_ms > 0));
}

export function missingEntries(existing: Entry[], adding: Entry[]): Entry[] {
  const keys = new Set<string>();
  for (const entry of existing) {
    keys.add(memberKey(entry));
    keys.add(memberKey(entry, true));
  }
  const additions: Entry[] = [];
  for (const entry of adding) {
    if (keys.has(memberKey(entry)) || keys.has(memberKey(entry, true))) continue;
    additions.push(entry);
    keys.add(memberKey(entry));
    keys.add(memberKey(entry, true));
  }
  return additions;
}

export function listCount(list: Collection): string {
  const tracks = list.track_count ?? list.items?.filter(e => e.track || e.source_track_id).length ?? 0;
  const books = Math.max(0, (list.item_count ?? list.items?.length ?? 0) - tracks);
  return !tracks ? books + ' 本' : (books ? books + ' 本 · ' : '') + tracks + ' 集';
}

// Collections are filtered by library access. Only replace the range the reader actually edited.
// Appends with an empty base add members, even when the complete collection is unavailable.
export function collectionBody(original: Collection, name: string, entries: Entry[], tracks: boolean): string {
  const title = name.trim();
  if (!title) throw new Error('请填写书单名称');
  if (original.collection_id === '00000000-0000-0000-0000-000000000000') throw new Error('无法编辑系统书单');
  const old = original.items ?? [];
  const before = old.map(e => memberKey(e));
  const after = entries.map(e => memberKey(e));
  if (new Set(after).size !== after.length) throw new Error('书单中有重复条目');
  let prefix = 0;
  let end = before.length;
  let incoming = after.length;
  while (prefix < Math.min(end, incoming) && before[prefix] === after[prefix]) prefix++;
  if (incoming <= end) {
    while (end > prefix && incoming > prefix && before[end - 1] === after[incoming - 1]) {
      end--;
      incoming--;
    }
  }
  const base = old.slice(prefix, end);
  const changed = entries.slice(prefix, incoming);
  const member = (e: Entry) => ({ item_id: e.item_id, track_id: e.source_track_id ?? e.track?.track_id });
  if (tracks) {
    return JSON.stringify({ name: title, expected_revision: original.revision,
      entries: changed.map(member), base_entries: base.map(member) });
  }
  if (entries.concat(old).some(e => e.track || e.source_track_id)) throw new Error('站点暂不支持修改含有单集的书单');
  return JSON.stringify({ name: title, expected_revision: original.revision,
    item_ids: changed.map(e => e.item_id), base_item_ids: base.map(e => e.item_id) });
}

export function episodeSelection(entries: Entry[]): string {
  if (!entries.length || !entries[0].track) return '整本专辑';
  const ranges: string[] = [];
  let start = 0;
  let last = 0;
  for (const entry of entries) {
    const n = entry.track?.ordinal;
    if (!n || n <= last) return '已选 ' + entries.length + ' 集';
    if (start && n !== last + 1) {
      ranges.push(start === last ? String(start) : start + '–' + last);
      start = n;
    }
    if (!start) start = n;
    last = n;
  }
  ranges.push(start === last ? String(start) : start + '–' + last);
  return '第 ' + ranges.join('、') + ' 集';
}

export function episodeMatch(number: number, label: string, query: string): boolean {
  const text = query.trim();
  if (!text) return true;
  const range = /^(\d+)\s*[-~至–]\s*(\d+)$/.exec(text);
  if (range) return number >= Number(range[1]) && number <= Number(range[2]);
  if (/^\d+$/.test(text)) return Number(text) === number;
  return label.toLowerCase().includes(text.toLowerCase());
}

export function discover(items: Book[], seed: string): Book[] {
  const rank = (book: Book): number => {
    const text = seed + book.item_id;
    let hash = 2166136261;
    for (let i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 16777619);
    return hash >>> 0;
  };
  return items.slice().sort((a, b) => rank(a) - rank(b));
}

export interface CatalogWindow<T> {
  items: T[];
  trail: string[];
  next?: string;
  page: number;
  total?: number;
  numbered: boolean;
}

export async function readPage<T>(api: Client, query: Query, destination: string[],
  key: (entry: T) => string): Promise<CatalogWindow<T>> {
  let trail = destination;
  let cursor = trail[trail.length - 1];
  let numbered = query.numbered !== false;
  while (true) {
    let page: Page<T>;
    try {
      page = await api.get<Page<T>>(catalog({ ...query, numbered, cursor }));
    } catch (e) {
      if (!(e instanceof ApiError && e.status === 400)) throw e;
      if (cursor) {
        trail = [];
        cursor = '';
        continue;
      }
      if (!numbered) throw e;
      numbered = false;
      continue;
    }
    if (cursor && !page.items.length) {
      trail = [];
      cursor = '';
      continue;
    }
    const seen = new Set<string>();
    const items = page.items.filter((item: T) => {
      const id = key(item);
      if (seen.has(id)) return false;
      seen.add(id);
      return true;
    });
    return { items, trail, numbered, page: page.current_page || trail.length + 1, total: page.total_pages,
      next: page.next_cursor && !trail.includes(page.next_cursor) ? page.next_cursor : undefined };
  }
}

import { Download, validCopy } from './Downloads';
import { memberKey } from './Library';
import { Book, Collection, Entry, people, Track } from './Models';
import { ApiError, NetworkError, safeId } from './Site';
import { Store } from './Store';
import { Resume } from './Sync';

export function unavailable(error: Error): boolean {
  return error instanceof NetworkError || error instanceof ApiError && [408, 502, 503, 504].includes(error.status);
}

export function offlineTitles(copies: Download[], history: Resume[], recentOnly: boolean = false): Book[] {
  const ready = new Map<string, Download>();
  for (const row of copies) if (validCopy(row)) ready.set(row.item.item_id, row);
  const books: Book[] = [];
  for (const saved of history) {
    const row = ready.get(saved.book.item_id);
    if (!row || saved.position.media_version_id !== row.version) continue;
    const item = row.item;
    books.push({ ...item, card: { ...item.card, progress_ms: saved.position.book_ms } });
    ready.delete(item.item_id);
  }
  if (!recentOnly) ready.forEach(row => books.push(row.item));
  return books;
}

// Show the local journal immediately. An acknowledged (even empty) server
// shelf supersedes all rows except newer, still unconfirmed listening.
export function continueBooks(history: Resume[], library: string, confirmed?: Book[]): Book[] {
  const list: Book[] = [];
  const items = new Set<string>();
  for (const row of history) {
    const book = row.book;
    if (confirmed && !row.pending || library && book.library_id !== library ||
      row.position.media_version_id !== book.media_version_id || items.has(book.item_id)) continue;
    items.add(book.item_id);
    list.push({ ...book, card: { ...book.card, progress_ms: row.position.book_ms } });
    if (list.length === 12) break;
  }
  for (const book of confirmed ?? []) {
    if (items.has(book.item_id)) continue;
    items.add(book.item_id);
    list.push(book);
  }
  return list;
}

export function matchesBook(book: Book, text: string): boolean {
  const words = text.trim().toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return true;
  const fields = [book.title, people(book), people(book, true)].concat(book.series?.map(s => s.name) ?? [])
    .map(s => s.toLowerCase());
  return words.every(word => fields.some(field => field.includes(word)));
}

function episode(entry: Entry): boolean {
  return !!entry.track || !!entry.source_track_id;
}

// A whole book and its selected tracks are independent slots. Sort only within
// the selected tracks, retaining the first occurrence of each album.
export function albumOrder(items: Entry[]): Entry[] {
  const groups = new Map<string, Entry[]>();
  for (const row of items) {
    const key = row.item_id + (episode(row) ? '/tracks' : '');
    let slot = groups.get(key);
    if (!slot) {
      slot = [];
      groups.set(key, slot);
    }
    slot.push(row);
  }
  const out: Entry[] = [];
  for (const group of Array.from(groups.values())) {
    group.sort((a, b) => (a.track?.ordinal ?? a.track?.offset_ms ?? 0) - (b.track?.ordinal ?? b.track?.offset_ms ?? 0));
    for (const item of group) out.push(item);
  }
  return out;
}

export function albumEdge(items: Entry[], index: number, direction: number): number {
  const entry = items[index];
  if (!entry || !episode(entry) || Math.abs(direction) !== 1) return index;
  while (items[index + direction]?.item_id === entry.item_id && episode(items[index + direction])) index += direction;
  return index;
}

export function moveAlbum(items: Entry[], index: number, direction: number): Entry[] {
  const out = items.slice();
  if (!items[index]) return out;
  if (direction === 0) {
    out.splice(index, 1);
    return out;
  }
  if (Math.abs(direction) !== 1) return out;
  return placeAlbum(items, index, albumEdge(items, index, direction) + direction);
}

export function placeAlbum(items: Entry[], index: number, destination: number): Entry[] {
  const out = items.slice();
  if (!items[index] || !items[destination]) return out;
  const start = albumEdge(items, index, -1);
  const end = albumEdge(items, index, 1);
  if (destination >= start && destination <= end) return out;
  const direction = destination < start ? -1 : 1;
  const edge = albumEdge(items, destination, direction);
  const moving = out.splice(start, end - start + 1);
  const at = direction < 0 ? edge : edge + 1 - moving.length;
  return out.slice(0, at).concat(moving, out.slice(at));
}

interface Member {
  item: string;
  track?: string;
  current?: string;
  version?: string;
}

interface Order {
  id: string;
  name: string;
  revision: number;
  parts: number;
}

const INDEX = 'collectionIndex';
const CHUNK = 160;
const box = (id: string): string => 'collectionOrder/' + safeId(id);
const key = (n: number): string => String(n).padStart(8, '0');

// Keep identifiers in the encrypted account store. Never copy a book description,
// timeline, media URL or entitlement from an online collection into this cache.
export class Orders {
  private owner: string;
  private db: Store;

  constructor(owner: string, db: Store) {
    this.owner = owner;
    this.db = db;
  }

  remember(list: Collection): void {
    const id = safeId(list.collection_id);
    const name = list.name?.trim();
    if (!name || !list.items || list.local || !Number.isSafeInteger(list.revision)) return;
    const before = this.db.read<Order>(this.owner, INDEX, id);
    if (before && before.revision > list.revision) return;
    const members: Member[] = [];
    for (const row of list.items) {
      if (row.track_current === false || (row.source_track_id && !row.track)) continue;
      const m: Member = { item: safeId(row.item_id) };
      if (row.track) {
        m.track = safeId(row.source_track_id ?? row.track.track_id);
        m.current = safeId(row.track.track_id);
        m.version = row.media_version_id;
      }
      members.push(m);
    }
    const order: Order = { id, name, revision: list.revision, parts: Math.ceil(members.length / CHUNK) };
    this.db.transaction(() => {
      for (let i = 0; i < order.parts; i++) {
        this.db.write(this.owner, box(id), key(i), members.slice(i * CHUNK, (i + 1) * CHUNK));
      }
      for (let i = order.parts; i < (before?.parts ?? 0); i++) this.db.remove(this.owner, box(id), key(i));
      this.db.write(this.owner, INDEX, id, order);
    });
  }

  forget(id: string): void {
    const order = this.db.read<Order>(this.owner, INDEX, id);
    if (!order) return;
    this.db.transaction(() => {
      for (let i = 0; i < order.parts; i++) this.db.remove(this.owner, box(id), key(i));
      this.db.remove(this.owner, INDEX, id);
    });
  }

  retain(lists: Collection[]): void {
    const present = new Set(lists.map(v => v.collection_id));
    for (const order of this.db.list<Order>(this.owner, INDEX)) {
      if (!present.has(order.id)) this.forget(order.id);
    }
  }

  available(copies: Download[], read: (item: string) => Book | undefined, id?: string): Collection[] {
    const ready = new Map<string, Download>();
    const tracks = new Map<string, Map<string, Track>>();
    for (const row of copies) if (validCopy(row)) ready.set(row.item.item_id, row);
    if (!ready.size) return [];
    const index = id ? [this.db.read<Order>(this.owner, INDEX, safeId(id))] : this.db.list<Order>(this.owner, INDEX);
    const result: Collection[] = [];
    for (const order of index) {
      if (!order) continue;
      const items: Entry[] = [];
      const seen = new Set<string>();
      const parts = this.db.list<Member[]>(this.owner, box(order.id));
      if (parts.length !== order.parts) continue;
      for (const part of parts) {
        for (const member of part) {
          const copy = ready.get(member.item);
          if (!copy || copy.item.media_version_id !== copy.version) continue;
          const book = copy.item;
          const entry: Entry = { item_id: member.item, title: book.title, media_version_id: copy.version,
            preview: { duration_ms: book.duration_ms, cover_url: book.cover?.url, has_audio: true } };
          if (member.track) {
            if (member.version && member.version !== copy.version) continue;
            let lookup = tracks.get(member.item);
            if (!lookup) {
              lookup = new Map<string, Track>();
              const detail = read(member.item);
              if (detail?.item_id === member.item && detail.timeline?.media_version_id === copy.version) {
                for (const t of detail.timeline.tracks) lookup.set(t.track_id, t);
              }
              tracks.set(member.item, lookup);
            }
            const track = lookup.get(member.current ?? member.track);
            if (!track) continue;
            entry.source_track_id = member.track;
            entry.track = track;
          }
          const resolved = memberKey(entry, true);
          if (!seen.has(resolved)) items.push(entry);
          seen.add(resolved);
        }
      }
      if (items.length) result.push({ collection_id: order.id, name: order.name, revision: order.revision,
        item_count: items.length, items: albumOrder(items), local: true });
    }
    return result.sort((a, b) => (a.name ?? '').localeCompare(b.name ?? ''));
  }
}

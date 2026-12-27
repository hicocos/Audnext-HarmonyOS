import { Book, Bookmark, Point } from './Models';
import { allPages } from './Library';
import { ApiError, Client, explain, safeId } from './Site';
import { Services, Store } from './Store';
import { bookmarkText, BookClock, samePoint } from './Timeline';

interface Change {
  key: string;
  text: string | null;
  path: string;
  method: string;
  body?: string;
}

export interface Note {
  local: string;
  item: Book;
  position: Point;
  chapter?: string;
  updated: number;
  desired: string | null;
  remote?: Bookmark;
  operation?: Change;
  issue?: string;
}

export interface Comparison {
  local: Note;
  remote?: Bookmark;
}

export function dirty(note: Note): boolean {
  return !!note.operation || note.desired !== (note.remote?.note ?? null);
}

export function asMark(note: Note): Bookmark {
  return { bookmark_id: note.local, position: note.position, note: note.desired ?? note.remote?.note ?? '',
    revision: note.remote?.revision ?? 0, pending: dirty(note), issue: note.issue };
}

function slim(book: Book): Book {
  return { item_id: safeId(book.item_id), title: book.title, cover: book.cover, media_version_id: book.media_version_id };
}

function label(book: Book, point: Point): string | undefined {
  if (book.timeline?.media_version_id !== point.media_version_id) return undefined;
  return new BookClock(book.timeline).chapter(point.book_ms).title;
}

function checked(mark: Bookmark): Bookmark {
  safeId(mark.bookmark_id);
  if (!Number.isSafeInteger(mark.revision) || mark.revision < 1 || !mark.position?.media_version_id ||
    !Number.isSafeInteger(mark.position.book_ms) || mark.position.book_ms < 0 || typeof mark.note !== 'string') {
    throw new Error('站点返回的书签信息不完整');
  }
  return mark;
}

function operation(note: Note, key: string): Change {
  const base = note.remote;
  const path = 'items/' + safeId(note.item.item_id) + '/bookmarks' + (base ? '/' + safeId(base.bookmark_id) : '');
  const text = note.desired;
  if (base && text === null) {
    return { method: 'DELETE', path: path + '?expected_revision=' + base.revision, key, text };
  }
  const body = base ? { note: text, expected_revision: base.revision } : { note: text, position: note.position };
  return { method: base ? 'PATCH' : 'POST', path, key, body: JSON.stringify(body), text };
}

// One record contains the latest edit, the last server acknowledgement and an immutable retry.
// Local edits do not wait for network I/O. All remote snapshots and writes are serialized per owner.
export class Notes {
  private client: Client;
  private db: Store;
  private system: Services;
  private sequence: Promise<void> = Promise.resolve();
  private flushing?: Promise<void>;
  private requested = false;
  private stopped = false;
  onChange?: () => void;

  constructor(client: Client, db: Store, system: Services) {
    this.client = client;
    this.db = db;
    this.system = system;
  }

  stop(): void {
    this.stopped = true;
  }

  private ordered<T>(task: () => Promise<T>): Promise<T> {
    const job = this.sequence.then(async () => {
      if (this.stopped) throw new Error('本站账号已切换');
      return task();
    });
    this.sequence = job.then(() => {}, () => {});
    return job;
  }

  list(item?: string): Note[] {
    return this.db.list<Note>(this.client.owner, 'notes', undefined, item)
      .sort((a, b) => b.updated - a.updated);
  }

  pending(): Note[] {
    return this.db.ranked<Note>(this.client.owner, 'notes', 1).filter(n => dirty(n));
  }

  marks(item: string): Bookmark[] {
    return this.list(item).filter(n => n.desired !== null).map(asMark)
      .sort((a, b) => a.position.book_ms - b.position.book_ms);
  }

  get(key: string): Note | undefined {
    return this.db.read<Note>(this.client.owner, 'notes', key);
  }

  private store(note: Note): void {
    if (note.desired === null && !note.remote && !note.operation) {
      this.db.remove(this.client.owner, 'notes', note.local);
    } else this.db.write(this.client.owner, 'notes', note.local, note,
      dirty(note) ? Math.max(1, note.updated) : 0, note.item.item_id);
  }

  edit(book: Book, position: Point, text: string | null, original?: Bookmark): string {
    if (this.stopped) throw new Error('本站账号已切换');
    const desired = text === null ? null : bookmarkText(text, position, book.title, book.timeline);
    const note = original ? this.get(original.bookmark_id) : undefined;
    if (original && (!note || note.item.item_id !== book.item_id || note.desired !== original.note ||
      !samePoint(note.position, position) || note.issue)) throw new Error('书签已变更，请在书签汇总中重新打开');
    if (!original && !desired) throw new Error('没有可删除的书签');
    if (!original && book.timeline && !samePoint(position, new BookClock(book.timeline).point(position.book_ms))) {
      throw new Error('书签位置已失效');
    }
    const saved: Note = note ? { ...note, desired, updated: Date.now() } :
      { local: this.system.id(), item: slim(book), position, updated: Date.now(), chapter: label(book, position), desired };
    this.store(saved);
    this.onChange?.();
    return saved.local;
  }

  private async snapshot(book: Book): Promise<Map<string, Bookmark>> {
    const items = await allPages<Bookmark>(this.client, 'items/' + safeId(book.item_id) + '/bookmarks?limit=100');
    const marks = new Map<string, Bookmark>();
    for (const mark of items) marks.set(mark.bookmark_id, checked(mark));
    return marks;
  }

  refresh(book: Book): Promise<Bookmark[]> {
    return this.ordered(async () => {
      const remote = await this.snapshot(book);
      if (this.stopped) return [];
      const existing = this.list(book.item_id);
      const uncertain = existing.some(n => !n.remote && n.operation);
      const item = slim(book);
      const clock = book.timeline ? new BookClock(book.timeline) : undefined;
      const chapter = (point: Point): string | undefined => {
        return clock?.data.media_version_id === point.media_version_id ? clock.chapter(point.book_ms).title : undefined;
      };
      this.db.transaction(() => {
        for (const note of existing) {
          if (!note.remote) continue;
          const id = note.remote.bookmark_id;
          const current = remote.get(id);
          remote.delete(id);
          if (dirty(note)) continue;
          if (!current) this.db.remove(this.client.owner, 'notes', note.local);
          else if (current.revision !== note.remote.revision || note.item.title !== item.title || (!note.chapter && clock)) {
            this.store({ ...note, item, desired: current.note, remote: current, position: current.position,
              chapter: chapter(current.position) ?? note.chapter, updated: current.revision === note.remote.revision ? note.updated : Date.now() });
          }
        }
        // A successful POST with a lost response may already be in this snapshot.
        if (!uncertain) {
          for (const mark of Array.from(remote.values())) {
            this.store({ item, local: this.system.id(), position: mark.position, updated: Date.now(),
              chapter: chapter(mark.position), desired: mark.note, remote: mark });
          }
        }
      });
      return this.marks(book.item_id);
    });
  }

  private async push(note: Note): Promise<void> {
    const change = note.operation ?? operation(note, this.system.id());
    if (!note.operation) this.store({ ...note, operation: change });
    let acknowledged: Bookmark | undefined;
    try {
      const result = await this.client.json<Bookmark>(change.method, change.path, change.body, change.key);
      if (change.text !== null) {
        acknowledged = checked(result);
        if (!samePoint(acknowledged.position, note.position) ||
          (note.remote && acknowledged.bookmark_id !== note.remote.bookmark_id)) throw new Error('收到的书签与本机记录不匹配');
      }
    } catch (e) {
      if (this.stopped) return;
      if (!(e instanceof ApiError) || e.status >= 500 || [401, 408, 429].includes(e.status)) throw e;
      if (change.method === 'DELETE' && e.status === 404) {
        // A hidden book is also a 404. Verify that it is still readable before accepting deletion.
        await this.client.get<Book>('items/' + safeId(note.item.item_id));
      } else {
        const saved = this.get(note.local);
        if (saved?.operation?.key === change.key) {
          this.store({ ...saved, issue: explain(e), operation: undefined });
          this.onChange?.();
        }
        return;
      }
    }
    if (this.stopped) return;
    const saved = this.get(note.local);
    if (saved?.operation?.key !== change.key) return;
    this.store({ ...saved, operation: undefined, remote: acknowledged, issue: undefined,
      desired: saved.desired === change.text ? acknowledged?.note ?? null : saved.desired });
    this.onChange?.();
  }

  flush(): Promise<void> {
    if (this.flushing) {
      this.requested = true;
      return this.flushing;
    }
    this.flushing = this.ordered(async () => {
      do {
        this.requested = false;
        const queue = this.pending().filter(n => !n.issue);
        for (const row of queue) {
          let current = this.get(row.local);
          while (!this.stopped && current && dirty(current) && !current.issue) {
            await this.push(current);
            current = this.get(row.local);
          }
        }
      } while (this.requested && !this.stopped);
    }).finally(() => { this.flushing = undefined; });
    return this.flushing;
  }

  compare(key: string): Promise<Comparison> {
    return this.ordered(async () => {
      const local = this.get(key);
      if (!local?.issue) throw new Error('书签已更改，请重新打开');
      const remote = local.remote ? (await this.snapshot(local.item)).get(local.remote.bookmark_id) : undefined;
      return { local, remote };
    });
  }

  resolve(shown: Comparison, choice: 'local' | 'server' | 'both'): Promise<void> {
    return this.ordered(async () => {
      const local = shown.local;
      const remote = local.remote ? (await this.snapshot(local.item)).get(local.remote.bookmark_id) : undefined;
      if (this.stopped) return;
      if (JSON.stringify(remote) !== JSON.stringify(shown.remote)) throw new Error('其他设备刚修改了书签，请重新对照');
      if (JSON.stringify(this.get(local.local)) !== JSON.stringify(local)) throw new Error('本机书签已变化，请重新对照');
      this.db.transaction(() => {
        if (choice === 'both') {
          if (!remote || !local.desired) throw new Error('无法同时保留两份笔记');
          this.store({ ...local, local: this.system.id(), remote: undefined, updated: Date.now(), issue: undefined });
        }
        this.store({ ...local, desired: choice === 'local' ? local.desired : remote?.note ?? null,
          position: remote?.position ?? local.position, issue: undefined, remote, updated: Date.now() });
      });
      this.onChange?.();
    });
  }
}

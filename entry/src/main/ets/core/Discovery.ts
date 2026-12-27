import { Book, Page } from './Models';
import { catalog, discover } from './Library';
import { Client } from './Site';

interface Batch {
  page?: Page<Book>;
  error?: Error;
}

export interface Selection {
  carousel: Book[];
  strip: Book[];
}

export function selection(items: Book[]): Selection {
  const split = Math.min(12, Math.max(3, Math.floor(items.length / 2))) + 1;
  return {
    carousel: items.length <= split ? items : items.slice(0, 1).concat(items.slice(split)),
    strip: items.slice(1, split)
  };
}

export function daySeed(owner: string, library: string): string {
  return new Date().toDateString() + '/' + owner + '/' + library + '/';
}

// Page independently: adding recommendations never reshuffles the original strip.
export class Discovery {
  private api: Client;
  private library: string;
  private seed: string;
  private used = new Set<string>();
  private cursors = new Set<string>();
  private cursor = '';
  private other: Book[] = [];
  private page = 0;
  items: Book[] = [];
  unheard = true;

  constructor(api: Client, library: string) {
    this.api = api;
    this.library = library;
    this.seed = daySeed(api.owner, library);
  }

  get more(): boolean { return this.cursor.length > 0; }

  get roaming(): Book[] {
    return this.other.filter(book => !this.used.has(book.item_id)).slice(0, 6);
  }

  private async read(unheard: boolean, cursor: string = ''): Promise<Batch> {
    try {
      const page = await this.api.get<Page<Book>>(catalog({ library: this.library, audio: true, limit: 30,
        numbered: false, cursor, progress: unheard ? 'not_started' : undefined }));
      if (!Array.isArray(page.items)) throw new Error('书目列表格式不匹配');
      return { page };
    } catch (e) {
      return { error: e as Error };
    }
  }

  private append(page: Page<Book>): void {
    const books: Book[] = [];
    for (const book of page.items) {
      if (!book?.item_id || this.used.has(book.item_id)) continue;
      books.push(book);
      this.used.add(book.item_id);
    }
    this.items = this.items.concat(discover(books, this.seed + this.page++));
    const next = page.next_cursor ?? '';
    this.cursor = this.cursors.has(next) || !books.length ? '' : next;
    this.cursors.add(next);
  }

  async load(): Promise<void> {
    const result = await Promise.all([this.read(true), this.read(false)]);
    const unheard = result[0].page;
    const all = result[1].page;
    if (!unheard && !all) throw result[0].error ?? result[1].error ?? new Error('未能加载推荐');
    this.unheard = !!unheard?.items.length;
    if (this.unheard && all) {
      const unique = new Set<string>();
      this.other = discover(all.items.filter(book => {
        if (!book?.item_id || unique.has(book.item_id)) return false;
        unique.add(book.item_id);
        return true;
      }), this.seed + 'explore');
    }
    this.append(this.unheard ? unheard! : all ?? { items: [] });
  }

  async next(): Promise<void> {
    if (!this.more) return;
    const batch = await this.read(this.unheard, this.cursor);
    if (batch.error) throw batch.error;
    if (batch.page) this.append(batch.page);
  }
}

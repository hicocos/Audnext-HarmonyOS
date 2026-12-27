import { Book, EntityAvatar, Page, Person } from './Models';
import { catalog, Query } from './Library';
import { Client } from './Site';

export function seriesLabel(series: Person): string {
  const sequence = series.sequence?.trim() || (series.volume ? String(series.volume) : '');
  return series.name + (sequence ? ' · ' + sequence : '');
}

export function volumeLabel(book: Book): string {
  const volume = book.card?.series_volume;
  return volume && Number.isSafeInteger(volume) && volume > 0 ? '第 ' + volume + ' 卷' : '';
}

export function personImage(avatar?: EntityAvatar): string {
  // Only the authenticated, station-hosted image endpoint accepts reader cookies.
  if (!avatar || avatar.url || !/^[A-Za-z0-9_-]{1,128}$/.test(avatar.avatar_id)) return '';
  return '/api/v1/discovery/avatars/' + avatar.avatar_id;
}

export function selectedOrder(browse: string, relevance: boolean, text: string, recent: boolean): string {
  if (text.trim() && relevance) return 'relevance';
  return browse === 'recent' && recent ? 'recent' : 'title';
}

const entities: Record<string, string> = {
  amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0', emsp: '\u2003', ensp: '\u2002',
  hellip: '…', mdash: '—', ndash: '–', ldquo: '“', rdquo: '”', lsquo: '‘', rsquo: '’', middot: '·'
};

function entity(raw: string, code: string): string {
  if (code[0] !== '#') return Object.prototype.hasOwnProperty.call(entities, code) ? entities[code] : raw;
  const n = code[1].toLowerCase() === 'x' ? parseInt(code.slice(2), 16) : Number(code.slice(1));
  if (n <= 0 || n > 0x10FFFF || (n >= 0xD800 && n <= 0xDFFF)) return raw;
  return String.fromCodePoint(n);
}

// Advance past non-visible blocks once. Repeated, unterminated script tags
// must not rescan the whole description for every possible opening tag.
function descriptionBody(text: string): string {
  const tags = /<!--|<[a-z!/][^<>]{0,4096}>/gi;
  const lines: string[] = [];
  const part: string[] = [];
  let cursor = 0;
  let match = tags.exec(text);
  if (!match) return text;
  const paragraph = (): void => {
    const content = part.join('').trim();
    if (content) lines.push(content);
    part.length = 0;
  };
  while (match) {
    const token = match[0];
    part.push(text.slice(cursor, match.index));
    if (token === '<!--') {
      const stop = text.indexOf('-->', tags.lastIndex);
      tags.lastIndex = stop < 0 ? text.length : stop + 3;
    } else if (/^<(script|style)\b/i.test(token)) {
      const end = /^<script/i.test(token) ? /<\/script\s*>/gi : /<\/style\s*>/gi;
      end.lastIndex = tags.lastIndex;
      tags.lastIndex = end.exec(text) ? end.lastIndex : text.length;
    } else if (/^<br\b/i.test(token)) part.push('\n');
    else if (/^<\/?(?:p|div|h[1-6]|ul|ol|li|blockquote|tr|section|article)\b/i.test(token)) paragraph();
    cursor = tags.lastIndex;
    match = tags.exec(text);
  }
  part.push(text.slice(cursor));
  paragraph();
  return lines.join('\n').replace(/&(#\d{1,7}|#x[0-9a-f]{1,6}|[a-z]{2,12});/gi, entity);
}

// Convert descriptions to plain text only. Never render station HTML in a Web view.
export function albumDescription(raw: string): string {
  const text = descriptionBody(raw.replace(/\r\n?/g, '\n'));
  return text.replace(/\x60r\x60n/g, '\n').replace(/\x60n\x60n/g, '\n\n')
    .replace(/\x60n(?![a-zA-Z0-9_\x60])/g, '\n').trim();
}

export function relatedQuery(book: Book): Query | undefined {
  const series = book.series?.[0];
  const author = book.authors?.[0];
  const first = series ?? author ?? book.narrators?.[0];
  if (!first?.id) return undefined;
  return { category: series ? 'series' : author ? 'authors' : 'narrators', entity: first.id,
    sort: series ? 'volume' : 'title', numbered: false };
}

export class Works {
  private api: Client;
  private query: Query;
  private exclude: string;
  private seen = new Set<string>();
  private cursors = new Set<string>();
  private cursor = '';
  private loading = false;
  items: Book[] = [];
  more = true;

  constructor(api: Client, query: Query, exclude: string = '') {
    this.api = api;
    this.query = query;
    this.exclude = exclude;
  }

  async load(): Promise<void> {
    if (this.loading || !this.more) return;
    this.loading = true;
    try {
      const page = await this.api.get<Page<Book>>(catalog({ ...this.query, cursor: this.cursor, numbered: false }));
      if (!Array.isArray(page.items)) throw new Error('作品列表格式不匹配');
      const fresh: Book[] = [];
      for (const book of page.items) {
        if (!book.item_id || book.item_id === this.exclude || this.seen.has(book.item_id)) continue;
        this.seen.add(book.item_id);
        fresh.push(book);
      }
      this.items = this.items.concat(fresh);
      this.cursor = page.next_cursor ?? '';
      this.more = !!this.cursor && !this.cursors.has(this.cursor);
      this.cursors.add(this.cursor);
    } finally {
      this.loading = false;
    }
  }
}

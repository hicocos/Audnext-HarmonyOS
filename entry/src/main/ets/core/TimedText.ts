import { Book, Track } from './Models';
import { Store } from './Store';
import { clamp } from './Timeline';
import { safeId } from './Site';

export interface Cue {
  start: number;
  end: number;
  text: string;
}

export interface TimedText {
  name: string;
  origin: number;
  limit: number;
  shift: number;
  cues: Cue[];
}

interface Line {
  at: number;
  until?: number;
  text: string;
}

const LIMIT = 4 * 1024 * 1024;
const LARGE = '字幕过长，请按音轨拆分';

export function subtitleTime(text: string): number | undefined {
  const parts = /^(?:(\d{1,6}):)?(\d{1,6}):(\d{1,2})(?:[.,](\d{1,3}))?$/.exec(text.trim());
  if (!parts || Number(parts[3]) >= 60 || (parts[1] && Number(parts[2]) >= 60)) return undefined;
  return ((Number(parts[1] ?? 0) * 60 + Number(parts[2])) * 60 + Number(parts[3])) * 1000 +
    Number((parts[4] ?? '').padEnd(3, '0'));
}

function plain(text: string): string {
  return text.replace(/<\/?(?:i|u|b|ruby|rt|c|v|lang|font|br)(?:\b|\.)[^<>]{0,150}>|<\d[\d:.,]{2,17}>|\{\\[^}]{1,200}\}/gi, '')
    .replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&')
    .replace(/\u0000/g, '').trim().slice(0, 2048);
}

function timed(rows: string[]): Line[] {
  const found: Line[] = [];
  let i = 0;
  while (i < rows.length) {
    const row = rows[i++].trim();
    if (/^(NOTE(?: |$)|STYLE$|REGION$)/.test(row)) {
      while (i < rows.length && rows[i].trim()) i++;
      continue;
    }
    const arrow = row.indexOf('-->');
    if (arrow < 0) continue;
    const at = subtitleTime(row.slice(0, arrow));
    const until = subtitleTime(row.slice(arrow + 3).trim().split(/\s+/, 1)[0]);
    if (at === undefined || until === undefined || until <= at) continue;
    let lines = '';
    while (i < rows.length && rows[i].trim() && !rows[i].includes('-->')) {
      if (lines.length < 2048) lines += rows[i].slice(0, 2048) + '\n';
      i++;
    }
    const text = plain(lines);
    if (text) found.push({ at, until, text });
    if (found.length > 50000) throw new Error(LARGE);
  }
  return found;
}

function lyrics(rows: string[]): Line[] {
  const found: Line[] = [];
  const stamp = /\[(\d{1,6}):(\d{1,2})(?:[.,:](\d{1,3}))?\]/g;
  let shift = 0;
  let size = 0;
  for (const row of rows) {
    const offset = /\[offset:\s*([+-]?\d{1,8})\]/i.exec(row);
    if (offset) { shift = Number(offset[1]); break; }
  }
  for (const row of rows) {
    stamp.lastIndex = 0;
    const times: number[] = [];
    let end = 0;
    let match: RegExpExecArray | null;
    while ((match = stamp.exec(row)) !== null && times.length <= 100) {
      end = stamp.lastIndex;
      const t = subtitleTime(match[1] + ':' + match[2] + '.' + (match[3] || '0'));
      if (t !== undefined) times.push(t);
    }
    if (!times.length || times.length > 100) continue;
    const text = plain(row.slice(end, end + 4096));
    if (!text) continue;
    for (const t of times) {
      size += text.length;
      if (size > LIMIT || found.length >= 50000) throw new Error(LARGE);
      found.push({ at: Math.max(0, t - shift), text });
    }
  }
  return found;
}

export function parseSubtitles(text: string, name: string, duration: number, origin: number = 0): TimedText {
  if (!Number.isSafeInteger(duration) || duration <= 0 || !Number.isSafeInteger(origin) || origin < 0 ||
    !Number.isSafeInteger(origin + duration)) throw new Error('无效的音频时间范围');
  if (!text || text.length > LIMIT) throw new Error('请选择不超过 4 MB 的有效字幕文件');
  let separators = 0;
  for (let i = 0; i < text.length; i++) {
    if ((text[i] === '\r' || text[i] === '\n') && ++separators > 500000) throw new Error(LARGE);
  }
  const rows = text.replace(/^\uFEFF/, '').split(/\r\n?|\n/);
  const matches = text.includes('-->') ? timed(rows) : lyrics(rows);
  if (!matches.length) throw new Error('没有识别到时间轴，请选择 SRT、VTT 或 LRC 字幕');
  const sorted = matches.filter(row => row.at < duration).sort((a, b) => a.at - b.at);
  if (!sorted.length) throw new Error('字幕时间超出当前音频，请确认所选文件和时间范围');
  const cues: Cue[] = [];
  let i = 0;
  while (i < sorted.length) {
    const at = sorted[i].at;
    let end = 0;
    const seen = new Set<string>();
    let result = '';
    do {
      const row = sorted[i++];
      if (result.length < 2048 && !seen.has(row.text)) {
        seen.add(row.text);
        result += (result ? '\n' : '') + row.text;
      }
      end = Math.max(end, row.until ?? 0);
    } while (i < sorted.length && sorted[i].at === at);
    const next = sorted[i]?.at ?? duration;
    cues.push({ start: origin + at, end: origin + Math.min(next, end || next), text: result.slice(0, 2048) });
  }
  return { name: name.slice(0, 160), origin, limit: origin + duration, shift: 0, cues };
}

export function allowsShift(data: TimedText, shift: number): boolean {
  return Number.isSafeInteger(shift) && data.cues.length > 0 && shift > data.origin - data.cues[data.cues.length - 1].end &&
    shift < data.limit - data.cues[0].start;
}

export function lineAt(data: TimedText, position: number): number {
  let start = 0;
  let end = data.cues.length;
  while (start < end) {
    const mid = Math.floor((start + end) / 2);
    if (data.cues[mid].start <= position - data.shift) start = mid + 1;
    else end = mid;
  }
  return start - 1;
}

export function cuePosition(data: TimedText, index: number, end: boolean = false): number {
  const cue = data.cues[index];
  return clamp((end ? cue.end : cue.start) + data.shift, data.origin, data.limit - (end ? 0 : 1));
}

export function subtitleKey(book: Book, track?: Track): string {
  return safeId(book.item_id) + '/' + safeId(book.media_version_id ?? '') + '/' + (track ? safeId(track.track_id) : '@book');
}

interface IndexEntry {
  key: string;
  name: string;
  origin: number;
  limit: number;
  shift: number;
  parts: number;
  length: number;
}

// Keep rows small enough to fit into RDB result windows even for a 50,000-line book.
export class SubtitleStore {
  private owner: string;
  private db: Store;

  constructor(owner: string, db: Store) {
    this.owner = owner;
    this.db = db;
  }

  private remove(entry: IndexEntry): void {
    const box = 'cues/' + entry.key;
    for (let i = 0; i < entry.parts; i++) this.db.remove(this.owner, box, String(i));
    this.db.remove(this.owner, 'subtitles', entry.key);
  }

  clear(key?: string): void {
    const entries = this.db.list<IndexEntry>(this.owner, 'subtitles');
    this.db.transaction(() => {
      for (const entry of entries) if (!key || key === entry.key) this.remove(entry);
    });
  }

  // Only read this small index row for the shortcut on the player cover.
  has(key: string): boolean {
    return (this.db.read<IndexEntry>(this.owner, 'subtitles', key)?.length ?? 0) > 0;
  }

  total(): number {
    return this.db.list<IndexEntry>(this.owner, 'subtitles').reduce((v, e) => v + e.length, 0);
  }

  save(key: string, data: TimedText): void {
    if (!allowsShift(data, data.shift)) throw new Error('校时后所有字幕都超出了音频范围');
    this.db.transaction(() => {
      const before = this.db.read<IndexEntry>(this.owner, 'subtitles', key);
      if (before) this.remove(before);
      let part = 0;
      let first = 0;
      let length = 0;
      for (let i = 0; i < data.cues.length; i++) {
        length += data.cues[i].text.length + 64;
        if (length >= 90000 || i === data.cues.length - 1) {
          this.db.write(this.owner, 'cues/' + key, String(part++), data.cues.slice(first, i + 1));
          first = i + 1;
          length = 0;
        }
      }
      this.db.write<IndexEntry>(this.owner, 'subtitles', key, { key, name: data.name, origin: data.origin,
        limit: data.limit, shift: data.shift, parts: part, length: data.cues.length });
    });
  }

  shift(key: string, data: TimedText, offset: number): TimedText {
    const entry = this.db.read<IndexEntry>(this.owner, 'subtitles', key);
    if (!entry || entry.name !== data.name || entry.length !== data.cues.length) throw new Error('字幕已移除或替换');
    if (!allowsShift(data, offset)) throw new Error('校时后所有字幕都超出了音频范围');
    this.db.write(this.owner, 'subtitles', key, { ...entry, shift: offset });
    return { ...data, shift: offset };
  }

  load(key: string): TimedText | undefined {
    const data = this.db.read<IndexEntry>(this.owner, 'subtitles', key);
    if (!data) return undefined;
    const cues: Cue[] = [];
    for (let i = 0; i < data.parts; i++) {
      const rows = this.db.read<Cue[]>(this.owner, 'cues/' + key, String(i)) ?? [];
      for (const row of rows) cues.push(row);
    }
    if (!cues.length || cues.length !== data.length) throw new Error('字幕副本不完整，请重新选择文件');
    return { name: data.name, origin: data.origin, limit: data.limit, shift: data.shift, cues };
  }
}

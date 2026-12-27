import { Book, Point } from './Models';
import { Listening } from './Library';

export interface Heard {
  day: string;
  books?: number;
  ms: number;
}

export interface DailyBook {
  book: Book;
  ms: number;
  at: number;
  position: Point;
}

export interface Checkpoint {
  event_id: string;
  session_id: string;
  device_id: string;
  interval_start: Point;
  position: Point;
  listened_ms: number;
  client_at?: string;
  committed_at: string;
}

export interface Period {
  latest: Checkpoint;
  start: Point;
  heard: number;
  events: Checkpoint[];
}

export function pad(value: number): string {
  return String(value).padStart(2, '0');
}

export function dateKey(day: Date): string {
  return [day.getFullYear(), pad(day.getMonth() + 1), pad(day.getDate())].join('-');
}

export function stamp(value: string | number): string {
  const day = new Date(value);
  if (isNaN(day.getTime())) return '时间未知';
  return dateKey(day) + ' ' + pad(day.getHours()) + ':' + pad(day.getMinutes());
}

export function elapsed(ms: number): string {
  const minutes = Math.floor(ms / 60000);
  const hours = Math.floor(minutes / 60);
  if (!minutes) return (ms > 0 && ms < 1000 ? '不足 1 秒' : Math.floor(ms / 1000) + ' 秒');
  return (hours ? hours + ' 小时' : '') +
    (minutes % 60 ? (hours ? ' ' : '') + minutes % 60 + ' 分钟' : '');
}

export function readClock(text: string): number | undefined {
  const m = /^(?:(\d{1,7}):)?(\d{1,7}):(\d{1,2})$/.exec(text.trim().replace(/：/g, ':'));
  if (!m || Number(m[3]) >= 60 || (m[1] !== undefined && Number(m[2]) >= 60)) return undefined;
  return ((Number(m[1] ?? 0) * 60 + Number(m[2])) * 60 + Number(m[3])) * 1000;
}

// Split real listening time at local midnight. Calendar days can be 23 or 25 hours.
export function splitDays(end: number, ms: number): Heard[] {
  const result: Heard[] = [];
  let cursor = end - ms;
  while (cursor < end) {
    const current = new Date(cursor);
    const boundary = new Date(current.getFullYear(), current.getMonth(), current.getDate() + 1).getTime();
    const next = Math.min(boundary, end);
    if (next <= cursor) throw new Error('本机日期无效');
    result.push({ day: dateKey(current), ms: next - cursor });
    cursor = next;
  }
  return result;
}

function at(e: Checkpoint): number {
  return Date.parse(e.client_at ?? e.committed_at);
}

export function periods(events: Checkpoint[]): Period[] {
  const ids = new Set<string>();
  const batches = new Map<string, Checkpoint[]>();
  for (const event of events) {
    if (ids.has(event.event_id)) continue;
    ids.add(event.event_id);
    const batch = batches.get(event.committed_at) ?? [];
    batch.push(event);
    batches.set(event.committed_at, batch);
  }
  const groups: Period[] = [];
  let last: Checkpoint | undefined;
  for (const batch of Array.from(batches.values())) {
    batch.sort((a, b) => at(b) - at(a) || b.position.book_ms - a.position.book_ms);
    for (const e of batch) {
      const gap = last ? at(last) - at(e) : -1;
      if (!(last && last.session_id === e.session_id && last.device_id === e.device_id &&
        last.interval_start.media_version_id === e.position.media_version_id &&
        last.interval_start.book_ms === e.position.book_ms && gap >= 0 && gap <= last.listened_ms + 90000)) {
        groups.push({ latest: e, start: e.interval_start, heard: 0, events: [] });
      }
      const group = groups[groups.length - 1];
      group.heard += e.listened_ms;
      group.start = e.interval_start;
      group.events.push(e);
      last = e;
    }
  }
  return groups;
}

export function calendar(year: number, month: number): string[] {
  const first = new Date(year, month, 1);
  const days = new Date(year, month + 1, 0).getDate();
  const result = Array<string>((first.getDay() + 6) % 7).fill('');
  for (let i = 1; i <= days; i++) result.push(dateKey(new Date(year, month, i)));
  while (result.length % 7) result.push('');
  return result;
}

export function localDate(key: string): Date {
  if (!/^\d{4}-\d\d-\d\d$/.test(key)) throw new Error('日期格式无效');
  const date = new Date(Number(key.slice(0, 4)), Number(key.slice(5, 7)) - 1, Number(key.slice(-2)), 12);
  if (dateKey(date) !== key) throw new Error('日期超出范围');
  return date;
}

export function dateBefore(today: string, count: number): string {
  const d = localDate(today);
  d.setDate(d.getDate() - count);
  return dateKey(d);
}

// The station knows its current calendar date. Bucket labels may omit the
// year, and using 24-hour millisecond steps would shift DST transitions.
export function dailyWindow(data: Listening, today: string, zone: string, days: number): Heard[] {
  if (![7, 30].includes(days) || (data.days !== undefined && data.days !== days) || !Array.isArray(data.series) ||
    data.series.length !== days || (data.time_zone !== undefined && data.time_zone !== zone)) {
    throw new Error('站点返回的统计周期或时区不匹配');
  }
  const first = data.start_date ?? dateBefore(today, days - 1);
  return data.series.map((row, i) => {
    if (!Number.isSafeInteger(row.listened_ms) || row.listened_ms < 0 ||
      (row.books !== undefined && (!Number.isSafeInteger(row.books) || row.books < 0))) {
      throw new Error('站点返回的收听足迹不完整');
    }
    return { day: dateBefore(first, -i), ms: row.listened_ms, books: row.books ?? 0 };
  });
}

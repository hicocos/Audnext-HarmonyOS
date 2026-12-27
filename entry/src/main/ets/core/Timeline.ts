import { Chapter, Point, Timeline, Track } from './Models';

export function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(value, max));
}

export function clock(ms: number): string {
  const seconds = Math.max(0, Math.floor(ms / 1000));
  const hour = Math.floor(seconds / 3600);
  return (hour ? hour + ':' : '') + String(Math.floor(seconds / 60) % 60).padStart(2, '0') +
    ':' + String(seconds % 60).padStart(2, '0');
}

export function percent(at: number, duration?: number): string {
  if (!duration || duration <= 0) return '—';
  if (at <= 0) return '0%';
  if (at >= duration) return '100%';
  const ratio = at * 100 / duration;
  if (ratio < 0.01) return '<0.01%';
  return ratio > 99.99 ? '>99.99%' : ratio.toFixed(2) + '%';
}

function first(n: number, match: (index: number) => boolean): number {
  let left = 0;
  let right = n;
  while (left < right) {
    const mid = Math.floor((left + right) / 2);
    if (match(mid)) right = mid;
    else left = mid + 1;
  }
  return left;
}

export function samePoint(a: Point, b: Point): boolean {
  return a.media_version_id === b.media_version_id && a.track_id === b.track_id &&
    a.track_ms === b.track_ms && a.book_ms === b.book_ms;
}

export class BookClock {
  readonly data: Timeline;
  readonly sections: Chapter[];
  private ends: number[] = [];

  constructor(data: Timeline) {
    this.data = data;
    const bad = '站点返回的音频时间轴不完整';
    if (!data.media_version_id || !data.tracks?.length || !Number.isSafeInteger(data.duration_ms)) {
      throw new Error(bad);
    }
    let offset = 0;
    const ids = new Set<string>();
    for (const t of data.tracks) {
      if (!t.track_id || ids.has(t.track_id) || t.offset_ms !== offset ||
        !Number.isSafeInteger(t.duration_ms) || t.duration_ms <= 0) throw new Error(bad);
      ids.add(t.track_id);
      offset += t.duration_ms;
    }
    if (offset !== data.duration_ms) throw new Error(bad);
    this.sections = data.chapters?.length ? data.chapters : data.tracks.map((t: Track, i: number): Chapter => {
      return { chapter_id: t.track_id, start_ms: t.offset_ms, end_ms: t.offset_ms + t.duration_ms,
        title: t.label?.trim() || '第 ' + (i + 1) + ' 轨' };
    });
    let previous = 0;
    let end = 0;
    for (const c of this.sections) {
      if (!Number.isSafeInteger(c.start_ms) || !Number.isSafeInteger(c.end_ms) ||
        c.start_ms < previous || c.end_ms <= c.start_ms || c.end_ms > data.duration_ms) throw new Error(bad);
      previous = c.start_ms;
      // Embedded chapters can overlap. A prefix maximum keeps binary search valid.
      end = Math.max(end, c.end_ms);
      this.ends.push(end);
    }
  }

  track(ms: number): Track {
    const tracks = this.data.tracks;
    return tracks[Math.max(0, first(tracks.length, (i: number) => tracks[i].offset_ms > ms) - 1)];
  }

  point(ms: number): Point {
    if (!Number.isFinite(ms)) throw new Error('无效的播放位置');
    const at = clamp(Math.floor(ms), 0, this.data.duration_ms);
    const t = this.track(at);
    return { book_ms: at, media_version_id: this.data.media_version_id, track_id: t.track_id, track_ms: at - t.offset_ms };
  }

  index(ms: number): number {
    const at = Math.min(ms, this.data.duration_ms - 1);
    const pos = first(this.ends.length, (i: number) => this.ends[i] > at);
    return pos < this.sections.length && this.sections[pos].start_ms <= at ? pos : -1;
  }

  chapter(ms: number): Chapter {
    return this.sections[this.index(ms)] ?? { chapter_id: 'book', title: '整书', start_ms: 0, end_ms: this.data.duration_ms };
  }

  next(ms: number): number | undefined {
    return this.sections[first(this.sections.length, (i: number) => this.sections[i].start_ms > ms + 100)]?.start_ms;
  }

  previous(ms: number): number {
    const current = this.index(ms);
    const idx = current >= 0 ? current : first(this.sections.length, (i: number) => this.sections[i].start_ms >= ms);
    return this.sections[idx - 1]?.start_ms ?? 0;
  }

  endAfter(ms: number, count: number): number {
    const current = this.index(ms);
    const idx = current >= 0 ? current : first(this.sections.length, (i: number) => this.sections[i].start_ms >= ms);
    return this.sections[idx + count - 1]?.end_ms ?? this.data.duration_ms;
  }

  seekWithin(ms: number, fraction: number): number {
    const section = this.chapter(ms);
    const end = section.end_ms === this.data.duration_ms ? section.end_ms : section.end_ms - 1;
    return clamp(section.start_ms + Math.floor((section.end_ms - section.start_ms) * fraction), section.start_ms, end);
  }
}

// Empty bookmark notes are rejected by the server. Use the same default as the Android client.
export function bookmarkText(note: string, point: Point, title: string, timeline?: Timeline): string {
  const value = note.trim();
  if (value.length > 2048) throw new Error('书签笔记不能超过 2048 个字符');
  if (value) return value;
  const chapter = timeline && timeline.media_version_id === point.media_version_id
    ? new BookClock(timeline).chapter(point.book_ms).title.trim() : '';
  const suffix = ' · ' + clock(point.book_ms);
  return (chapter || title.trim() || '书签').slice(0, 2048 - suffix.length).replace(/[\uD800-\uDBFF]$/, '') + suffix;
}

import { Chapter } from './Models';
import { clamp } from './Timeline';

export interface Clip {
  left: number;
  right: number;
  whole: boolean;
}

export function initialClip(c: Chapter, duration: number, start: number = -1, end: number = -1): Clip {
  const left = start >= 0 && end > start ? start : c.start_ms;
  const right = end > left ? end : c.end_ms;
  const short = right - left < 2000;
  return {
    left: short ? clamp(left, 0, Math.max(0, duration - 2000)) : left,
    right: short ? Math.min(duration, left + 2000) : right,
    whole: short || left < c.start_ms || right > c.end_ms
  };
}

export function adjustClip(c: Chapter, duration: number, old: Clip, start: boolean, value: number): Clip {
  if (!Number.isFinite(value) || duration < 2000) return old;
  const left = start ? clamp(Math.round(value), 0, old.right - 2000) : old.left;
  const right = start ? old.right : clamp(Math.round(value), old.left + 2000, duration);
  return { left, right, whole: old.whole || left < c.start_ms || right > c.end_ms };
}

export function clipFromTouch(c: Chapter, duration: number, old: Clip, start: boolean, fraction: number): Clip {
  const left = old.whole ? 0 : c.start_ms;
  const right = old.whole ? duration : c.end_ms;
  const raw = left + clamp(fraction, 0, 1) * (right - left);
  const snapped = fraction <= 0 ? left : fraction >= 1 ? right : clamp(Math.round(raw / 1000) * 1000, left, right);
  return adjustClip(c, duration, old, start, snapped);
}

export function previousClip(c: Chapter, at: number): Clip {
  const left = Math.max(0, at - 30000);
  return { left, right: at, whole: left < c.start_ms || at > c.end_ms };
}

export interface SleepRecord {
  item: string;
  version: string;
  title: string;
  from: number;
  created: number;
  until?: number;
}

export function sleepRecord(start: SleepRecord, item: string, version: string, at: number): SleepRecord | undefined {
  const same = start.item === item && start.version === version;
  if (same && at === start.from) return undefined;
  return { ...start, until: same && at > start.from ? at : undefined };
}

export function earlier(record: SleepRecord, minutes: number): number | undefined {
  if (!record.until || !Number.isInteger(minutes) || minutes < 1 || minutes > 360) return undefined;
  const value = record.until - minutes * 60000;
  return value > record.from ? value : undefined;
}

import { Transport } from './Site';

export const VERSION = '0.0.2';
export const BUILD_NUMBER = 2;
export const PROJECT = 'https://github.com/hicocos/Audnext-HarmonyOS';

export interface UpdateSchedule {
  attemptedAt?: number;
  checkedAt?: number;
  available?: string;
  snoozed?: Record<string, number>;
}

const CHECK_INTERVAL = 6 * 60 * 60 * 1000;
const REMINDER_INTERVAL = 24 * 60 * 60 * 1000;

function recent(at: number | undefined, now: number, interval: number): boolean {
  return at !== undefined && at > 0 && now >= at && now - at < interval;
}

export function checkDue(schedule: UpdateSchedule, now: number): boolean {
  return !recent(schedule.attemptedAt, now, CHECK_INTERVAL) && !recent(schedule.checkedAt, now, CHECK_INTERVAL);
}

export function cachedRelease(schedule: UpdateSchedule, now: number): string {
  const tag = schedule.available ?? '';
  return recent(schedule.checkedAt, now, CHECK_INTERVAL) && newer(tag) ? tag : '';
}

export function canRemind(schedule: UpdateSchedule, tag: string, now: number): boolean {
  return newer(tag) && !recent(schedule.snoozed?.[tag.replace(/^v/, '')], now, REMINDER_INTERVAL);
}

export function snooze(schedule: UpdateSchedule, tag: string, now: number): void {
  if (!newer(tag)) return;
  const keep: Record<string, number> = {};
  const old = schedule.snoozed ?? {};
  for (const name of Object.keys(old)) {
    if (newer(name) && recent(old[name], now, REMINDER_INTERVAL)) keep[name] = old[name];
  }
  keep[tag.replace(/^v/, '')] = now;
  schedule.snoozed = keep;
}

interface GithubRelease {
  tag_name: string;
  draft: boolean;
  prerelease: boolean;
}

export function newer(tag: string, current: string = VERSION): boolean {
  if (!/^v?\d{1,8}\.\d{1,8}\.\d{1,8}$/.test(tag)) return false;
  const parts = tag.replace(/^v/, '').split('.');
  const local = current.split('.');
  for (let i = 0; i < 3; i++) {
    const diff = Number(parts[i]) - Number(local[i]);
    if (diff !== 0) return diff > 0;
  }
  return false;
}

// Deliberately use the raw transport, with no standing connection to a reader's site.
export async function checkRelease(transport: Transport): Promise<string> {
  const data = await transport.send({
    url: 'https://api.github.com/repos/hicocos/Audnext-HarmonyOS/releases/latest',
    method: 'GET', headers: { 'Accept': 'application/vnd.github+json', 'User-Agent': 'Audnext-HarmonyOS/' + VERSION },
    maxBytes: 512 * 1024
  });
  if (data.status !== 200) throw new Error('暂时无法读取 GitHub 发布信息');
  const release = JSON.parse(transport.decode(data.data)) as GithubRelease;
  if (typeof release.tag_name !== 'string' || release.draft !== false || release.prerelease !== false) {
    throw new Error('暂时无法确认最新版本');
  }
  return newer(release.tag_name) ? release.tag_name : '';
}

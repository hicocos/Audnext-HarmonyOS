import { Transport } from './Site';
import { Cancellation } from './Cancel';

export const VERSION = '0.0.2';
export const BUILD_NUMBER = 2;
export const PROJECT = 'https://github.com/hicocos/Audnext-HarmonyOS';

export interface ReleaseAsset {
  name: string;
  size: number;
  digest: string;
}

export interface ReleaseInfo {
  tag: string;
  notes: string;
  asset?: ReleaseAsset;
}

export interface UpdateSchedule {
  attemptedAt?: number;
  checkedAt?: number;
  available?: string;
  info?: ReleaseInfo;
  snoozed?: Record<string, number>;
}

const CHECK_INTERVAL = 6 * 60 * 60 * 1000;
const REMINDER_INTERVAL = 24 * 60 * 60 * 1000;
const MAX_HAP = 24 * 1024 * 1024;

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
  body?: string;
  assets?: ReleaseAsset[];
}

export function newer(tag: string, current: string = VERSION): boolean {
  if (typeof tag !== 'string' || !/^v?(0|[1-9]\d{0,7})\.(0|[1-9]\d{0,7})\.(0|[1-9]\d{0,7})$/.test(tag)) return false;
  const parts = tag.replace(/^v/, '').split('.');
  const local = current.split('.');
  for (let i = 0; i < 3; i++) {
    const diff = Number(parts[i]) - Number(local[i]);
    if (diff !== 0) return diff > 0;
  }
  return false;
}

function validAsset(tag: string, asset: ReleaseAsset): boolean {
  return !!asset && asset.name === 'Audnext-HarmonyOS-' + tag.replace(/^v/, '') + '-unsigned.hap' &&
    Number.isSafeInteger(asset.size) && asset.size > 0 && asset.size <= MAX_HAP &&
    typeof asset.digest === 'string' && /^sha256:[0-9a-f]{64}$/.test(asset.digest);
}

function plainNotes(body?: string): string {
  if (typeof body !== 'string') return '';
  return body.slice(0, 8192).replace(/\r/g, '').replace(/^#+\s*/gm, '').replace(/\*\*|`/g, '')
    .replace(/\[([^\]\n]+)\]\([^\)\n]+\)/g, '$1').replace(/^[-*] /gm, '• ').trim().slice(0, 2400);
}

// Never use site credentials, URLs from release notes or an arbitrary asset URL.
export async function latestRelease(transport: Transport): Promise<ReleaseInfo | undefined> {
  const data = await transport.send({
    url: 'https://api.github.com/repos/hicocos/Audnext-HarmonyOS/releases/latest',
    method: 'GET', headers: { 'Accept': 'application/vnd.github+json', 'User-Agent': 'Audnext-HarmonyOS/' + VERSION },
    maxBytes: 512 * 1024
  });
  if (data.status !== 200) throw new Error('暂时无法读取 GitHub 发布信息');
  const release = JSON.parse(transport.decode(data.data)) as GithubRelease;
  const tag = release.tag_name;
  if (typeof tag !== 'string' || release.draft !== false || release.prerelease !== false ||
    !newer(tag, '0.0.0')) throw new Error('暂时无法确认最新版本');
  if (!newer(tag)) return undefined;
  const info: ReleaseInfo = { tag, notes: plainNotes(release.body) };
  if (Array.isArray(release.assets)) {
    const files = release.assets.filter(file => validAsset(tag, file));
    if (files.length === 1) info.asset = { name: files[0].name, size: files[0].size, digest: files[0].digest };
  }
  return info;
}

export async function checkRelease(transport: Transport): Promise<string> {
  return (await latestRelease(transport))?.tag ?? '';
}

export async function fetchUpdate(transport: Transport, release: ReleaseInfo, signal: Cancellation,
  progress: (received: number) => void): Promise<ArrayBuffer> {
  const asset = release.asset;
  if (!newer(release.tag) || !asset || !validAsset(release.tag, asset)) throw new Error('请先重新检查更新');
  let url = PROJECT + '/releases/download/' + release.tag + '/' + asset.name;
  for (let i = 0; i < 2; i++) {
    signal.check();
    const response = await transport.send({
      url, method: 'GET', headers: { 'Accept': 'application/octet-stream', 'User-Agent': 'Audnext-HarmonyOS/' + VERSION },
      maxBytes: asset.size, signal, progress
    });
    signal.check();
    if (response.status === 200 && response.data.byteLength === asset.size) return response.data;
    const location = response.headers['location'] ?? '';
    if (i || ![301, 302, 303, 307, 308].includes(response.status) || location.length > 8192 ||
      !/^https:\/\/(release-assets|objects)\.githubusercontent\.com\/[!-~]+$/.test(location) ||
      /[\\#]/.test(location)) break;
    url = location;
  }
  throw new Error('更新文件来源或大小不匹配，请稍后重试');
}

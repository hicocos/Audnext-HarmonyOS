import { Cancellation } from './Cancel';
import { Book, Entry, MediaResource, Progress, Session, Site, Timeline } from './Models';
import { ApiError, Client, explain, mediaPath, NetworkError, safeId } from './Site';
import { canDownload, DownloadGrant, permitted } from './Library';
import { validateChunk } from './Media';
import { PlaybackApi, MediaWindow } from './Playback';
import { Services, Store } from './Store';
import { BookClock } from './Timeline';
import { compact, SyncEngine } from './Sync';

export interface DownloadFile {
  resource_id: string;
  track_ids: string[];
  url: string;
  content_type: string;
  length_bytes: number;
  etag: string;
  sha256: string;
}

export interface Manifest {
  item_id: string;
  media_version_id: string;
  timeline: Timeline;
  offline_valid_until: string;
  files: DownloadFile[];
}

export interface Archive {
  book: Book;
  manifest: Manifest;
}

export interface Disk {
  bytes(key: string): Promise<number>;
  append(key: string, position: number, data: ArrayBuffer): Promise<void>;
  remove(key: string): Promise<void>;
  digest(key: string): Promise<string>;
  free(): Promise<number>;
}

export interface Download {
  item: Book;
  version: string;
  status: 'queued' | 'running' | 'paused' | 'ready' | 'failed' | 'denied' | 'removing';
  bytes: number;
  total: number;
  done: number;
  count: number;
  message: string;
  checked: number;
  expires: number;
  updated: number;
  branch?: string;
  parts?: number;
}

export interface OfflineCopy {
  archive: Archive;
  session: Session;
  resume: number;
  localOnly: boolean;
}

export function humanBytes(n: number): string {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  let i = 0;
  let v = n;
  while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
  return v.toFixed(i < 2 || v >= 100 ? 0 : 1) + ' ' + units[i];
}

export function checkManifest(m: Manifest, item: string, version: string, now: number = Date.now()): number {
  const error = '离线清单与书籍或音频版本不匹配';
  if (m.item_id !== item || m.media_version_id !== version || m.timeline?.media_version_id !== version ||
    !Array.isArray(m.files) || m.files.length !== m.timeline?.tracks?.length) throw new Error(error);
  const clock = new BookClock(m.timeline);
  const tracks = new Set(clock.data.tracks.map(t => safeId(t.track_id)));
  const ids = new Set<string>();
  let total = 0;
  for (const f of m.files) {
    const id = safeId(f.resource_id);
    if (ids.has(id) || !Array.isArray(f.track_ids) || f.track_ids.length !== 1 || !tracks.delete(f.track_ids[0])) {
      throw new Error(error);
    }
    if (mediaPath(f.url, version, 'downloads') !== 'media/' + version + '/downloads/' + id) throw new Error(error);
    if (!Number.isSafeInteger(f.length_bytes) || f.length_bytes <= 0 ||
      !/^"[\x21\x23-\x7e]+"$/.test(f.etag) || !/^[a-f0-9]{64}$/.test(f.sha256)) {
      throw new Error('下载清单缺少有效的文件长度、强 ETag 或 SHA-256');
    }
    ids.add(id);
    total += f.length_bytes;
    if (!Number.isSafeInteger(total)) throw new Error('离线文件总长度无效');
  }
  if (!(Date.parse(m.offline_valid_until) > now)) throw new Error('离线许可已过期，请联网更新');
  return total;
}

export function sameTimeline(a: Timeline, b: Timeline): boolean {
  const fields = ['media_version_id', 'duration_ms', 'tracks', 'chapters', 'track_id', 'ordinal', 'offset_ms',
    'label', 'chapter_id', 'start_ms', 'end_ms', 'title'];
  return JSON.stringify(a, fields) === JSON.stringify(b, fields);
}

export function compatible(a: Manifest, b: Manifest): boolean {
  if (a.item_id !== b.item_id || a.media_version_id !== b.media_version_id ||
    !sameTimeline(a.timeline, b.timeline) || a.files.length !== b.files.length) return false;
  const prior = new Map(a.files.map(f => [f.resource_id, f]));
  return b.files.every(f => {
    const old = prior.get(f.resource_id);
    return old && old.sha256 === f.sha256 && old.length_bytes === f.length_bytes && old.track_ids[0] === f.track_ids[0] &&
      old.content_type === f.content_type && old.url === f.url;
  });
}

export function validCopy(value: Download, now: number = Date.now()): boolean {
  return value.status === 'ready' && value.total > 0 && value.bytes === value.total && value.done === value.count &&
    value.count > 0 && value.checked > 0 && value.checked <= now + 300000 && now < value.expires;
}

// An episode in a mixed collection must never turn into an implicit album download.
export function albumIds(entries: Entry[], existing: Download[]): string[] {
  const seen = new Set<string>(existing.map(row => row.item.item_id));
  const ids: string[] = [];
  for (const entry of entries) {
    if (entry.track || entry.source_track_id || entry.preview?.has_audio === false || seen.has(entry.item_id)) continue;
    seen.add(entry.item_id);
    ids.push(entry.item_id);
  }
  return ids;
}

export async function downloadChoices(ids: string[], site: Site, signal: Cancellation,
  detail: (item: string, signal: Cancellation) => Promise<Book>, progress: (done: number) => void): Promise<Book[]> {
  const result: Book[] = [];
  if (site.web_download === false || site.maintenance) return result;
  // Retain compact metadata only. Long chapter lists are read again at transfer time.
  for (let i = 0; i < ids.length; i += 3) {
    signal.check();
    const group = await Promise.all(ids.slice(i, i + 3).map(async id => {
      try {
        const book = await detail(id, signal);
        return book.item_id === id && canDownload(site, book) ? compact(book) : undefined;
      } catch (e) {
        if (e instanceof ApiError && [403, 404, 410].includes(e.status)) return undefined;
        throw e;
      }
    }));
    signal.check();
    for (const item of group) if (item) result.push(item);
    progress(i + group.length);
  }
  return result;
}

function pendingDownload(book: Book, updated: number): Download {
  return { item: compact(book), version: safeId(book.media_version_id!), status: 'queued', bytes: 0, total: 0,
    done: 0, count: 0, message: '', checked: 0, expires: 0, updated };
}

export function allowedTime(value: Manifest, checked: number): number {
  return Math.min(checked + 30 * 86400000, Date.parse(value.offline_valid_until));
}

export function fileKey(system: Services, owner: string, version: string, file: DownloadFile): string {
  return system.hash([owner, safeId(version), safeId(file.resource_id), file.sha256].join('\n'));
}

function interrupted(): Error {
  return new Error('已暂停下载');
}

function blocked(e: unknown): boolean {
  return e instanceof ApiError && [401, 403, 404, 410].includes(e.status);
}

export async function fetchAudio(client: Client, file: DownloadFile, disk: Disk, key: string,
  alive: () => boolean, progress: (bytes: number) => void, signal?: Cancellation): Promise<void> {
  const total = file.length_bytes;
  let have = await disk.bytes(key);
  if (!alive()) throw interrupted();
  if (have > total) {
    await disk.remove(key);
    have = 0;
  }
  if (have) progress(have);
  while (have < total) {
    if (!alive()) throw interrupted();
    const end = Math.min(total, have + 512 * 1024) - 1;
    const size = Math.min(2 * 1024 * 1024, Math.max(16384, total));
    const response = await client.media(file.url, size, 'bytes=' + have + '-' + end, file.etag, signal);
    if (!alive()) throw interrupted();
    const full = response.status === 200;
    const range = full ? { start: 0, end: total - 1 } : { start: have, end };
    const data = validateChunk(response, range, total, file.etag);
    if (response.headers['content-length'] !== String(data.byteLength)) throw new Error('下载响应的长度不匹配');
    // An origin that ignored Range must return the entire representation. Never append a 200.
    if (full) have = 0;
    await disk.append(key, have, data);
    have += data.byteLength;
    progress(have);
  }
  if (!alive()) throw interrupted();
  if (await disk.bytes(key) !== total || (await disk.digest(key)).toLowerCase() !== file.sha256) {
    await disk.remove(key);
    progress(0);
    throw new Error('音频文件校验失败，已移除损坏的音轨，请重试');
  }
}

export function manifestPath(item: string, version: string): string {
  return 'items/' + safeId(item) + '/media-versions/' + safeId(version) + '/download';
}

const rows = 'downloads';
const CHUNK = 70000;
const unavailable = '本机副本当前不可用，请在下载中心检查';

export class Downloads {
  private readonly client: Client;
  private readonly db: Store;
  private readonly system: Services;
  private readonly disk: Disk;
  private readonly playback: PlaybackApi;
  private readonly sync: SyncEngine;
  private readonly owner: string;
  private stopped = false;
  private transfer?: Promise<void>;
  private task?: Cancellation;
  private activeDone?: Promise<void>;
  private active = '';
  private cancelled = new Set<string>();
  private revisions = new Map<string, number>();
  onChange?: () => void;
  onMessage?: (text: string) => void;
  network: () => 'offline' | 'metered' | 'wifi' = () => 'wifi';
  wifiOnly = true;

  constructor(client: Client, db: Store, system: Services, disk: Disk, playback: PlaybackApi, sync: SyncEngine) {
    if (client.owner !== sync.journal.owner || client !== playback.client) throw new Error('下载账号不匹配');
    this.owner = client.owner;
    this.client = client;
    this.db = db;
    this.system = system;
    this.disk = disk;
    this.playback = playback;
    this.sync = sync;
  }

  space(): Promise<number> { return this.disk.free(); }

  list(): Download[] {
    return this.db.list<Download>(this.owner, rows).sort((a, b) => b.updated - a.updated);
  }

  find(item: string): Download | undefined {
    return this.db.read<Download>(this.owner, rows, item);
  }

  private save(row: Download): void {
    if (this.stopped) return;
    this.db.write(this.owner, rows, row.item.item_id, row);
    this.onChange?.();
  }

  private invalidate(item: string): void {
    this.revisions.set(item, (this.revisions.get(item) ?? 0) + 1);
  }

  private package(row: Download): Archive {
    if (!row.parts) throw new Error('离线清单缺失，请重新下载');
    const box = 'archive/' + row.item.item_id;
    const parts = this.db.list<string>(this.owner, box);
    if (parts.length !== row.parts) throw new Error('离线清单不完整');
    const data = JSON.parse(parts.join('')) as Archive;
    if (data.book.item_id !== row.item.item_id || data.manifest.item_id !== row.item.item_id ||
      data.manifest.media_version_id !== row.version) throw new Error('本机清单与音频不匹配');
    data.book.timeline = data.manifest.timeline;
    return data;
  }

  private writePackage(row: Download, archive: Archive): void {
    const info = JSON.stringify({ book: { ...archive.book, timeline: undefined }, manifest: archive.manifest });
    const box = 'archive/' + row.item.item_id;
    this.db.transaction(() => {
      const count = Math.ceil(info.length / CHUNK);
      for (let i = 0; i < count; i++) {
        this.db.write(this.owner, box, String(i).padStart(8, '0'), info.slice(i * CHUNK, (i + 1) * CHUNK));
      }
      for (let i = count; i < (row.parts ?? 0); i++) this.db.remove(this.owner, box, String(i).padStart(8, '0'));
      row.parts = count;
      this.db.write(this.owner, rows, row.item.item_id, row);
    });
    this.onChange?.();
  }

  cached(item: string): Book | undefined {
    const row = this.find(item);
    if (row && validCopy(row)) return this.package(row).book;
    return undefined;
  }

  restore(): void {
    for (const row of this.list()) {
      if (row.status === 'removing') this.remove(row.item.item_id).catch(() => {});
      else if (row.status === 'running') this.save({ ...row, status: 'queued', message: '继续未完成的下载' });
    }
    this.run();
  }

  async stop(): Promise<void> {
    if (this.active) this.pause(this.active);
    this.stopped = true;
    await this.transfer?.catch(() => {});
  }

  enqueue(site: Site, book: Book): void {
    if (this.stopped || !canDownload(site, book)) throw new Error('当前书籍没有下载权限');
    const item = safeId(book.item_id);
    const row = this.find(item);
    if (row) {
      if (row.version !== book.media_version_id) throw new Error('请先移除旧版离线副本');
      if (row.status === 'ready') throw new Error('此书已下载');
      this.resume(item);
      return;
    }
    this.save(pendingDownload(book, Date.now()));
    this.run();
  }

  enqueueList(site: Site, books: Book[], grants: Map<string, DownloadGrant>): number {
    if (this.stopped || site.web_download === false || site.maintenance || this.network() === 'offline') {
      throw new Error('请联网确认站点下载权限');
    }
    let added = 0;
    const now = Date.now();
    this.db.transaction(() => {
      for (const book of books) {
        if (!permitted(grants, book)) continue;
        const item = safeId(book.item_id);
        if (this.find(item)) continue;
        this.db.write(this.owner, rows, item, pendingDownload(book, now + added));
        added++;
      }
    });
    if (added) {
      this.onChange?.();
      this.run();
    }
    return added;
  }

  pause(item: string): void {
    const row = this.find(item);
    if (!row || !['queued', 'running'].includes(row.status)) return;
    if (this.active === item) { this.cancelled.add(item); this.task?.cancel(); }
    this.invalidate(item);
    this.save({ ...row, status: 'paused', message: '已暂停' });
  }

  resume(item: string): void {
    const row = this.find(item);
    if (this.stopped || !row || ['running', 'queued', 'ready', 'removing'].includes(row.status)) return;
    this.invalidate(item);
    this.save({ ...row, status: 'queued', message: '', updated: Date.now() });
    this.run();
  }

  waiting(): string {
    const mode = this.network();
    if (mode === 'offline') return '等待网络连接';
    if (this.wifiOnly && mode !== 'wifi') return '等待 Wi-Fi 连接';
    return '';
  }

  run(): Promise<void> {
    if (this.transfer) return this.transfer;
    if (this.stopped || this.waiting()) return Promise.resolve();
    this.transfer = this.drain().catch((e: Error) => this.onMessage?.(explain(e)))
      .finally(() => { this.transfer = undefined; });
    return this.transfer;
  }

  private async drain(): Promise<void> {
    while (!this.stopped && !this.waiting()) {
      const row = this.list().reverse().find(v => v.status === 'queued');
      if (!row) return;
      const item = row.item.item_id;
      this.active = item;
      let complete: () => void = () => {};
      this.activeDone = new Promise<void>(resolve => { complete = resolve; });
      this.task = new Cancellation();
      const signal = this.task;
      this.cancelled.delete(item);
      const active = (): boolean => !this.stopped && !this.cancelled.has(item);
      const alive = (): boolean => active() && !this.waiting();
      try {
        row.status = 'running';
        row.message = '正在读取下载清单';
        this.save(row);
        const site = await this.client.site(signal);
        if (!alive()) throw interrupted();
        const book = await this.client.get<Book>('items/' + safeId(item), signal);
        if (!canDownload(site, book) || book.item_id !== item) {
          throw new ApiError(403, 'DOWNLOAD_DENIED', '当前账号没有这本书的下载权限');
        }
        if (book.media_version_id !== row.version) throw new Error('音频版本已变化，请先移除旧版副本');
        if (!alive()) throw interrupted();
        const manifest = await this.client.get<Manifest>(manifestPath(item, row.version), signal);
        if (!alive()) throw interrupted();
        row.checked = Date.now();
        row.total = checkManifest(manifest, item, row.version, row.checked);
        if (!sameTimeline(book.timeline!, manifest.timeline)) throw new Error('下载时间轴已变化，请刷新专辑');
        if (row.parts && !compatible(this.package(row).manifest, manifest)) throw new Error('音频文件已变化，请移除后重新下载');
        row.count = manifest.files.length;
        row.done = 0;
        row.expires = allowedTime(manifest, row.checked);
        row.item = compact(book);
        row.message = '检查本机文件';
        this.writePackage(row, { book, manifest });
        await this.transferFiles(row, manifest, alive);
        if (!alive()) throw interrupted();
        row.message = '准备离线进度';
        this.save(row);
        await this.prepare(row, book, site, signal).catch(() => {});
        if (!active()) continue;
        row.status = 'ready';
        row.message = row.branch ? '' : '本机可听，联网后可重试同步';
        row.updated = Date.now();
        this.save(row);
        this.onMessage?.('《' + book.title + '》已下载');
      } catch (e) {
        if (!active()) continue;
        const wait = this.waiting();
        row.status = blocked(e) ? 'denied' : wait ? 'queued' : 'failed';
        row.message = wait || explain(e as Error);
        this.save(row);
        if (wait) break;
      } finally {
        this.active = '';
        this.task = undefined;
        this.activeDone = undefined;
        complete();
      }
    }
  }

  private async transferFiles(row: Download, manifest: Manifest, alive: () => boolean): Promise<void> {
    let present = 0;
    const keys = manifest.files.map(f => fileKey(this.system, this.owner, row.version, f));
    const sizes: number[] = [];
    for (let i = 0; i < manifest.files.length; i++) {
      if (!alive()) throw interrupted();
      const have = await this.disk.bytes(keys[i]);
      const amount = have <= manifest.files[i].length_bytes ? have : 0;
      present += amount;
      sizes.push(amount);
    }
    if (row.total - present > await this.disk.free()) throw new Error('本机空间不足，请清理空间后重试');
    let lastUpdate = 0;
    let saved = 0;
    let remaining = present;
    for (let i = 0; i < manifest.files.length; i++) {
      if (!alive()) throw interrupted();
      if (Date.now() >= row.expires) throw new Error('下载许可已到期，请重试');
      const file = manifest.files[i];
      remaining -= sizes[i];
      await fetchAudio(this.client, file, this.disk, keys[i], alive, bytes => {
        row.bytes = saved + remaining + bytes;
        if (alive() && Date.now() - lastUpdate >= 700) {
          lastUpdate = Date.now();
          row.message = '正在下载第 ' + (i + 1) + ' / ' + row.count + ' 轨';
          this.save(row);
        }
      }, this.task);
      saved += file.length_bytes;
      row.done = i + 1;
    }
    row.bytes = saved;
  }

  private async prepare(row: Download, book: Book, site: Site, signal?: Cancellation): Promise<void> {
    signal?.check();
    if (this.stopped || site.web_playback === false) return;
    const target = await this.playback.create(book, site, [{ container: 'mp3', codec: 'mp3' },
      { container: 'mp4', codec: 'aac' }, { container: 'flac', codec: 'flac' }], 'auto', undefined, signal);
    const close = this.playback.close(target.session);
    await (signal ? signal.watch(close) : close);
    row.branch = target.session.branch_id;
  }

  private async discard(row: Download): Promise<void> {
    if (row.parts) {
      const archive = this.package(row);
      for (const file of archive.manifest.files) {
        await this.disk.remove(fileKey(this.system, this.owner, row.version, file));
      }
    }
    this.db.transaction(() => {
      for (let part = 0; part < (row.parts ?? 0); part++) {
        this.db.remove(this.owner, 'archive/' + row.item.item_id, String(part).padStart(8, '0'));
      }
      this.db.remove(this.owner, rows, row.item.item_id);
    });
    this.onChange?.();
  }

  async remove(item: string): Promise<void> {
    const row = this.find(item);
    if (!row || this.stopped) return;
    this.invalidate(item);
    const pending = this.active === item;
    if (pending) { this.cancelled.add(item); this.task?.cancel(); }
    this.save({ ...row, status: 'removing', message: '正在清理文件' });
    if (pending) await this.activeDone;
    if (this.stopped) return;
    try {
      await this.discard(row);
    } catch (e) {
      this.save({ ...row, status: 'failed', message: '清理文件失败，可重试移除' });
      throw e;
    }
    if (row.parts && this.network() !== 'offline' && !this.find(item)) {
      await this.client.json<object>('DELETE', 'me/downloads/' + safeId(row.version)).catch(() => {
        this.onMessage?.('已清理本机副本，站点未确认释放下载名额');
      });
    }
  }

  private localSession(book: Book, time: BookClock): Session {
    const session: Session = { item_id: book.item_id, media_version_id: time.data.media_version_id,
      session_id: 'local-' + this.system.id(), branch_id: 'local-' + this.system.id(), device_id: this.client.deviceId,
      state: 'closed', branch_mode: 'progress', initial_base_revision: 0, start_position: time.point(0),
      active_until: new Date(0).toISOString(), sync_deadline_at: new Date(0).toISOString() };
    this.sync.journal.open(session);
    this.sync.journal.closed(session.branch_id);
    return session;
  }

  // A remembered manifest never authorizes a new download. It can authorize its existing verified files
  // only until the earlier of server expiry and the local 30-day cap.
  async review(item: string, signal?: Cancellation): Promise<Download> {
    const row = this.find(item);
    if (!row || !['ready', 'denied'].includes(row.status) || !row.parts || row.done !== row.count) throw new Error(unavailable);
    const revision = this.revisions.get(item);
    const current = (): boolean => !this.stopped && this.revisions.get(item) === revision;
    try {
      const site = await this.client.site(signal);
      if (site.web_download === false) throw new ApiError(403, 'DOWNLOAD_DENIED', '站点已关闭离线下载');
      if (site.maintenance) throw new NetworkError('站点正在维护');
      const book = await this.client.get<Book>('items/' + safeId(item), signal);
      if (book.item_id !== item || !canDownload(site, book) || book.media_version_id !== row.version) {
        throw new ApiError(403, 'DOWNLOAD_DENIED', '下载授权失效或音频版本已变化');
      }
      const manifest = await this.client.get<Manifest>(manifestPath(item, row.version), signal);
      signal?.check();
      if (!current()) throw new Error(unavailable);
      const now = Date.now();
      checkManifest(manifest, item, row.version, now);
      if (!compatible(this.package(row).manifest, manifest) || !sameTimeline(book.timeline!, manifest.timeline)) {
        throw new ApiError(403, 'DOWNLOAD_DENIED', '音频文件已变化，请移除后重新下载');
      }
      row.checked = now;
      row.expires = allowedTime(manifest, now);
      row.status = 'ready';
      row.message = '';
      row.item = compact(book);
      this.writePackage(row, { book, manifest });
      return row;
    } catch (e) {
      if (!signal?.stopped && current() && blocked(e)) {
        this.invalidate(item);
        this.save({ ...row, status: 'denied', message: '离线授权失效，请重新验证' });
      }
      throw e;
    }
  }

  usable(item: string, version: string): boolean {
    const value = this.find(item);
    return !this.stopped && !!value && value.version === version && validCopy(value);
  }

  private continuing(row: Download): Session | undefined {
    if (!row.branch) return undefined;
    const branch = this.sync.journal.branch(row.branch);
    if (!branch || branch.conflict || branch.frozen || branch.mode !== 'progress' ||
      branch.session.device_id !== this.client.deviceId || branch.session.item_id !== row.item.item_id ||
      branch.session.media_version_id !== row.version || !branch.closed ||
      Date.parse(branch.session.sync_deadline_at) <= Date.now()) return undefined;
    return { ...branch.session, start_position: branch.last };
  }

  async open(item: string, site: Site, signal?: Cancellation): Promise<OfflineCopy> {
    let row = this.find(item);
    if (!row || row.status !== 'ready' || this.stopped) throw new Error(unavailable);
    let reachable = false;
    if (this.network() !== 'offline') {
      try {
        row = await this.review(item, signal);
        reachable = true;
      } catch (e) {
        if (!(e instanceof NetworkError || (e instanceof ApiError && (e.status >= 500 || e.status === 429)))) throw e;
      }
    }
    if (!validCopy(row)) throw new Error('离线许可已过期或本机时间异常，请联网验证');
    const revision = this.revisions.get(item);
    const archive = this.package(row);
    const time = new BookClock(archive.manifest.timeline);
    let session = this.continuing(row);
    let position: number | undefined;
    if (reachable) {
      const local = await this.sync.beforeOpen(item, signal);
      if (!local?.pending && !this.sync.journal.working().some(b => b.session.item_id === item && !!b.conflict)) {
        const progress = await this.client.get<Progress>('items/' + safeId(item) + '/progress', signal).catch(() => undefined);
        if (progress?.position?.media_version_id === row.version) position = progress.position.book_ms;
        const branch = row.branch && this.sync.journal.branch(row.branch);
        if ((!session || (progress && branch && branch.base !== progress.revision)) && !this.stopped) {
          // A stale baseline must not overwrite a newer position. Prepare a fresh closed sync session.
          try {
            await this.prepare(row, archive.book, site, signal);
            if (this.revisions.get(item) !== revision || this.stopped) throw new Error(unavailable);
            this.save(row);
          } catch (e) {
            if (blocked(e) || this.stopped) throw e;
          }
        }
      }
      session = this.continuing(row);
    }
    signal?.check();
    if (this.revisions.get(item) !== revision || !this.usable(item, row.version)) throw new Error(unavailable);
    const recent = this.sync.journal.recent(item);
    if (position === undefined && recent?.position.media_version_id === row.version) position = recent.position.book_ms;
    const localOnly = !session;
    if (!session) session = this.localSession(archive.book, time);
    const resume = position ?? session.start_position.book_ms;
    return { archive, session, resume, localOnly };
  }

  async window(copy: OfflineCopy, at: number): Promise<MediaWindow> {
    const m = copy.archive.manifest;
    const item = m.item_id;
    const row = this.find(item);
    if (!row || !this.usable(item, m.media_version_id)) throw new Error(unavailable);
    const track = new BookClock(m.timeline).track(at);
    const file = m.files.find(f => f.track_ids[0] === track.track_id);
    if (!file || at < track.offset_ms || at >= track.offset_ms + track.duration_ms) throw new Error('本机音轨与时间轴不匹配');
    const key = fileKey(this.system, this.owner, row.version, file);
    const revision = this.revisions.get(item);
    const valid = (await this.disk.bytes(key) === file.length_bytes) &&
      (await this.disk.digest(key)).toLowerCase() === file.sha256;
    if (this.revisions.get(item) !== revision || !this.usable(item, m.media_version_id)) throw new Error(unavailable);
    if (!valid) {
      this.invalidate(item);
      this.save({ ...row, status: 'failed', message: '本机音轨缺失或已损坏，重试会保留完整文件' });
      throw new Error('离线音轨不完整或已损坏，请到下载中心重试');
    }
    const source: MediaResource = { kind: 'offline', track_id: track.track_id, url: key,
      length_bytes: file.length_bytes, time_origin_ms: track.offset_ms, content_type: file.content_type };
    return { source, start: track.offset_ms, end: track.offset_ms + track.duration_ms, offset: at - track.offset_ms,
      targetId: file.resource_id };
  }
}

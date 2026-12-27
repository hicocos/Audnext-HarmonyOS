import { Cancellation, Cancelled } from './Cancel';
import { Book, MediaResource, Playback, Point, Session, Site, ensurePlayable } from './Models';
import { ApiError, Client, mediaPath, NetworkError, safeId } from './Site';
import { Services, Store } from './Store';
import { Journal } from './Sync';
import { BookClock, clamp, samePoint } from './Timeline';

export interface Format {
  container: string;
  codec: string;
}

export interface MediaWindow {
  start: number;
  end: number;
  offset: number;
  source: MediaResource;
  targetId: string;
}

interface Ticket {
  key: string;
  body: string;
  session?: Session;
}

export interface SkipSettings {
  item_id: string;
  revision: number;
  intro_seconds: number;
  outro_seconds: number;
}

export function validSkip(value: SkipSettings, item: string): boolean {
  return value?.item_id === item && Number.isSafeInteger(value.revision) && value.revision >= 0 &&
    [value.intro_seconds, value.outro_seconds].every(seconds =>
      Number.isInteger(seconds) && seconds >= 0 && seconds <= 180);
}

export function skipTarget(time: BookClock, ms: number, skip: SkipSettings): number | undefined {
  const current = time.chapter(ms);
  const outro = skip.outro_seconds * 1000;
  if (current.chapter_id === 'book' || outro <= 0 || ms < current.end_ms - outro ||
    current.end_ms - current.start_ms <= outro + skip.intro_seconds * 1000) return undefined;
  return introTarget(time, current.end_ms, skip);
}

export function introTarget(time: BookClock, ms: number, skip: SkipSettings): number {
  const chapter = time.chapter(ms);
  if (chapter.chapter_id === 'book') return ms;
  const first = chapter.start_ms + skip.intro_seconds * 1000;
  return ms < first && first < chapter.end_ms - skip.outro_seconds * 1000 ? first : ms;
}

export function mediaWindow(value: Playback, point: Point, queued: boolean = false): MediaWindow {
  const clock = new BookClock(value.timeline);
  if (!samePoint(clock.point(point.book_ms), point)) throw new Error('音频版本或播放位置不匹配');
  const track = clock.track(point.book_ms);
  const source = (value.resources ?? []).find((resource: MediaResource) => {
    if (resource.kind === 'manifests') {
      return value.position.track_id === point.track_id && (!resource.track_id || resource.track_id === point.track_id) &&
        resource.time_origin_ms <= point.book_ms && (resource.window_end_ms ?? Infinity) > point.book_ms;
    }
    return (resource.kind === 'tracks' || resource.kind === 'artifacts') && resource.track_id === point.track_id;
  });
  if (!source) throw new Error('播放清单中没有当前音轨');
  mediaPath(source.url, point.media_version_id, source.kind);
  if ((source.resource_id && !source.url.endsWith('/' + safeId(source.resource_id))) ||
    (source.kind === 'tracks' && !source.url.endsWith('/' + safeId(point.track_id)))) {
    throw new Error('站点返回了不匹配的音轨');
  }
  const start = source.time_origin_ms;
  const trackEnd = track.offset_ms + track.duration_ms;
  const end = source.window_end_ms ?? trackEnd;
  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start < track.offset_ms ||
    end > trackEnd || point.book_ms < start || point.book_ms >= end || (queued && start !== point.book_ms)) {
    throw new Error('这段音频不含当前播放位置');
  }
  if (source.kind !== 'manifests' && (!Number.isSafeInteger(source.length_bytes) || (source.length_bytes ?? 0) <= 0)) {
    throw new Error('当前音轨没有有效的文件长度');
  }
  return { source, start, end, offset: point.book_ms - start, targetId: safeId(value.target_id) };
}

export function canPrefetch(session: Session, window: MediaWindow, position: number, speed: number,
  total: number, complete: boolean): boolean {
  return session.track_selection === true && complete && window.end < total && position < window.end &&
    window.end - position <= speed * 12000;
}

export function selection(session: Session, point: Point, ifTarget?: string, transcode: boolean = false): string {
  return JSON.stringify({
    position: point,
    if_target_id: session.track_selection ? ifTarget : undefined,
    force_transcode: session.track_selection && transcode ? true : undefined
  });
}

function validateSession(s: Session, device: string, item: string, version: string): void {
  safeId(s.session_id);
  safeId(s.branch_id);
  if (s.device_id !== device || s.item_id !== item || s.media_version_id !== version ||
    !Number.isSafeInteger(s.initial_base_revision) || !Number.isFinite(Date.parse(s.active_until)) ||
    !Number.isFinite(Date.parse(s.sync_deadline_at))) throw new Error('站点返回的播放会话不匹配');
}

function validateTarget(result: Playback, current: Session, targetId?: string): void {
  const s = result.session;
  validateSession(s, current.device_id, current.item_id, current.media_version_id);
  if (s.session_id !== current.session_id || s.branch_id !== current.branch_id ||
    result.timeline.media_version_id !== s.media_version_id || (targetId && result.target_id !== targetId)) {
    throw new Error('播放目标已变化，请重试');
  }
  const clock = new BookClock(result.timeline);
  if (!samePoint(clock.point(result.position.book_ms), result.position) ||
    !samePoint(clock.point(s.start_position.book_ms), s.start_position)) throw new Error('站点返回的播放位置无效');
}

export class PlaybackApi {
  readonly client: Client;
  private journal: Journal;
  private db: Store;
  private system: Services;
  private renewals = new Map<string, Promise<Session>>();

  constructor(client: Client, journal: Journal, db: Store, system: Services) {
    if (journal.owner !== client.owner) throw new Error('播放账号不匹配');
    this.client = client;
    this.journal = journal;
    this.db = db;
    this.system = system;
  }

  private path(session: Session): string {
    return 'playback/sessions/' + safeId(session.session_id);
  }

  savedSkip(item: string): SkipSettings | undefined {
    const value = this.db.read<SkipSettings>(this.client.owner, 'skip', item);
    if (value && validSkip(value, item)) return value;
    return undefined;
  }

  saveSkip(value: SkipSettings): void {
    if (!validSkip(value, value.item_id)) throw new Error('站点返回的片头片尾设置无效');
    this.db.write(this.client.owner, 'skip', value.item_id, value);
  }

  private async retry<T>(send: () => Promise<T>, signal?: Cancellation): Promise<T> {
    signal?.check();
    try {
      return await send();
    } catch (e) {
      let delay = 450;
      if (e instanceof ApiError && [408, 429, 502, 503, 504].includes(e.status)) {
        if (e.retryAfter > 12 || (e.status === 429 && !e.retryAfter)) throw e;
        delay = Math.max(1000, e.retryAfter * 1000);
      } else if (!(e instanceof NetworkError)) throw e;
      const wait = this.system.wait(delay);
      await (signal ? signal.watch(wait) : wait);
      signal?.check();
      return send();
    }
  }

  // Only run at account activation, before accepting commands for this process.
  async recover(): Promise<void> {
    for (const ticket of this.db.list<Ticket>(this.client.owner, 'open')) {
      try {
        if (ticket.session) await this.close(ticket.session);
        else await this.client.json<object>('POST', 'playback/sessions/cancel-creation', ticket.body, ticket.key);
        this.db.remove(this.client.owner, 'open', ticket.key);
      } catch (e) {
        if (e instanceof ApiError && [404, 410].includes(e.status)) {
          this.db.remove(this.client.owner, 'open', ticket.key);
        }
      }
    }
  }

  async create(book: Book, site: Site, formats: Format[], mode: string = 'auto', start?: number,
    signal?: Cancellation): Promise<Playback> {
    const clock = new BookClock(ensurePlayable(book, site));
    const version = clock.data.media_version_id;
    const body = JSON.stringify({
      device_id: this.client.deviceId, item_id: safeId(book.item_id), media_version_id: version,
      preference: mode === 'direct_only' ? 'direct_only' : 'auto',
      capabilities: { formats: mode === 'hls' ? [] : formats, hls: true },
      start_position: start === undefined ? undefined : clock.point(start)
    });
    const key = this.system.id();
    const ticket: Ticket = { key, body };
    this.db.write(this.client.owner, 'open', key, ticket);
    try {
      const result = await this.retry(() => this.client.json<Playback>('POST', 'playback/sessions', body, key, signal), signal);
      validateSession(result.session, this.client.deviceId, book.item_id, version);
      validateTarget(result, result.session);
      if (!samePoint(result.position, result.session.start_position)) throw new Error('会话起点不匹配');
      ticket.session = result.session;
      this.db.transaction(() => {
        this.journal.open(result.session);
        this.db.write(this.client.owner, 'open', key, ticket);
      });
      return result;
    } catch (e) {
      if (e instanceof ApiError && e.status >= 400 && e.status < 500 && e.status !== 408) {
        this.db.remove(this.client.owner, 'open', key);
      } else {
        // Keep the original idempotency key until cancellation is acknowledged. Never hold the
        // next user action behind a background attempt to reclaim a cancelled creation.
        const cancel = this.client.json<object>('POST', 'playback/sessions/cancel-creation', body, key)
          .then(() => this.db.remove(this.client.owner, 'open', key)).catch(() => {});
        if (!(e instanceof Cancelled)) await cancel;
      }
      throw e;
    }
  }

  async ready(first: Playback, current: () => boolean, status: (message: string) => void,
    signal?: Cancellation): Promise<Playback> {
    let value = first;
    while (value.state === 'preparing') {
      status(value.mode === 'remux' ? '正在准备音轨' : '服务器正在转码');
      if (!current()) throw new Cancelled();
      const wait = this.system.wait(clamp(value.retry_after_seconds ?? 1, 1, 120) * 1000);
      await (signal ? signal.watch(wait) : wait);
      if (!current()) throw new Error('已取消播放');
      if (Date.parse(value.session.active_until) <= Date.now() + 15000) await this.renew(value.session);
      const url = this.path(first.session) + '/playback?target_id=' + safeId(first.target_id);
      value = await this.retry(() => this.client.get<Playback>(url, signal), signal);
      validateTarget(value, first.session, first.target_id);
    }
    if (value.state !== 'ready' || !current()) throw new Error('音频暂不可用');
    return value;
  }

  async renew(session: Session): Promise<Session> {
    const old = this.renewals.get(session.session_id);
    if (old) return old;
    const key = this.system.id();
    const request = this.retry(() => this.client.json<Session>('POST', this.path(session) + '/renew', undefined, key));
    this.renewals.set(session.session_id, request);
    try {
      const result = await request;
      validateSession(result, session.device_id, session.item_id, session.media_version_id);
      if (result.session_id !== session.session_id || result.branch_id !== session.branch_id || result.state !== 'active') {
        throw new Error('播放会话已结束，请重新连接');
      }
      return result;
    } finally {
      this.renewals.delete(session.session_id);
    }
  }

  async select(session: Session, point: Point, ifTarget?: string, transcode: boolean = false,
    signal?: Cancellation): Promise<Playback> {
    const key = this.system.id();
    const body = selection(session, point, ifTarget, transcode);
    const send = (): Promise<Playback> => this.client.json<Playback>('POST', this.path(session) + '/playback', body, key, signal);
    let result: Playback;
    try {
      result = await this.retry(send, signal);
    } catch (e) {
      if (!(e instanceof ApiError) || e.code !== 'SESSION_SUSPENDED') throw e;
      await this.renew(session);
      result = await this.retry(send, signal);
    }
    validateTarget(result, session);
    if (!samePoint(result.position, point)) throw new Error('选轨位置已变化');
    return result;
  }

  async close(session: Session, defer: boolean = false): Promise<void> {
    this.db.transaction(() => {
      this.journal.markClosing(session.branch_id);
      for (const ticket of this.db.list<Ticket>(this.client.owner, 'open')) {
        if (ticket.session?.session_id === session.session_id) this.db.remove(this.client.owner, 'open', ticket.key);
      }
    });
    if (defer) return;
    try {
      await this.client.json<Session>('POST', this.path(session) + '/close');
    } catch (e) {
      if (!(e instanceof ApiError && [404, 410].includes(e.status))) return;
    }
    this.journal.closed(session.branch_id);
  }
}

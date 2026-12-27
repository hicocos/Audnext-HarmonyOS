import { SkipSettings } from './SkipStore';
import { Cancellation } from './Cancel';
import { QueueSelection, resolveOrder } from './PlayOrder';
import { rateAllowed } from './AudioSettings';
import { SleepRecord, sleepRecord } from './Practice';
import { Downloads, OfflineCopy } from './Downloads';
import { Book, Chapter, MediaResource, Playback, Point, Progress, Session, Site } from './Models';
import { ApiError, explain, NetworkError, safeId } from './Site';
import { canPrefetch, Format, introTarget, MediaWindow, mediaWindow, PlaybackApi, skipTarget } from './Playback';
import { Services } from './Store';
import { Recorder, SyncEngine } from './Sync';
import { BookClock, clamp, clock, samePoint } from './Timeline';

export interface OutputEvents {
  time(offset: number): void;
  completed(): void;
  buffering(active: boolean): void;
  interrupt(kind: string): void;
  error(reason: Error): void;
}

export interface AudioOutput {
  formats(): Format[];
  load(source: MediaResource, version: string, offset: number, speed: number, events: OutputEvents): Promise<void>;
  play(): Promise<void>;
  pause(): Promise<void>;
  seek(offset: number): Promise<void>;
  speed(rate: number): void;
  needsReload?(rate: number): boolean;
  nativeSeek?(): boolean;
  actualRate?: number;
  soundIssue?: string;
  gain?(scale: number): void;
  buffered(): boolean;
  prefetch?(source: MediaResource, version: string, signal: Cancellation): void;
  cancelPending?(): void;
  release(): Promise<void>;
  now(): number;
}

export interface NowPlaying {
  book?: Book;
  chapter?: Chapter;
  index: number;
  total: number;
  position: number;
  duration: number;
  speed: number;
  playing: boolean;
  requested: boolean;
  loading: boolean;
  message: string;
  error: string;
  soundIssue: string;
  timerAt: number;
  timerEnd: number;
  timerItems: number;
  queueIndex: number;
  queueSize: number;
  queueTitle: string;
  singleTrack: boolean;
  repeatA: number;
  repeatB: number;
  repeatPass: number;
  repeatCount: number;
  mode: string;
  localOnly: boolean;
}

export function emptyPlayer(): NowPlaying {
  return {
    index: -1, total: 0, position: 0, duration: 0, speed: 1, playing: false, requested: false, loading: false,
    message: '', error: '', soundIssue: '', timerAt: 0, timerEnd: 0, repeatA: -1, repeatB: -1,
    repeatPass: 0, repeatCount: 0, mode: '', localOnly: false, timerItems: 0, queueIndex: -1, queueSize: 0,
    queueTitle: '', singleTrack: false
  };
}

export interface QueueItem {
  itemId: string;
  title?: string;
  album?: string;
  duration?: number;
  source?: 'offline' | 'online';
  at?: number;
  track?: string;
  version?: string;
  chapterStart?: boolean;
  favorite?: boolean;
  collection?: string;
  member?: string;
}

interface Active {
  session: Session;
  copy?: OfflineCopy;
  book: Book;
  clock: BookClock;
  recorder: Recorder;
  window?: MediaWindow;
  skip?: SkipSettings;
  forceTrack?: string;
  limit?: number;
}

interface Queued {
  at: number;
  target: string;
  cancel: Cancellation;
  promise: Promise<Playback | undefined>;
}

/** One coordinator per signed-in identity. Pages subscribe, they never own or recreate the output. */
export class Player {
  private api: PlaybackApi;
  private sync: SyncEngine;
  private output: AudioOutput;
  private system: Services;
  private site: Site;
  private now: NowPlaying = emptyPlayer();
  private active?: Active;
  private displayed?: BookClock;
  private idleSince?: number;
  private refreshId = -1;
  private waiting?: Queued;
  private generation = 0;
  private signal = new Cancellation();
  private outputId = 0;
  private wants = false;
  private focusResume = false;
  private interrupted = false;
  private buffering = false;
  private seeking = false;
  private requestedSeek?: number;
  private movingTo?: number;
  private pausedSince?: number;
  private gain = 1;
  private chosenRate = 1;
  private retuning = false;
  private ready = false;
  private nextFlush = 0;
  private renewing = false;
  private renewAt = 0;
  private reconnects = 0;
  private sequence: Promise<void> = Promise.resolve();
  private queue: QueueItem[] = [];
  private queueIndex = -1;
  private order = 0;
  private pendingOrder?: QueueSelection;
  private queueTitle = '';
  private queueStop = -1;
  private bedtime?: SleepRecord;
  private rememberSleep = true;
  private desired?: QueueItem;
  preference = 'auto';
  automatic = true;
  preferLocal = true;
  downloads?: Downloads;
  backSeconds = 15;
  forwardSeconds = 15;
  rewindSeconds = 0;
  fadeSeconds = 0;
  finishTimerChapter = false;
  onChange?: (value: NowPlaying) => void;
  onMessage?: (message: string) => void;
  onFinished?: (book: Book, branch: string, end: Point) => void;
  onBedtime?: (point: SleepRecord) => void;
  speedFor?: (item: string) => number;

  constructor(api: PlaybackApi, sync: SyncEngine, output: AudioOutput, system: Services, site: Site) {
    this.api = api;
    api.skips.onChange = value => this.updateSkip(value);
    this.sync = sync;
    this.output = output;
    this.system = system;
    this.site = site;
  }

  updateSite(site: Site): void {
    this.site = site;
  }

  get clock(): BookClock | undefined { return this.active?.clock ?? this.displayed; }
  get snapshot(): NowPlaying {
    return { ...this.now, requested: this.wants, queueIndex: this.queueIndex, queueSize: this.queue.length,
      singleTrack: !!this.desired?.track, queueTitle: this.queueTitle,
      timerItems: this.queueStop >= 0 ? this.queueStop - this.queueIndex + 1 : 0 };
  }
  get skip(): SkipSettings | undefined { return this.active?.skip; }
  get lineup(): QueueItem[] { return this.queue.slice(); }
  get orderVersion(): number { return this.order; }
  get requestedItem(): string { return this.desired?.itemId ?? ''; }
  get selecting(): boolean { return !!this.pendingOrder; }
  queuedItem(index: number): QueueItem | undefined { return this.queue[index]; }

  private emit(): void {
    this.onChange?.(this.snapshot);
  }

  private position(at: number): void {
    const time = this.clock;
    if (!time) return;
    this.displayed = time;
    this.now.position = clamp(Math.floor(at), 0, time.data.duration_ms);
    this.now.index = time.index(this.now.position);
    this.now.chapter = time.chapter(this.now.position);
    this.now.total = time.sections.length;
    this.now.duration = time.data.duration_ms;
    const limit = this.active?.limit;
    if (limit) {
      const track = time.track(limit - 1);
      this.now.chapter = { chapter_id: track.track_id, start_ms: track.offset_ms,
        end_ms: limit, title: this.desired?.title || track.label || this.now.book?.title || '收藏音频' };
    }
    if (this.queueStop === this.queueIndex && this.queueStop >= 0) this.now.timerEnd = limit ?? this.now.duration;
  }

  private command(id: number, task: () => Promise<void>): Promise<void> {
    this.sequence = this.sequence.then(async () => {
      if (id !== this.generation) return;
      try {
        await task();
      } catch (e) {
        if (id === this.generation) this.fail(e as Error);
      }
    });
    return this.sequence;
  }

  private flush(): void {
    this.nextFlush = this.output.now() + 25000;
    this.sync.flush().catch((e: Error) => this.onMessage?.(explain(e)));
  }

  private record(action: () => void): void {
    try {
      action();
    } catch {
      this.onMessage?.('收听进度没有写入，请检查本机存储空间');
    }
  }

  private fail(error: Error): void {
    this.wants = false;
    this.focusResume = false;
    this.rememberPoint();
    this.retire();
    this.now.loading = false;
    this.now.message = '';
    this.now.error = explain(error);
    this.emit();
  }

  private rememberPoint(): void {
    if (this.desired && this.active?.book.item_id === this.desired.itemId && this.now.position < this.now.duration) {
      this.desired = { ...this.desired, at: this.movingTo ?? this.now.position };
    }
  }

  // Invalidate callbacks synchronously. The next command waits for the native decoder to be released,
  // but never for a server close. The durable journal owns that retry.
  private retire(idle: boolean = false): void {
    this.supersede();
    const retiring = this.detach(idle).catch(() => this.onMessage?.('未能释放播放会话，下次启动时将重试'));
    this.sequence = Promise.all([this.sequence, retiring]).then(() => {});
  }

  private finishInterval(action: string): void {
    if (this.now.playing || action === 'stop') {
      this.record(() => this.active?.recorder.cut(this.now.position, this.output.now(), action));
    }
  }

  private async detach(idle: boolean = false): Promise<void> {
    // An idle timeout must not submit a stale stop after another device has already moved ahead.
    if (!idle) this.finishInterval('stop');
    const old = this.active;
    this.active = undefined;
    this.waiting = undefined;
    this.outputId++;
    this.buffering = false;
    this.ready = false;
    this.seeking = false;
    this.requestedSeek = undefined;
    this.movingTo = undefined;
    this.retuning = false;
    this.pausedSince = undefined;
    this.idleSince = undefined;
    this.now.playing = false;
    await this.output.release();
    if (old) {
      if (!old.copy) await this.api.close(old.session, true);
      this.flush();
    }
  }

  private supersede(): number {
    const id = ++this.generation;
    this.waiting?.cancel.cancel();
    this.signal.cancel();
    this.signal = new Cancellation();
    this.output.cancelPending?.();
    return id;
  }

  stop(): Promise<void> {
    const id = this.supersede();
    this.wants = false;
    this.focusResume = false;
    this.desired = undefined;
    this.bedtime = undefined;
    this.clearQueue();
    return this.command(id, async () => {
      const speed = this.chosenRate;
      await this.detach();
      this.displayed = undefined;
      this.now = emptyPlayer();
      this.now.speed = speed;
      this.adjustGain();
      this.emit();
    });
  }

  open(itemId: string, at?: number, start: boolean = true, source?: 'offline' | 'online', version?: string,
    chapterStart: boolean = false): Promise<void> {
    this.clearQueue();
    return this.openEntry({ itemId, at, source, version, chapterStart }, start);
  }

  private clearQueue(): void {
    this.order++;
    this.pendingOrder = undefined;
    if (this.queueStop >= 0) this.now.timerEnd = 0;
    this.queue = [];
    this.queueTitle = '';
    this.queueIndex = -1;
    this.queueStop = -1;
  }

  playQueue(items: QueueItem[], index: number = 0, title: string = '收藏连播', exact: boolean = false): Promise<void> {
    if (!items[index]) return Promise.resolve();
    this.clearQueue();
    this.queue = items.slice();
    this.queueTitle = title;
    return this.selectQueue(index, exact);
  }

  selectQueue(index: number, exact: boolean = false, advance: boolean = false): Promise<void> {
    const entry = this.queue[index];
    if (!entry) return Promise.resolve();
    if (this.queueStop >= 0 && index > this.queueStop) this.sleep(0);
    this.pendingOrder = entry.favorite || entry.collection ? { previous: this.queueIndex, exact, advance } : undefined;
    this.queueIndex = index;
    return this.openEntry(entry, true);
  }

  private async checkSelection(selection: QueueSelection, entry: QueueItem, id: number): Promise<QueueItem | undefined> {
    const original = this.queueIndex;
    const result = await resolveOrder(this.api.client, this.queue, original, this.queueStop, selection, this.signal);
    if (id !== this.generation) return undefined;
    if (result.index < 0) {
      if (!selection.advance || selection.previous < 0) {
        throw new Error(selection.exact ? '这条音频已移除或暂不可播放，请刷新后重试' : '没有可以继续播放的音频');
      }
      // No eligible entry before the timer boundary. Keep the completed album
      // on screen and let the next explicit play start after that boundary.
      this.pendingOrder = undefined;
      this.desired = this.queue[selection.previous];
      const until = this.queueStop >= 0 ? this.queueStop : this.queue.length - 1;
      this.queue.splice(selection.previous + 1, until - selection.previous);
      this.queueIndex = selection.previous;
      this.order++;
      this.wants = false;
      if (this.now.timerAt || this.now.timerEnd || this.queueStop >= 0) this.endTimer();
      this.now.loading = false;
      this.now.message = '已听完';
      this.emit();
      return undefined;
    }
    if (result.items !== this.queue) {
      if (this.queueStop >= 0) {
        this.queueStop = Math.min(result.items.length - 1, result.index + this.queueStop - original);
      }
      this.queue = result.items;
      this.queueTitle = result.title || this.queueTitle;
      this.order++;
    } else if (entry.favorite && original !== result.index) {
      this.onMessage?.('已跳过失效的收藏音频');
    }
    this.queueIndex = result.index;
    return this.queue[result.index];
  }

  switchSource(source: 'offline' | 'online'): Promise<void> {
    const entry = this.desired;
    if (!entry || this.pendingOrder) return Promise.resolve();
    const start = this.wants || !!this.now.error;
    // Until the session actually opens, the UI may have book metadata but no
    // timeline. Retain the user's bookmark or track instead of pinning it to 0.
    if (this.now.book?.item_id !== entry.itemId || !this.now.chapter) {
      return this.openEntry({ ...entry, source }, start);
    }
    return this.reopen({ ...entry, at: this.now.position, source, version: this.now.book.media_version_id }, start);
  }

  // A timer or a loop belongs to one media timeline. Replacing its decoder or
  // renewing an expired stream must not turn it into an unbounded new play.
  private reopen(entry: QueueItem, start: boolean): Promise<void> {
    const book = this.now.book;
    if (!book || book.item_id !== entry.itemId ||
      (entry.version && entry.version !== book.media_version_id) ||
      (entry.at === undefined && this.now.repeatA < 0 && !this.now.timerEnd)) {
      return this.openEntry(entry, start);
    }
    return this.openEntry({ ...entry, at: entry.at ?? this.now.position, version: book.media_version_id }, start, true);
  }

  private clearTimeline(): void {
    const timer = this.now.timerAt;
    this.displayed = undefined;
    this.now = emptyPlayer();
    this.now.timerAt = timer;
  }

  private openEntry(entry: QueueItem, start: boolean, continuing: boolean = false): Promise<void> {
    const id = this.supersede();
    this.wants = start;
    this.focusResume = false;
    this.desired = entry.chapterStart ? { ...entry, chapterStart: false } : entry;
    this.now.loading = true;
    this.now.error = '';
    this.now.message = '正在恢复进度';
    this.emit();
    return this.command(id, async () => {
      await this.detach();
      if (id !== this.generation) return;
      const selection = this.pendingOrder;
      // Keep the prior chapter only while resolving an automatic transition:
      // the last item may have to remain visible when the list ends.
      if (selection && !selection.advance) {
        this.clearTimeline();
        this.now.loading = true;
      }
      if (selection && entry.source !== 'offline' && this.downloads?.network() !== 'offline') {
        this.now.message = entry.favorite ? '正在核对收藏音频' : '正在读取书单';
        this.emit();
        try {
          const selected = await this.checkSelection(selection, entry, id);
          if (!selected || id !== this.generation) return;
          entry = selected;
        } catch (e) {
          if (!(e instanceof NetworkError) || id !== this.generation || entry.source === 'online' ||
            !entry.version || !this.downloads?.usable(entry.itemId, entry.version)) throw e;
          entry = { ...entry, source: 'offline' };
        }
      }
      if (id !== this.generation) return;
      if (selection) {
        this.pendingOrder = undefined;
        this.desired = entry;
      }
      const speed = this.speedFor?.(entry.itemId) ?? this.chosenRate;
      this.chosenRate = rateAllowed(speed) ? speed : 1;
      if (selection ? selection.advance : !continuing) this.clearTimeline();
      this.now.speed = this.chosenRate;
      this.now.loading = true;
      this.now.message = '正在恢复进度';
      this.emit();
      const archive = this.downloads;
      const saved = archive?.find(entry.itemId);
      const explicit = entry.source === 'offline';
      const local = archive && saved?.status === 'ready' && (!entry.version || saved.version === entry.version);
      if (explicit && !local) throw new Error('此书暂无匹配的离线副本');
      if (local && entry.source !== 'online' && (explicit || this.preferLocal || archive.network() === 'offline')) {
        try {
          await this.openCopy(archive, entry, id);
          return;
        } catch (e) {
          if (explicit || archive.network() === 'offline' || this.active || id !== this.generation) throw e;
          this.onMessage?.('本机副本暂不可用，尝试在线播放');
        }
      }
      let book: Book;
      try {
        book = await this.api.client.get<Book>('items/' + safeId(entry.itemId), this.signal);
      } catch (e) {
        if (local && e instanceof NetworkError && entry.source !== 'online' && id === this.generation) {
          await this.openCopy(archive, entry, id);
          return;
        }
        throw e;
      }
      if (id !== this.generation) return;
      if (book.item_id !== entry.itemId) throw new Error('书目信息与本次请求不匹配');
      if (entry.version && entry.version !== book.media_version_id) throw new Error('音频版本已变化，请重新选择收听位置');
      this.now.book = book;
      this.now.localOnly = false;
      this.emit();
      const track = entry.track ? book.timeline?.tracks.find(t => t.track_id === entry.track) : undefined;
      if (entry.track && (!track || entry.version !== book.media_version_id)) throw new Error('单集版本已变化，请重新选择');
      const previous = await this.sync.beforeOpen(entry.itemId, this.signal);
      if (id !== this.generation) return;
      if (this.sync.journal.working().some(row => row.session.item_id === entry.itemId && !!row.conflict)) {
        throw new Error('这本书有不同的续听进度，请到「我的 → 进度同步」选择位置');
      }
      let at = entry.at ?? track?.offset_ms;
      if (at === undefined && previous?.pending && previous.position.media_version_id === book.media_version_id) {
        at = previous.position.book_ms;
      }
      const rules = this.fetchSkip(book.item_id, id);
      const target = await this.api.create(book, this.site, this.output.formats(), this.preference, at, this.signal);
      if (id !== this.generation) {
        await this.api.close(target.session, true);
        this.flush();
        return;
      }
      const clock = new BookClock(target.timeline);
      const active: Active = {
        session: target.session, book, clock,
        recorder: new Recorder(this.sync.journal, book, clock, target.session),
        limit: track ? track.offset_ms + track.duration_ms : undefined
      };
      this.active = active;
      this.renewAt = 0;
      this.reconnects = 0;
      this.position(target.position.book_ms);
      await this.loadSkip(active, rules);
      if (id !== this.generation) return;
      const start = this.startPoint(active, entry, this.now.position);
      if (this.now.position !== start) {
        await this.change(active, start, id);
      } else {
        await this.install(active, target, id);
      }
    });
  }

  private async openCopy(archive: Downloads, entry: QueueItem, id: number): Promise<void> {
    this.now.message = '正在核对离线许可';
    this.emit();
    const copy = await this.signal.watch(archive.open(entry.itemId, this.site, this.signal));
    if (id !== this.generation) return;
    const book = copy.archive.book;
    const clock = new BookClock(copy.archive.manifest.timeline);
    const track = entry.track ? clock.data.tracks.find(t => t.track_id === entry.track) : undefined;
    if (entry.track && (!track || entry.version !== book.media_version_id)) throw new Error('单集版本已变化，请重新选择');
    const active: Active = {
      book, clock, copy, session: copy.session,
      recorder: new Recorder(this.sync.journal, book, clock, copy.session),
      limit: track ? track.offset_ms + track.duration_ms : undefined
    };
    this.active = active;
    this.reconnects = 0;
    this.now.book = book;
    this.now.mode = 'offline';
    this.now.localOnly = copy.localOnly;
    active.skip = this.api.skips.value(book.item_id);
    if (archive.network() !== 'offline') this.fetchSkip(book.item_id, id);
    const at = this.startPoint(active, entry, entry.at ?? track?.offset_ms ?? copy.resume);
    this.position(at);
    if (copy.session.start_position.book_ms !== at) this.record(() => active.recorder.seek(at, this.output.now()));
    if (copy.localOnly) this.onMessage?.('本次进度仅保留在本机，联网后请重新打开专辑');
    await this.localWindow(active, at, id);
  }

  private async localWindow(active: Active, at: number, id: number): Promise<void> {
    this.now.message = '正在校验本机音频';
    this.emit();
    const window = await this.signal.watch(this.downloads!.window(active.copy!, at));
    if (id !== this.generation || this.active !== active) return;
    active.window = window;
    await this.bind(active, window, id);
  }

  private startPoint(active: Active, entry: QueueItem, position: number): number {
    const at = position >= active.clock.data.duration_ms ? 0 : Math.max(0, Math.floor(position));
    if (entry.at !== undefined) {
      return entry.chapterStart && active.skip ? introTarget(active.clock, at, active.skip) : at;
    }
    const start = Math.max(0, at - (entry.track ? 0 : this.rewindSeconds * 1000));
    if (!active.skip) return start;
    if (entry.track && active.limit) {
      const intro = start + active.skip.intro_seconds * 1000;
      return intro < active.limit - active.skip.outro_seconds * 1000 ? intro : start;
    }
    return start === active.clock.chapter(start).start_ms ? introTarget(active.clock, start, active.skip) : start;
  }

  private async fetchSkip(item: string, id: number): Promise<void> {
    try {
      const skip = await this.api.skips.refresh(item, this.signal);
      if (id === this.generation && skip) this.updateSkip(skip);
    } catch {
      // Older sites don't have per-album skip settings.
    }
  }

  private async loadSkip(active: Active, request: Promise<void>): Promise<void> {
    active.skip = this.api.skips.value(active.book.item_id);
    if (!active.skip) {
      // Optional settings must not hold playback behind a stalled endpoint.
      await this.signal.watch(Promise.race([request, this.system.wait(350)]));
    }
  }

  updateSkip(settings: SkipSettings): void {
    if (this.active?.book.item_id === settings.item_id) this.active.skip = settings;
  }

  private async install(active: Active, target: Playback, id: number): Promise<void> {
    const current = (): boolean => id === this.generation && active === this.active;
    this.now.loading = true;
    this.now.message = '正在缓冲';
    this.emit();
    const value = await this.api.ready(target, current, (status: string) => {
      if (current()) {
        this.now.message = status;
        this.emit();
      }
    }, this.signal);
    if (!current()) return;
    if (Date.parse(value.session.active_until) > Date.parse(active.session.active_until)) {
      active.session = value.session;
    }
    const window = mediaWindow(value, value.position);
    active.window = window;
    this.waiting = undefined;
    this.position(value.position.book_ms);
    this.now.mode = value.mode;
    await this.bind(active, window, id);
  }

  private async bind(active: Active, window: MediaWindow, id: number): Promise<void> {
    const current = (): boolean => id === this.generation && active === this.active;
    this.ready = false;
    this.buffering = false;
    const out = ++this.outputId;
    const valid = (): boolean => current() && out === this.outputId;
    const events: OutputEvents = {
      time: (ms: number) => { if (valid()) this.tick(active, window, ms); },
      completed: () => { if (valid()) this.completed(active, window); },
      buffering: (busy: boolean) => { if (valid()) this.buffer(busy); },
      interrupt: (kind: string) => { if (valid()) this.interrupt(kind); },
      error: (reason: Error) => { if (valid()) this.recover(reason); }
    };
    try {
      await this.output.load(window.source, active.session.media_version_id, window.offset, this.chosenRate, events);
    } catch (e) {
      if (!current()) return;
      if (this.mayTranscode(active, e as Error)) {
        const point = active.clock.point(this.now.position);
        active.forceTrack = point.track_id;
        const fallback = await this.api.select(active.session, point, undefined, true, this.signal);
        await this.install(active, fallback, id);
        return;
      }
      throw e;
    }
    if (!valid()) return;
    if (this.output.needsReload?.(this.chosenRate)) {
      await this.change(active, this.now.position, id);
      return;
    }
    if (this.output.actualRate !== undefined && this.output.actualRate !== this.chosenRate) {
      this.output.speed(this.chosenRate);
    }
    this.reportSound();
    this.ready = true;
    this.now.message = '';
    this.now.loading = false;
    this.now.error = '';
    if (this.wants && this.requestedSeek === undefined) await this.resumeReady(active);
    else {
      if (!this.wants) this.idleSince = this.output.now();
      this.emit();
    }
  }

  private mayTranscode(active: Active, error: Error): boolean {
    return !active.copy && error instanceof DecodeError && active.session.track_selection === true && this.preference === 'auto' &&
      active.window?.source.kind !== 'manifests' && active.forceTrack !== active.clock.track(this.now.position).track_id;
  }

  private recover(error: Error): void {
    const active = this.active;
    if (!active || !this.ready) return;
    const fallback = this.mayTranscode(active, error);
    if (error instanceof ProcessingError) {
      this.reloadAudio();
      return;
    }
    if (!this.wants || (!fallback && !(error instanceof NetworkError)) || this.reconnects >= 3) {
      this.fail(error);
      return;
    }
    ++this.outputId;
    const id = this.generation;
    this.ready = false;
    this.finishInterval('pause');
    this.now.playing = false;
    this.now.loading = true;
    this.now.message = fallback ? '正在切换到转码播放' : '连接中断，正在重试';
    this.emit();
    this.command(id, async () => {
      if (fallback) active.forceTrack = active.clock.track(this.now.position).track_id;
      else await this.signal.watch(this.system.wait(800 * ++this.reconnects));
      if (id === this.generation) await this.change(active, this.now.position, id);
    });
  }

  private async resumeReady(active: Active): Promise<void> {
    if (this.now.playing || !this.wants || !this.ready) return;
    if (active.copy && !this.downloads?.usable(active.book.item_id, active.session.media_version_id)) {
      throw new Error('离线许可已失效，请到下载中心重新验证');
    }
    const id = this.generation;
    this.adjustGain();
    try {
      await this.output.play();
    } catch (e) {
      if (id !== this.generation) return;
      if (e instanceof ProcessingError) {
        if (this.retuning) await this.change(active, this.now.position, id, true, true);
        else this.reloadAudio();
        return;
      }
      throw e;
    }
    if (id !== this.generation || active !== this.active || !this.wants || !this.ready) {
      await this.output.pause();
      return;
    }
    this.now.playing = true;
    this.now.error = '';
    this.now.loading = this.buffering;
    if (!this.buffering) this.record(() => active.recorder.start(this.now.position, this.output.now()));
    this.emit();
  }

  private buffer(busy: boolean): void {
    if (!this.ready || this.seeking || this.buffering === busy) return;
    this.buffering = busy;
    if (this.now.playing) {
      if (busy) this.finishInterval('pause');
      else this.record(() => this.active?.recorder.start(this.now.position, this.output.now()));
      this.now.loading = busy;
      this.now.message = busy ? '正在缓冲' : '';
      this.emit();
    }
  }

  private interrupt(kind: string): void {
    if (kind === 'resume') {
      if (this.focusResume && this.interrupted) this.play();
      this.focusResume = false;
      this.interrupted = false;
      return;
    }
    const resume = kind === 'pause' && this.wants;
    this.pause();
    this.focusResume = resume;
    this.interrupted = true;
  }

  play(): Promise<void> {
    this.focusResume = false;
    this.interrupted = false;
    if (this.now.error || (!this.ready && !this.now.loading)) {
      if (!this.desired) return Promise.resolve();
      if (this.now.message === '已听完') {
        if (this.queue.length) return this.selectQueue((this.queueIndex + 1) % this.queue.length);
        return this.openEntry({ ...this.desired, at: 0 }, true);
      }
      return this.reopen(this.desired, true);
    }
    const rewind = this.pausedSince !== undefined && !this.wants && this.rewindSeconds > 0 &&
      this.output.now() - this.pausedSince >= 30000;
    this.pausedSince = undefined;
    this.idleSince = undefined;
    this.wants = true;
    if (this.now.loading && !this.ready) return this.sequence;
    const id = this.generation;
    return this.command(id, async () => {
      const active = this.active;
      if (!active || this.now.playing) return;
      if (!active.copy && Date.parse(active.session.active_until) <= Date.now() + 15000) {
        try {
          active.session = await this.signal.watch(this.api.renew(active.session));
        } catch (e) {
          if (e instanceof ApiError && [404, 409, 410].includes(e.status)) {
            if (this.desired && id === this.generation && this.wants) {
              this.reopen({ ...this.desired, at: this.now.position }, true);
            }
            return;
          }
          throw e;
        }
      }
      if (rewind && this.wants && id === this.generation && this.requestedSeek === undefined) {
        const floor = active.limit ? active.clock.track(active.limit - 1).offset_ms : 0;
        const start = Math.max(floor, this.now.repeatA, this.now.position - this.rewindSeconds * 1000);
        if (start < this.now.position) await this.move(active, start, id);
      }
      if (id === this.generation && this.requestedSeek === undefined) await this.resumeReady(active);
    });
  }

  pause(): Promise<void> {
    if (this.wants && this.ready && this.now.playing) this.pausedSince = this.output.now();
    if (this.ready) this.idleSince = this.output.now();
    this.wants = false;
    this.focusResume = false;
    if (!this.ready && this.now.loading) {
      this.rememberPoint();
      this.retire();
      this.now.loading = false;
      this.now.message = '已暂停';
      this.emit();
      return this.sequence;
    }
    const id = this.generation;
    return this.command(id, async () => {
      if (this.ready && this.now.playing) await this.output.pause();
      this.finishInterval('pause');
      this.now.playing = false;
      this.now.loading = false;
      this.now.message = '';
      this.emit();
      this.flush();
    });
  }

  toggle(): Promise<void> {
    return this.wants ? this.pause() : this.play();
  }

  setSpeed(rate: number): void {
    if (!rateAllowed(rate)) return;
    this.chosenRate = rate;
    if (this.ready) {
      if (this.output.needsReload?.(rate)) {
        this.reloadAudio();
        return;
      }
      if (this.now.playing) this.record(() => this.active?.recorder.cut(this.now.position, this.output.now()));
      this.output.speed(rate);
    }
    this.reportSound();
    this.adjustGain();
    this.emit();
  }

  private reportSound(): void {
    this.now.speed = this.output.actualRate ?? this.chosenRate;
    const note = this.output.soundIssue ?? '';
    if (note && this.now.soundIssue !== note) this.onMessage?.(note);
    this.now.soundIssue = note;
  }

  private reloadAudio(): void {
    const active = this.active;
    if (!active || !this.ready || this.retuning) return;
    const id = this.generation;
    this.retuning = true;
    this.command(id, async () => {
      try {
        if (this.active !== active || !this.ready) return;
        await this.change(active, this.now.position, id, true, true);
      } finally {
        this.retuning = false;
      }
    });
  }

  rememberBedtime(enabled: boolean): void {
    this.rememberSleep = enabled;
    if (!enabled) this.bedtime = undefined;
  }

  private endTimer(): void {
    const book = this.now.book;
    if (this.bedtime && book && this.rememberSleep) {
      const point = sleepRecord(this.bedtime, book.item_id, book.media_version_id ?? '', this.now.position);
      if (point) this.onBedtime?.(point);
    }
    this.sleep(0);
    this.onMessage?.('定时结束，已暂停');
  }

  sleep(minutes: number, chapters: number = 0, preserveStart: boolean = false): void {
    if (!Number.isInteger(minutes) || !Number.isInteger(chapters) || minutes < 0 || chapters < 0) return;
    if (!preserveStart) {
      const book = this.now.book;
      this.bedtime = this.rememberSleep && (minutes || chapters) && book?.media_version_id ?
        { item: book.item_id, version: book.media_version_id, title: book.title.slice(0, 256),
          from: this.now.position, created: Date.now() } : undefined;
    }
    this.now.timerAt = minutes > 0 ? Date.now() + Math.min(minutes, 360) * 60000 : 0;
    this.now.timerEnd = 0;
    this.queueStop = -1;
    if (chapters > 0 && !minutes && this.clock) {
      if (this.now.repeatA >= 0) this.repeat();
      if (this.active?.limit && this.queueIndex >= 0) {
        this.queueStop = Math.min(this.queue.length - 1, this.queueIndex + Math.min(99, chapters) - 1);
        if (this.queueIndex === this.queueStop) this.now.timerEnd = this.active.limit;
      } else this.now.timerEnd = this.clock.endAfter(this.now.position, Math.min(99, chapters));
    }
    this.adjustGain();
    this.emit();
  }

  extendTimer(minutes: number): void {
    if (this.now.timerAt && Number.isInteger(minutes) && minutes > 0) {
      this.now.timerAt += minutes * 60000;
    } else if (this.queueStop >= 0 && this.queueStop < this.queue.length - 1) {
      this.queueStop++;
      this.now.timerEnd = 0;
    } else if (this.now.timerEnd && this.clock && this.now.timerEnd < this.now.duration) {
      this.now.timerEnd = Math.min(this.active?.limit ?? this.now.duration, this.clock.endAfter(this.now.timerEnd, 1));
    }
    this.adjustGain();
    this.emit();
  }

  private adjustGain(): void {
    let remaining = Infinity;
    if (this.now.timerAt && !this.finishTimerChapter) remaining = this.now.timerAt - Date.now();
    if (this.now.timerEnd) remaining = (this.now.timerEnd - this.now.position) / this.now.speed;
    const gain = this.fadeSeconds > 0 ? clamp(remaining / (1000 * this.fadeSeconds), 0, 1) : 1;
    if (gain === this.gain) return;
    this.gain = gain;
    this.output.gain?.(gain);
  }

  repeat(a: number = -1, b: number = -1, count: number = 0): void {
    if (a === -1) b = -1;
    if (!Number.isFinite(a) || !Number.isFinite(b) || !Number.isInteger(count) || count < 0 ||
      a < -1 || a >= this.now.duration || (b >= 0 && (b - a < 500 || b > this.now.duration))) {
      throw new Error('请把终点设置在起点至少半秒之后');
    }
    if (b >= 0 && (this.now.timerEnd || this.queueStop >= 0)) this.sleep(0);
    this.now.repeatA = a;
    this.now.repeatB = b;
    this.now.repeatCount = b < 0 ? 0 : count;
    this.now.repeatPass = b < 0 ? 0 : 1;
    this.emit();
  }

  private loopAgain(): boolean {
    if (this.now.repeatCount > 0 && this.now.repeatPass >= this.now.repeatCount) {
      this.repeat();
      return false;
    }
    this.now.repeatPass++;
    return true;
  }

  jump(forward: boolean): Promise<void> {
    const at = this.requestedSeek ?? this.movingTo ?? this.now.position;
    const target = at + 1000 * (forward ? this.forwardSeconds : -this.backSeconds);
    const limit = this.active?.limit;
    return this.seek(limit ? clamp(target, this.active!.clock.track(limit - 1).offset_ms, limit - 1) : target);
  }

  chapter(next: boolean): Promise<void> {
    if (this.desired?.track && this.queueIndex >= 0) {
      const index = this.queueIndex + (next ? 1 : -1);
      if (this.queue[index]) return this.selectQueue(index);
      this.onMessage?.(next ? '已是最后一条' : '已是第一条');
      return Promise.resolve();
    }
    if (!this.clock) return Promise.resolve();
    const at = next ? this.clock.next(this.now.position) : this.clock.previous(this.now.position);
    if (at === undefined || (next && this.active?.limit && at >= this.active.limit)) {
      if (next && this.queue[this.queueIndex + 1]) return this.selectQueue(this.queueIndex + 1);
      this.onMessage?.('已是最后一章');
      return Promise.resolve();
    }
    return this.seekChapter(at);
  }

  seekChapter(at: number): Promise<void> {
    const skip = this.active?.skip ?? (this.now.book ? this.api.skips.value(this.now.book.item_id) : undefined);
    return this.seek(this.clock && skip ? introTarget(this.clock, at, skip) : at);
  }

  seek(request: number): Promise<void> {
    const active = this.active;
    if (!Number.isFinite(request) || !this.now.duration) return Promise.resolve();
    const at = clamp(Math.floor(request), 0, this.now.duration - 1);
    if (this.now.timerEnd && at >= this.now.timerEnd) this.sleep(0);
    this.pausedSince = undefined;
    if (!this.wants) this.idleSince = this.output.now();
    if (!active) {
      if (this.desired && this.now.message === '已暂停') {
        if (this.now.repeatB >= 0 && (at < this.now.repeatA || at >= this.now.repeatB)) this.repeat();
        return this.reopen({ ...this.desired, at }, false);
      }
      return Promise.resolve();
    }
    if (!this.ready && !this.now.loading) return Promise.resolve();
    this.requestedSeek = at;
    if (this.seeking) return this.sequence;
    this.seeking = true;
    const id = this.generation;
    return this.command(id, async () => {
      try {
        while (this.requestedSeek !== undefined && id === this.generation && active === this.active) {
          const destination = this.requestedSeek;
          this.requestedSeek = undefined;
          this.movingTo = destination;
          await this.move(active, destination, id);
          if (id === this.generation && this.wants && this.requestedSeek === undefined) await this.resumeReady(active);
        }
      } finally {
        if (id === this.generation) {
          this.movingTo = undefined;
          this.seeking = false;
        }
      }
    });
  }

  private async move(active: Active, at: number, id: number): Promise<void> {
    if (this.now.repeatB >= 0 && (at < this.now.repeatA || at >= this.now.repeatB)) this.repeat();
    if (active.limit && (at >= active.limit || at < active.clock.track(active.limit - 1).offset_ms)) {
      active.limit = undefined;
      this.clearQueue();
      this.desired = { itemId: active.book.item_id, source: this.desired?.source, version: active.session.media_version_id };
    }
    const window = active.window;
    if (this.ready && window && !this.waiting && this.output.nativeSeek?.() !== false &&
      at >= window.start && at < window.end && window.source.kind !== 'manifests') {
      if (this.now.playing) this.record(() => active.recorder.cut(this.now.position, this.output.now()));
      await this.output.seek(at - window.start);
      if (id !== this.generation || active !== this.active) return;
      this.record(() => active.recorder.seek(at, this.output.now()));
      this.position(at);
      this.adjustGain();
      this.emit();
    } else {
      await this.change(active, at, id, false, true);
    }
  }

  private async change(active: Active, at: number, id: number, natural: boolean = false,
    reuse: boolean = false): Promise<void> {
    this.outputId++;
    this.finishInterval('pause');
    this.now.playing = false;
    this.ready = false;
    this.now.loading = true;
    this.now.message = '正在缓冲';
    this.emit();
    await this.output.release();
    if (id !== this.generation) return;
    if (active.copy) {
      if (!natural || this.now.position !== at) this.record(() => active.recorder.seek(at, this.output.now()));
      this.position(at);
      await this.localWindow(active, at, id);
      return;
    }
    const point = active.clock.point(at);
    const source = active.window;
    if (reuse && !this.waiting && source && source.source.kind !== 'manifests' &&
      at >= source.start && at < source.end && Date.parse(active.session.active_until) > Date.now() + 15000) {
      if (!natural || this.now.position !== at) this.record(() => active.recorder.seek(at, this.output.now()));
      this.position(at);
      active.window = { ...source, offset: at - source.start };
      await this.bind(active, active.window, id);
      return;
    }
    if (active.forceTrack !== point.track_id) active.forceTrack = undefined;
    const queued = this.waiting;
    this.waiting = undefined;
    const match = queued && natural && queued.at === at && queued.target === active.window?.targetId;
    if (!match) queued?.cancel.cancel();
    let result = match ? await this.signal.watch(queued.promise) : undefined;
    if (id !== this.generation) return;
    if (!result) result = await this.api.select(active.session, point, undefined, !!active.forceTrack, this.signal);
    if (id !== this.generation) return;
    if (!natural || this.now.position !== at) this.record(() => active.recorder.seek(at, this.output.now()));
    this.position(at);
    await this.install(active, result, id);
  }

  private prefetch(active: Active, window: MediaWindow): void {
    if (active.copy || this.waiting || !this.wants || this.seeking || this.buffering || (active.limit && active.limit <= window.end) ||
      (this.now.timerEnd > 0 && this.now.timerEnd <= window.end) || (this.now.repeatB > 0 && this.now.repeatB <= window.end) ||
      (active.skip && (active.skip.intro_seconds || active.skip.outro_seconds) &&
        active.clock.index(window.end - 1) !== active.clock.index(window.end)) ||
      !canPrefetch(active.session, window, this.now.position, this.now.speed, this.now.duration, this.output.buffered())) return;
    const at = window.end;
    const point = active.clock.point(at);
    const signal = new Cancellation();
    const detach = this.signal.listen(() => signal.cancel());
    const current = (): boolean => !signal.stopped && this.active === active && active.window === window;
    const promise = this.api.select(active.session, point, window.targetId, active.forceTrack === point.track_id, signal)
      .then(result => this.api.ready(result, current, () => {}, signal))
      .then(result => {
        const next = mediaWindow(result, point, true);
        if (!current()) return undefined;
        this.output.prefetch?.(next.source, point.media_version_id, signal);
        return result;
      })
      .catch(() => undefined) // PLAYBACK_TARGET_CHANGED, or an interrupted speculative request.
      .finally(detach);
    this.waiting = { at, target: window.targetId, promise, cancel: signal };
  }

  private tick(active: Active, window: MediaWindow, offset: number): void {
    if (!this.ready || !this.now.playing || this.seeking || this.buffering || !Number.isFinite(offset)) return;
    const previous = this.now.position;
    const at = clamp(window.start + Math.floor(offset), window.start, window.end);
    if (at < previous) return;
    const prior = this.now.index;
    const timedOut = this.now.timerEnd > 0 && at >= this.now.timerEnd;
    this.position(timedOut ? Math.max(previous, this.now.timerEnd) : at);
    if (offset > window.offset + 5000) this.reconnects = 0;
    this.record(() => active.recorder.tick(this.now.position, this.output.now()));
    this.adjustGain();
    if (timedOut) {
      this.completed(active, window, this.now.position);
      return;
    } else if (this.now.repeatB > 0 && at >= this.now.repeatB && this.loopAgain()) {
      this.seek(this.now.repeatA);
    } else if (active.limit && at >= active.limit) {
      this.completed(active, window);
    } else if (active.skip && this.now.repeatA < 0 && at < window.end) {
      const skip = active.skip;
      const end = active.limit ?? active.clock.chapter(at).end_ms;
      const threshold = end - skip.outro_seconds * 1000;
      if (!active.limit && prior !== this.now.index) {
        const intro = introTarget(active.clock, at, skip);
        if (intro > at) this.seek(intro);
      } else if (skip.outro_seconds && previous < threshold && at >= threshold) {
        const track = active.clock.track(at);
        const next = active.limit ?
          (track.offset_ms + skip.intro_seconds * 1000 < threshold ? end : undefined) :
          skipTarget(active.clock, at, skip);
        if (next !== undefined && next > at) {
          if (active.limit || end === this.now.duration || (this.now.timerEnd && this.now.timerEnd <= end)) {
            // The skipped tail is a seek. It must never inflate the listen interval.
            this.finishInterval('pause');
            this.now.playing = false;
            this.record(() => active.recorder.seek(end, this.output.now()));
            this.completed(active, window, end);
            return;
          }
          this.seek(next);
        }
      }
    }
    this.prefetch(active, window);
    this.emit();
  }

  private completed(active: Active, window: MediaWindow, boundary?: number): void {
    if (!this.ready || this.seeking || active.window !== window) return;
    this.ready = false;
    this.outputId++;
    const end = boundary ?? Math.min(active.limit ?? window.end, window.end);
    this.position(end);
    this.finishInterval('pause');
    this.now.playing = false;
    const id = this.generation;
    const expires = this.now.timerAt > 0 && Date.now() >= this.now.timerAt;
    const inside = end < (active.limit ?? this.now.duration) && active.clock.index(end - 1) === active.clock.index(end);
    const stopHere = (this.now.timerEnd > 0 && end >= this.now.timerEnd) ||
      (expires && !(this.finishTimerChapter && inside));
    if (expires && !stopHere) this.sleep(0, 1, true);
    if (stopHere) {
      this.wants = false;
      this.endTimer();
    }
    if (this.wants && !stopHere && this.now.repeatB > 0 && end >= this.now.repeatB && this.loopAgain()) {
      this.command(id, () => this.change(active, this.now.repeatA, id));
    } else if (end < (active.limit ?? this.now.duration) && (stopHere || !this.wants)) {
      this.rememberPoint();
      this.retire();
      this.now.message = '已暂停';
      this.now.loading = false;
    } else if (end < (active.limit ?? this.now.duration)) {
      const at = active.skip && !active.limit && this.now.repeatA < 0 && active.clock.chapter(end).start_ms === end ?
        introTarget(active.clock, end, active.skip) : end;
      this.command(id, () => this.change(active, at, id, true));
    } else {
      if (!active.limit && !this.now.localOnly) {
        this.record(() => this.onFinished?.(active.book, active.session.branch_id,
          active.clock.point(active.clock.data.duration_ms)));
      }
      const next = this.queue[this.queueIndex + 1];
      const tail = this.queue[this.queueIndex];
      const refreshTail = tail?.collection && tail.source !== 'offline' && this.downloads?.network() !== 'offline';
      if ((next || refreshTail) && this.wants && this.automatic) {
        this.selectQueue(next ? this.queueIndex + 1 : this.queueIndex, false, true);
        return;
      }
      if (this.now.timerAt || this.now.timerEnd || this.queueStop >= 0) this.endTimer();
      this.wants = false;
      this.now.loading = false;
      this.now.message = '已听完';
      this.command(id, async () => {
        await this.detach();
        this.emit();
      });
    }
    this.emit();
    this.flush();
  }

  private idle(active: Active): void {
    const entry = this.desired;
    if (!entry || active.copy || this.seeking || this.wants || !this.ready) return;
    const keep = this.queueIndex >= 0 || this.pausedSince === undefined || this.now.repeatA >= 0 || this.now.timerEnd > 0;
    this.desired = { ...entry, at: keep ? this.now.position : undefined };
    this.focusResume = false;
    this.retire(true);
    this.now.message = '已暂停';
    this.now.loading = false;
    this.emit();
    const id = this.generation;
    this.sequence.then(() => {
      if (id === this.generation) this.refreshPaused();
    });
  }

  async refreshPaused(): Promise<void> {
    const id = this.generation;
    const entry = this.desired;
    const display = this.displayed;
    if (!entry || !display || entry.at !== undefined || this.active || this.wants ||
      this.now.message !== '已暂停' || this.refreshId === id || !this.sync.online()) return;
    this.refreshId = id;
    try {
      const journal = this.sync.journal;
      if (journal.recent(entry.itemId)?.pending) await this.sync.flush();
      if (id !== this.generation || journal.recent(entry.itemId)?.pending ||
        journal.working().some(b => b.session.item_id === entry.itemId && !!b.conflict)) return;
      const version = journal.revision;
      const result = await this.api.client.get<Progress>('items/' + safeId(entry.itemId) + '/progress', this.signal);
      const point = result.position;
      if (!point || id !== this.generation || journal.revision !== version || this.active || this.wants ||
        this.desired !== entry || (result.item_id && result.item_id !== entry.itemId) ||
        !samePoint(point, display.point(point.book_ms)) || point.book_ms === this.now.position) return;
      this.position(point.book_ms);
      this.emit();
      this.onMessage?.('续听位置已同步到 ' + clock(point.book_ms));
    } catch {
      // A failed background refresh never clears a known local position.
    } finally {
      if (this.refreshId === id) this.refreshId = -1;
    }
  }

  // Called by the ability's clock while the UI is hidden as well as while it is visible.
  pulse(): void {
    if (this.now.timerAt > 0 && Date.now() >= this.now.timerAt) {
      if (this.finishTimerChapter && this.clock && this.now.playing) this.sleep(0, 1, true);
      else {
        this.pause();
        this.endTimer();
        return;
      }
    }
    this.adjustGain();
    const active = this.active;
    if (!active) return;
    if (this.idleSince !== undefined && !this.wants && this.output.now() - this.idleSince >= 300000) {
      this.idle(active);
      if (!this.active) return;
    }
    if (this.output.now() >= this.nextFlush) this.flush();
    if (active.copy) {
      if (this.ready && !this.downloads?.usable(active.book.item_id, active.session.media_version_id)) {
        this.fail(new Error('离线许可已失效，请到下载中心重新验证'));
      } else if (!this.now.localOnly && Date.parse(active.session.sync_deadline_at) <= Date.now()) {
        this.now.localOnly = true;
        this.onMessage?.('进度同步期限已过，接下来的记录仅保存在本机');
        this.emit();
      }
      return;
    }
    if (this.now.playing && !this.renewing && Date.now() >= this.renewAt &&
      Date.parse(active.session.active_until) - Date.now() <= 45000) {
      this.renewing = true;
      this.api.renew(active.session).then(result => {
        if (this.active === active) active.session = result;
      }).catch((e: Error) => {
        if (this.active !== active) return;
        this.renewAt = Date.now() + 10000;
        if (!(e instanceof NetworkError) || Date.parse(active.session.active_until) <= Date.now()) this.fail(e);
      }).finally(() => { this.renewing = false; });
    }
  }

  settled(): Promise<void> {
    return this.sequence;
  }
}

export class DecodeError extends Error {
  constructor() {
    super('无法解码这段音频，请重试或在设置中选择转码');
  }
}

export class ProcessingError extends Error {
  constructor() { super('这段音频不支持自定义音效'); }
}

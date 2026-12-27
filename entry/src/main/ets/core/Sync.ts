import { Book, Point, Progress, Session } from './Models';
import { ApiError, Client, explain, NetworkError, parse, safeId } from './Site';
import { BookClock, clamp, samePoint } from './Timeline';
import { DailyBook, Heard, localDate, splitDays } from './History';
import { Cancellation } from './Cancel';
import { Services, Store } from './Store';

export interface EventPoint {
  action: string;
  position: Point;
  listened_ms?: number;
}

export interface ListenEvent extends EventPoint {
  event_id: string;
  device_id: string;
  session_id: string;
  sequence: number;
  item_id: string;
  media_version_id: string;
  client_at: string;
  interval_start?: Point;
}

export interface Batch {
  base_revision: number;
  batch_id: string;
  branch_id: string;
  events: ListenEvent[];
}

export interface Receipt {
  batch_id: string;
  branch_id: string;
  request_sha256: string;
  base_revision: number;
  durable: boolean;
  accepted_through_sequence: number;
  event_ids: string[];
  outcome: string;
  next_base_revision?: number;
  conflict_id?: string;
}

export interface Resolution {
  conflict_id?: string;
  state?: string;
  choice: string;
  branch_mode: string;
  next_base_revision: number;
  progress: Progress;
}

export interface Conflict {
  conflict_id: string;
  branch_id: string;
  item_id: string;
  state: string;
  branch_position: Point;
  current: Progress;
  current_media_version_id?: string;
  resolution?: Resolution;
}

interface PendingChoice {
  key: string;
  body: string;
}

export interface Branch {
  title?: string;
  touched?: number;
  session: Session;
  last: Point;
  base: number;
  next: number;
  unsent: number;
  mode: string;
  conflict?: string;
  choice?: PendingChoice;
  frozen?: string;
  pending?: string;
  needsClose?: boolean;
  closed?: boolean;
}

export interface PendingFinish {
  item: string;
  title: string;
  end: Point;
  branch: string;
  key: string;
  revision?: number;
  issue?: string;
}

export interface Completion {
  item_id: string;
  completed: boolean;
  revision: number;
}

export interface Resume {
  book: Book;
  position: Point;
  branch: string;
  pending: boolean;
  at: number;
}

export function compact(book: Book): Book {
  return {
    item_id: book.item_id, title: book.title, media_version_id: book.media_version_id,
    duration_ms: book.duration_ms, cover: book.cover, card: book.card, library_id: book.library_id,
    authors: book.authors, narrators: book.narrators, series: book.series
  };
}

// Only the fixed fields of the sync schema participate in the digest. Preserve array order.
export function canonicalBatch(batch: Batch): string {
  const keys = ['base_revision', 'batch_id', 'branch_id', 'events', 'action', 'client_at',
    'device_id', 'event_id', 'interval_start', 'item_id', 'listened_ms', 'media_version_id',
    'position', 'sequence', 'session_id', 'book_ms', 'track_id', 'track_ms'];
  return JSON.stringify(batch, keys.sort());
}

export function verifyReceipt(batch: Batch, digest: string, receipt: Receipt): void {
  const events = batch.events;
  const normal = receipt.outcome === 'applied' || receipt.outcome === 'history_only';
  const valid = normal ? Number.isSafeInteger(receipt.next_base_revision) && (receipt.next_base_revision ?? -1) >= 0 :
    receipt.outcome === 'conflict_pending' && !!receipt.conflict_id;
  if (!valid || receipt.durable !== true || receipt.batch_id !== batch.batch_id ||
    receipt.branch_id !== batch.branch_id || receipt.base_revision !== batch.base_revision ||
    receipt.request_sha256 !== digest || receipt.accepted_through_sequence !== events[events.length - 1].sequence ||
    !Array.isArray(receipt.event_ids) || receipt.event_ids.length !== events.length ||
    !events.every((event: ListenEvent, i: number) => receipt.event_ids[i] === event.event_id)) {
    throw new Error('同步回执校验失败，记录已保留');
  }
}

function eventKey(sequence: number): string {
  return String(sequence).padStart(16, '0');
}

export class Journal {
  readonly owner: string;
  revision = 0;
  private db: Store;
  private system: Services;

  constructor(owner: string, db: Store, system: Services) {
    this.owner = owner;
    this.db = db;
    this.system = system;
  }

  open(session: Session): void {
    const existing = this.db.read<Branch>(this.owner, 'branches', session.branch_id);
    if (existing) {
      if (existing.session.session_id !== session.session_id) throw new Error('播放分支与会话不匹配');
      return;
    }
    this.save({ session, last: session.start_position, base: session.initial_base_revision,
      next: 1, unsent: 0, mode: session.branch_mode });
  }

  private save(row: Branch): void {
    const work = row.unsent || row.needsClose || row.conflict || row.frozen || row.pending;
    this.db.write(this.owner, 'branches', row.session.branch_id, row,
      work ? Math.max(1, row.touched ?? 0) : 0);
    this.revision++;
  }

  private load(id: string): Branch {
    const row = this.db.read<Branch>(this.owner, 'branches', id);
    if (!row) throw new Error('本机播放分支已丢失');
    return row;
  }

  branch(id: string): Branch | undefined {
    return this.db.read<Branch>(this.owner, "branches", id);
  }

  branches(): Branch[] {
    return this.db.list<Branch>(this.owner, 'branches');
  }

  working(): Branch[] {
    return this.db.ranked<Branch>(this.owner, 'branches', 1);
  }

  pending(rows: Branch[] = this.working()): number {
    return rows.reduce((n, row) => n + row.unsent + (row.conflict ? 1 : 0), 0);
  }

  receipts(): Receipt[] {
    return this.db.ranked<Receipt>(this.owner, 'receipts', 0, 20);
  }

  days(): Heard[] {
    return this.db.list<Heard>(this.owner, 'days');
  }

  dayTotal(date: string): number {
    return this.db.read<Heard>(this.owner, 'days', date)?.ms ?? 0;
  }

  day(date: string): DailyBook[] {
    return this.db.list<DailyBook>(this.owner, 'day/' + date).sort((a, b) => b.at - a.at);
  }

  // These are derived local totals only. Leave the resume point, timeline,
  // receipt queue, notes and events (including unsent intervals) untouched.
  clearListening(date?: string): void {
    this.db.transaction(() => {
      const dates = date === undefined ? this.days().map(row => row.day) : [date];
      for (const day of dates) {
        localDate(day);
        this.db.removeBox(this.owner, 'day/' + day);
        this.db.remove(this.owner, 'days', day);
      }
    });
    this.revision++;
  }

  receipt(id: string): Receipt | undefined {
    return this.db.read<Receipt>(this.owner, 'receipts', id);
  }

  private heard(now: number, ms: number, book: Book, position: Point): void {
    for (const slice of splitDays(now, ms)) {
      const key = slice.day;
      const total = this.db.read<Heard>(this.owner, 'days', key)?.ms ?? 0;
      this.db.write<Heard>(this.owner, 'days', key, { day: key, ms: total + slice.ms });
      const box = 'day/' + key;
      const previous = this.db.read<DailyBook>(this.owner, box, book.item_id);
      this.db.write<DailyBook>(this.owner, box, book.item_id, {
        book: compact(book), ms: (previous?.ms ?? 0) + slice.ms, at: now, position
      });
    }
  }

  recent(item: string): Resume | undefined {
    return this.db.read<Resume>(this.owner, 'recent', item);
  }

  finishes(): PendingFinish[] {
    return this.db.list<PendingFinish>(this.owner, 'finishes');
  }

  finish(item: string): PendingFinish | undefined {
    return this.db.read<PendingFinish>(this.owner, 'finishes', item);
  }

  finished(book: Book, branch: string, end: Point): void {
    const last = this.recent(book.item_id);
    const row = this.branch(branch);
    if (!last?.pending || last.branch !== branch || !samePoint(last.position, end) ||
      !row || row.frozen || row.mode !== 'progress' || row.session.media_version_id !== end.media_version_id) return;
    this.saveFinish({ item: book.item_id, title: book.title, branch, end, key: this.system.id(),
      revision: book.card?.completion_revision });
  }

  saveFinish(row: PendingFinish): void {
    this.db.write(this.owner, 'finishes', row.item, row);
    this.revision++;
  }

  clearFinish(row: PendingFinish): void {
    if (this.finish(row.item)?.key !== row.key) return;
    this.db.remove(this.owner, 'finishes', row.item);
    this.revision++;
  }

  history(limit?: number, offset?: number): Resume[] {
    return this.db.ranked<Resume>(this.owner, 'recent', 0, limit, offset);
  }

  record(book: Book, id: string, events: EventPoint[], now: number = Date.now()): void {
    if (!events.length) return;
    this.db.transaction(() => {
      const row = this.load(id);
      const s = row.session;
      if (book.item_id !== s.item_id || book.media_version_id !== s.media_version_id ||
        events.some((point: EventPoint) => point.position.media_version_id !== s.media_version_id)) {
        throw new Error('进度与当前音频版本不匹配');
      }
      const day = new Date(now);
      row.touched = now;
      row.title = book.title;
      const maySync = !row.frozen && Date.parse(s.sync_deadline_at) > now;
      let listened = 0;
      for (const change of events) {
        const ms = change.listened_ms ?? 0;
        const valid = change.action === 'listen' && change.position.book_ms > row.last.book_ms &&
          Number.isSafeInteger(ms) && ms > 0 && ms <= 120000;
        if (valid) listened += ms;
        if (maySync) {
          const event: ListenEvent = {
            event_id: this.system.id(), session_id: s.session_id, device_id: s.device_id, sequence: row.next++,
            item_id: s.item_id, media_version_id: s.media_version_id, client_at: day.toISOString(),
            action: change.action === 'listen' && !valid ? 'seek' : change.action, position: change.position,
            interval_start: valid ? row.last : undefined, listened_ms: valid ? ms : undefined
          };
          this.db.write(this.owner, 'events/' + id, eventKey(event.sequence), event);
          row.unsent++;
        }
        row.last = change.position;
      }
      if (listened > 0) this.heard(now, listened, book, row.last);
      if (row.mode !== 'history_only') {
        const finish = this.finish(book.item_id);
        if (finish && (finish.branch !== id || !samePoint(finish.end, row.last))) this.clearFinish(finish);
        const recent: Resume = { book: compact(book), position: row.last, branch: id, pending: maySync, at: now };
        this.db.write(this.owner, 'recent', book.item_id, recent, recent.at);
      }
      this.save(row);
    });
  }

  markClosing(id: string): void {
    const row = this.load(id);
    row.needsClose = true;
    this.save(row);
  }

  closed(id: string): void {
    const row = this.load(id);
    row.needsClose = false;
    row.closed = true;
    this.save(row);
  }

  freeze(id: string, error: string): void {
    const row = this.load(id);
    row.frozen = error;
    this.save(row);
  }

  prepare(id: string, limit: number): string | undefined {
    const row = this.load(id);
    if (row.conflict || row.frozen) return undefined;
    if (row.pending) return row.pending;
    if (!row.unsent) return undefined;
    if (Date.parse(row.session.sync_deadline_at) <= Date.now()) {
      this.freeze(id, '同步期限已过，记录已保留');
      return undefined;
    }
    const events = this.db.list<ListenEvent>(this.owner, 'events/' + id, clamp(limit, 1, 40));
    if (!events.length) throw new Error('本机待同步记录不完整');
    row.pending = canonicalBatch({ batch_id: this.system.id(), branch_id: id, base_revision: row.base, events });
    this.save(row);
    return row.pending;
  }

  accept(raw: string, receipt: Receipt): void {
    const batch = parse<Batch>(raw);
    verifyReceipt(batch, this.system.hash(raw), receipt);
    this.db.transaction(() => {
      // Reload after await. New events may have arrived while this exact batch was in flight.
      const row = this.load(batch.branch_id);
      if (row.pending !== raw) throw new Error('进度批次已变化');
      this.db.write(this.owner, 'receipts', batch.branch_id, receipt, Date.now());
      row.base = receipt.next_base_revision ?? row.base;
      row.conflict = receipt.outcome === 'conflict_pending' ? safeId(receipt.conflict_id ?? '') : undefined;
      if (receipt.outcome === 'history_only') row.mode = 'history_only';
      for (const event of batch.events) this.db.remove(this.owner, 'events/' + batch.branch_id, eventKey(event.sequence));
      row.unsent -= batch.events.length;
      row.pending = undefined;
      this.save(row);
      const recent = this.recent(row.session.item_id);
      if (recent?.branch === batch.branch_id && !row.conflict && row.unsent === 0) {
        recent.pending = false;
        this.db.write(this.owner, 'recent', row.session.item_id, recent, recent.at);
      }
    });
  }

  choose(conflict: Conflict, choice: string, position?: Point): PendingChoice {
    if (!['current', 'branch', 'position'].includes(choice) || conflict.state !== 'pending') throw new Error('无效的进度选择');
    const version = conflict.current_media_version_id;
    if (!version || (choice === 'branch' && version !== conflict.branch_position.media_version_id) ||
      (choice === 'position' && position?.media_version_id !== version)) throw new Error('请选择当前音频版本的进度');
    const body = JSON.stringify({ expected_revision: conflict.current.revision,
      expected_media_version_id: version, choice, position: choice === 'position' ? position : undefined });
    const row = this.db.read<Branch>(this.owner, 'branches', conflict.branch_id);
    if (row && (row.conflict !== conflict.conflict_id || row.session.item_id !== conflict.item_id)) {
      throw new Error('进度冲突已变化，请刷新后重试');
    }
    if (row?.choice?.body === body) return row.choice;
    const pending: PendingChoice = { key: this.system.id(), body };
    if (row) {
      row.choice = pending;
      this.save(row);
    }
    return pending;
  }

  clearChoice(branchId: string, key: string): void {
    const row = this.db.read<Branch>(this.owner, 'branches', branchId);
    if (row?.choice?.key === key) {
      row.choice = undefined;
      this.save(row);
    }
  }

  resolved(id: string, result: Resolution): void {
    this.db.transaction(() => {
      const row = this.db.read<Branch>(this.owner, 'branches', id);
      if (!row) return;
      if ((result.conflict_id && result.conflict_id !== row.conflict) ||
        (result.state && result.state !== 'resolved') || !['current', 'position', 'branch'].includes(result.choice) ||
        (result.progress?.item_id && result.progress.item_id !== row.session.item_id) ||
        !Number.isSafeInteger(result.next_base_revision) || result.next_base_revision !== result.progress?.revision ||
        result.branch_mode !== (result.choice === 'branch' ? 'progress' : 'history_only')) {
        throw new Error('站点返回的进度选择与当前书目不匹配');
      }
      row.mode = result.branch_mode;
      row.base = result.next_base_revision;
      row.conflict = undefined;
      row.choice = undefined;
      this.save(row);
      const recent = this.recent(row.session.item_id);
      if (recent?.branch !== id) return;
      if (result.branch_mode === 'history_only') {
        if (!result.progress.position) {
          this.db.remove(this.owner, 'recent', row.session.item_id);
          return;
        }
        recent.position = result.progress.position;
        recent.pending = false;
      } else if (row.unsent === 0) recent.pending = false;
      this.db.write(this.owner, 'recent', row.session.item_id, recent, recent.at);
    });
  }
}

export class SyncEngine {
  readonly journal: Journal;
  private client: Client;
  private limit: number;
  private running?: Promise<void>;
  private requested: boolean = false;
  private retryAt: number = 0;
  private stopped: boolean = false;
  private completions: Promise<void> = Promise.resolve();
  onCompleted?: (state: Completion) => void;
  lastSuccess: number = 0;
  message: string = '';
  onChange?: () => void;
  online: () => boolean = () => true;

  constructor(client: Client, journal: Journal, batchLimit: number) {
    if (journal.owner !== client.owner) throw new Error('同步账号不匹配');
    this.client = client;
    this.journal = journal;
    this.limit = batchLimit;
  }

  stop(): void {
    this.stopped = true;
  }

  busy(): boolean {
    return this.running !== undefined;
  }

  // Opening a second session before the preceding checkpoint is accepted creates a stale
  // base revision on the same device. Bound the wait so an unavailable site cannot hang playback.
  async beforeOpen(item: string, signal?: Cancellation): Promise<Resume | undefined> {
    signal?.check();
    const previous = this.journal.recent(item);
    if (!previous?.pending || !this.online()) return previous;
    let timer = -1;
    const timeout = new Promise<void>(resolve => { timer = setTimeout(resolve, 4000); });
    try {
      const settled = Promise.race([this.flush().catch(() => {}), timeout]);
      await (signal ? signal.watch(settled) : settled);
    } finally {
      clearTimeout(timer);
    }
    signal?.check();
    return this.journal.recent(item);
  }

  async flush(): Promise<void> {
    if (!this.online()) {
      this.message = "网络未连接，记录保留在本机";
      this.onChange?.();
      return;
    }
    if (this.stopped || Date.now() < this.retryAt) return;
    if (this.running) {
      this.requested = true;
      return this.running;
    }
    this.running = this.drain();
    this.onChange?.();
    try {
      await this.running;
    } finally {
      this.running = undefined;
      this.onChange?.();
    }
  }

  private async drain(): Promise<void> {
    do {
      this.requested = false;
      this.message = '';
      for (const row of this.journal.working()) {
        if (this.stopped) return;
        if (!row.unsent && !row.needsClose && !row.conflict && !row.frozen) continue;
        const id = row.session.branch_id;
        try {
          if (row.needsClose) {
            try {
              await this.client.json<Session>('POST', 'playback/sessions/' + safeId(row.session.session_id) + '/close');
            } catch (e) {
              if (!(e instanceof ApiError && [404, 410].includes(e.status))) throw e;
            }
            this.journal.closed(id);
          }
          if (row.frozen) {
            this.message = row.frozen;
            continue;
          }
          if (row.conflict) {
            const conflict = await this.client.get<Conflict>('sync/conflicts/' + safeId(row.conflict));
            if (conflict.branch_id !== id || conflict.conflict_id !== row.conflict) throw new Error('进度冲突不匹配');
            if (conflict.resolution) this.journal.resolved(id, conflict.resolution);
            else if (row.choice) await this.submitChoice(conflict, row.choice);
            else continue;
          }
          let recovery = !!row.pending;
          for (let i = 0; i < 40 && !this.stopped; ++i) {
            const raw = this.journal.prepare(id, this.limit);
            if (!raw) break;
            const batch = parse<Batch>(raw);
            let receipt: Receipt | undefined;
            if (recovery) {
              try {
                receipt = await this.client.get<Receipt>('sync/batches/' + safeId(batch.batch_id));
              } catch (e) {
                if (!(e instanceof ApiError && e.status === 404)) throw e;
                // A missing receipt can mean loss of access. Verify readability before replay.
                const book = await this.client.get<Book>('items/' + safeId(row.session.item_id));
                if (book.item_id !== row.session.item_id) throw new Error('暂时无法核对原书目');
                if (Date.parse(row.session.sync_deadline_at) <= Date.now()) throw new ApiError(410, 'SYNC_WINDOW_EXPIRED');
              }
            }
            if (this.stopped) return;
            if (!receipt) receipt = await this.client.json<Receipt>('POST', 'sync/batches', raw);
            this.journal.accept(raw, receipt);
            recovery = false;
            if (receipt.outcome === 'conflict_pending') break;
            if (i === 39) this.requested = true;
          }
        } catch (e) {
          this.message = explain(e as Error);
          if (e instanceof ApiError) {
            if (e.code === 'SYNC_WINDOW_EXPIRED' || e.code === 'SYNC_RECEIPT_EXPIRED') {
              this.journal.freeze(id, this.message);
            }
            if (e.status === 429 || e.status === 503 || e.status === 401) {
              this.retryAt = Date.now() + clamp(e.retryAfter || 1, 1, 86400) * 1000;
              return;
            }
          }
          if (e instanceof NetworkError) return;
        }
      }
      if (!this.stopped && this.journal.finishes().length) {
        try {
          await this.changeCompletion(() => this.uploadFinishes());
        } catch (e) {
          this.message = explain(e as Error);
          if (e instanceof ApiError && (e.status === 429 || e.status === 503)) {
            this.retryAt = Date.now() + clamp(e.retryAfter || 1, 1, 86400) * 1000;
          }
          return;
        }
      }
      if (!this.message) this.lastSuccess = Date.now();
    } while (this.requested && !this.stopped);
  }

  // Manual choices and automatic finishes share one lane per signed-in identity.
  // A slow release or a lost reply must never undo a later, explicit choice.
  private changeCompletion(action: () => Promise<void>): Promise<void> {
    const task = this.completions.then(async () => {
      if (!this.stopped) await action();
    });
    this.completions = task.catch(() => {});
    return task;
  }

  private async completion(item: string, completed?: boolean, revision?: number, key?: string): Promise<Completion> {
    const path = 'items/' + safeId(item) + '/completion';
    const result = completed === undefined ? await this.client.get<Completion>(path) :
      await this.client.json<Completion>('PUT', path, JSON.stringify({ completed, expected_revision: revision }), key);
    if (result.item_id !== item || !Number.isSafeInteger(result.revision) || result.revision < 0 ||
      typeof result.completed !== 'boolean' || (completed !== undefined && result.completed !== completed)) {
      throw new Error('站点返回的听完标记不匹配');
    }
    return result;
  }

  complete(item: string, finished: boolean, key: string, expected?: number): Promise<void> {
    return this.changeCompletion(async () => {
      const pending = this.journal.finish(item);
      let state = await this.completion(item);
      if (this.stopped) return;
      if (state.completed !== finished) {
        if (expected !== undefined && expected !== state.revision) throw new ApiError(409, 'REVISION_MISMATCH');
        state = await this.completion(item, finished, state.revision, key);
      }
      if (this.stopped) return;
      if (pending) this.discardFinish(pending);
      this.onCompleted?.(state);
    });
  }

  discardFinish(row: PendingFinish): void {
    this.journal.clearFinish(row);
    this.onChange?.();
  }

  private current(row: PendingFinish): boolean {
    if (this.stopped || this.journal.finish(row.item)?.key !== row.key) return false;
    const last = this.journal.recent(row.item);
    const branch = this.journal.branch(row.branch);
    if (!last || last.branch !== row.branch || !samePoint(last.position, row.end) || branch?.mode !== 'progress') {
      this.journal.clearFinish(row);
      return false;
    }
    return !last.pending && !this.journal.working().some(b => b.session.item_id === row.item &&
      !!(b.conflict || b.frozen || b.unsent || b.pending));
  }

  private async uploadFinishes(): Promise<void> {
    for (const row of this.journal.finishes()) {
      if (row.issue || !this.current(row)) continue;
      try {
        const remote = await this.client.get<Progress>('items/' + safeId(row.item) + '/progress');
        if (!this.current(row)) continue;
        if (remote.item_id && remote.item_id !== row.item) throw new Error('站点返回的书目不匹配');
        if (!remote.position || !samePoint(remote.position, row.end)) {
          this.journal.clearFinish(row);
          continue;
        }
        let state = await this.completion(row.item);
        if (!this.current(row)) continue;
        if (!state.completed) {
          if (row.revision === undefined) {
            row.revision = state.revision;
            this.journal.saveFinish(row);
          }
          if (row.revision !== state.revision) throw new ApiError(409, 'REVISION_MISMATCH');
          state = await this.completion(row.item, true, row.revision, row.key);
          if (this.stopped) return;
        }
        this.journal.clearFinish(row);
        this.onCompleted?.(state);
      } catch (e) {
        if (!(e instanceof ApiError) || e.status >= 500 || [401, 408, 429].includes(e.status)) throw e;
        if (this.stopped || this.journal.finish(row.item)?.key !== row.key) continue;
        row.issue = e.status === 409 ? '站点标记已更改，已保留站点的选择' : explain(e);
        this.journal.saveFinish(row);
      }
    }
  }

  private async submitChoice(conflict: Conflict, choice: PendingChoice): Promise<void> {
    try {
      const result = await this.client.json<Resolution>('POST',
        'sync/conflicts/' + safeId(conflict.conflict_id) + '/resolve', choice.body, choice.key);
      if (this.stopped) return;
      if (result.choice !== parse<Resolution>(choice.body).choice ||
        (result.conflict_id && result.conflict_id !== conflict.conflict_id)) throw new Error('进度选择回执不匹配');
      this.journal.resolved(conflict.branch_id, result);
    } catch (e) {
      if (e instanceof ApiError && [400, 403, 404, 409, 410, 422].includes(e.status)) {
        this.journal.clearChoice(conflict.branch_id, choice.key);
      }
      throw e;
    }
  }

  async resolve(conflict: Conflict, choice: string, position?: Point): Promise<void> {
    if (this.running) await this.running;
    if (this.stopped) return;
    await this.submitChoice(conflict, this.journal.choose(conflict, choice, position));
    await this.flush();
  }
}

// The player's media clock and the listener's wall time are different at non-unit speeds.
export class Recorder {
  private journal: Journal;
  private timeline: BookClock;
  private book: Book;
  private id: string;
  private last: number;
  private since?: number;
  private used = false;

  constructor(journal: Journal, book: Book, timeline: BookClock, session: Session) {
    this.journal = journal;
    this.timeline = timeline;
    this.book = book;
    this.id = session.branch_id;
    this.last = session.start_position.book_ms;
  }

  start(ms: number, now: number): void {
    if (this.since !== undefined) return;
    this.journal.record(this.book, this.id, [{ action: 'play', position: this.timeline.point(ms) }]);
    this.used = true;
    this.last = ms;
    this.since = now;
  }

  tick(ms: number, now: number): void {
    if (this.since !== undefined && now - this.since >= 10000) this.cut(ms, now);
  }

  cut(ms: number, now: number, action?: string): void {
    if (!this.used) return;
    const events: EventPoint[] = [];
    const elapsed = this.since === undefined ? 0 : Math.max(0, Math.floor(now - this.since));
    const delta = ms - this.last;
    if (elapsed > 0 && delta > 0) {
      const parts = Math.min(delta, Math.ceil(elapsed / 120000));
      let previous = 0;
      for (let i = 1; i <= parts; i++) {
        const end = this.timeline.point(this.last + Math.floor(delta * i / parts));
        const t = Math.floor(elapsed * i / parts);
        events.push({ action: 'listen', position: end, listened_ms: clamp(t - previous, 1, 120000) });
        previous = t;
      }
    }
    if (action) events.push({ action, position: this.timeline.point(ms) });
    this.journal.record(this.book, this.id, events);
    if (events.length) this.last = ms;
    if (action === 'pause' || action === 'stop') this.since = undefined;
    else if (this.since !== undefined) this.since = now;
  }

  seek(to: number, now: number): void {
    this.journal.record(this.book, this.id, [{ action: 'seek', position: this.timeline.point(to) }]);
    this.used = true;
    this.last = to;
    if (this.since !== undefined) this.since = now;
  }
}

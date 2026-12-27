import { Cancellation } from './Cancel';
import { ApiError, Client, safeId } from './Site';
import { Services, Store } from './Store';

export interface SkipSettings {
  item_id: string;
  revision: number;
  intro_seconds: number;
  outro_seconds: number;
}

export type SkipResult = 'saved' | 'pending' | 'local' | 'conflict';

interface Pending {
  value: SkipSettings;
  key: string;
  body: string;
  sent: boolean;
}

export function validSkip(value: SkipSettings, item: string): boolean {
  return value?.item_id === item && Number.isSafeInteger(value.revision) && value.revision >= 0 &&
    [value.intro_seconds, value.outro_seconds].every(seconds =>
      Number.isInteger(seconds) && seconds >= 0 && seconds <= 180);
}

function same(a: SkipSettings, b: SkipSettings): boolean {
  return a.intro_seconds === b.intro_seconds && a.outro_seconds === b.outro_seconds;
}

function path(item: string): string {
  return 'items/' + safeId(item) + '/skip-settings';
}

// The reader sees their latest choice immediately. Keep the exact body of
// any unacknowledged request separately so an ambiguous write can be retried.
export class SkipStore {
  private client: Client;
  private db: Store;
  private system: Services;
  private owner: string;
  private work = new Map<string, Promise<SkipResult>>();
  private closed = false;
  online: () => boolean = () => true;
  onChange?: (value: SkipSettings) => void;
  onConflict?: (item: string) => void;

  constructor(client: Client, db: Store, system: Services) {
    this.client = client;
    this.db = db;
    this.system = system;
    this.owner = client.owner;
  }

  value(item: string): SkipSettings | undefined {
    const row = this.db.read<SkipSettings>(this.owner, 'skip', item);
    return row && validSkip(row, item) ? row : undefined;
  }

  private draft(item: string): Pending | undefined {
    return this.db.read<Pending>(this.owner, 'skipPending', item);
  }

  pending(item: string): boolean { return !!this.draft(item); }
  count(): number { return this.db.list<Pending>(this.owner, 'skipPending').length; }

  async refresh(item: string, signal?: Cancellation): Promise<SkipSettings | undefined> {
    const before = this.value(item);
    if (this.closed || !this.online() || this.pending(item)) return before;
    const next = await this.client.get<SkipSettings>(path(item), signal);
    if (this.closed) return undefined;
    if (!validSkip(next, item)) throw new Error('站点返回的专辑设置不匹配');
    const current = this.value(item);
    if (this.pending(item) || current?.revision !== before?.revision ||
      (before && current && !same(before, current)) || next.revision < (current?.revision ?? 0)) return current;
    if (!current || current.revision !== next.revision || !same(current, next)) {
      this.db.write(this.owner, 'skip', item, next);
      this.onChange?.(next);
    }
    return next;
  }

  private queue(value: SkipSettings): void {
    const body = JSON.stringify({ expected_revision: value.revision, intro_seconds: value.intro_seconds,
      outro_seconds: value.outro_seconds });
    const draft: Pending = { value, key: this.system.id(), body, sent: false };
    this.db.write(this.owner, 'skipPending', value.item_id, draft);
  }

  async save(value: SkipSettings): Promise<SkipResult> {
    const item = safeId(value.item_id);
    if (this.closed || !validSkip(value, item)) throw new Error('请将片头片尾分别设为 0 至 180 秒');
    if ((this.value(item)?.revision ?? 0) !== value.revision) return 'conflict';
    this.db.transaction(() => {
      this.db.write(this.owner, 'skip', item, value);
      if (!this.draft(item)?.sent) this.queue(value);
    });
    this.onChange?.(value);
    return this.online() ? this.upload(item) : 'pending';
  }

  private upload(item: string): Promise<SkipResult> {
    const running = this.work.get(item);
    if (running) return running;
    const task = this.drain(item).finally(() => this.work.delete(item));
    this.work.set(item, task);
    return task;
  }

  private async drain(item: string): Promise<SkipResult> {
    while (!this.closed && this.online()) {
      const draft = this.draft(item);
      if (!draft) return 'saved';
      if (!draft.sent) this.db.write(this.owner, 'skipPending', item, { ...draft, sent: true });
      let outcome: SkipResult = 'saved';
      let result: SkipSettings;
      try {
        result = await this.client.json<SkipSettings>('PUT', path(item), draft.body, draft.key);
        if (!validSkip(result, item) || !same(draft.value, result) ||
          result.revision !== draft.value.revision + 1) return 'pending';
      } catch (e) {
        if (this.closed || !(e instanceof ApiError)) return 'pending';
        if (e.code === 'REVISION_MISMATCH') {
          try {
            result = await this.client.get<SkipSettings>(path(item));
          } catch { return 'pending'; }
          if (!validSkip(result, item) || result.revision <= draft.value.revision) return 'pending';
          outcome = 'conflict';
        } else if ([400, 403, 404, 405, 410, 422, 501].includes(e.status)) {
          outcome = 'local';
          result = this.value(item) ?? draft.value;
        } else return 'pending';
      }
      if (this.closed || this.draft(item)?.key !== draft.key) return 'pending';
      const latest = this.value(item) ?? draft.value;
      const follow = outcome === 'saved' && !same(latest, draft.value);
      const applied = follow ? { ...latest, revision: result.revision } : result;
      this.db.transaction(() => {
        this.db.write(this.owner, 'skip', item, applied);
        if (follow) this.queue(applied);
        else this.db.remove(this.owner, 'skipPending', item);
      });
      this.onChange?.(applied);
      if (!follow) return outcome;
    }
    return 'pending';
  }

  async flush(): Promise<void> {
    if (this.closed || !this.online()) return;
    for (const row of this.db.list<Pending>(this.owner, 'skipPending')) {
      if (this.closed || !this.online()) return;
      const item = row.value.item_id;
      if (this.draft(item)?.key !== row.key) continue;
      const result = await this.upload(item);
      if (!this.closed && result === 'conflict') this.onConflict?.(item);
    }
  }

  close(): void {
    this.closed = true;
    this.onChange = undefined;
    this.onConflict = undefined;
  }
}

import { Cancellation } from './Cancel';
import { Download, Downloads, humanBytes, validCopy } from './Downloads';
import { explain } from './Site';

export interface BatchState {
  checking: boolean;
  total: number;
  done: number;
  stopping: boolean;
  result: string;
  issues: string[];
}

export function due(row: Download, now: number): boolean {
  return row.status === 'ready' && (!validCopy(row, now) || row.expires - now <= 3 * 86400000);
}

export function candidates(list: Download[], checking: boolean, playing?: string): Download[] {
  const keep = list.filter(row => checking ? row.status === 'ready' :
    row.item.item_id !== playing && !['running', 'queued', 'removing'].includes(row.status));
  return keep.sort((a, b) => checking ? a.expires - b.expires : b.bytes - a.bytes);
}

// Only one batch belongs to a signed-in account. Closing the sheet keeps work
// alive, while switching profiles cancels the outstanding review.
export class CopyBatch {
  private files: Downloads;
  private playing: () => string | undefined;
  private current?: BatchState;
  private request?: Cancellation;
  private closed = false;
  private limit: number;
  onChange?: (next?: BatchState) => void;

  constructor(files: Downloads, playing: () => string | undefined, limit: number = 12000) {
    this.files = files;
    this.playing = playing;
    this.limit = limit;
  }

  private report(): void {
    if (!this.closed) this.onChange?.(this.current ? { ...this.current } : undefined);
  }

  stop(): void {
    if (this.current) this.current.stopping = true;
    this.report();
  }

  close(): void {
    this.closed = true;
    this.request?.cancel();
    this.onChange = undefined;
  }

  reset(): void {
    if (!this.current?.result) return;
    this.current = undefined;
    this.report();
  }

  private async review(item: string): Promise<void> {
    if (this.files.network() === 'offline') throw new Error('请联网后复核');
    const signal = new Cancellation();
    this.request = signal;
    const timer = setTimeout(() => signal.cancel(), this.limit);
    try {
      const next = await signal.watch(this.files.review(item, signal));
      if (!validCopy(next)) throw new Error('当前许可不可用');
    } catch (e) {
      if (signal.stopped) throw new Error('复核超时，原许可未延长');
      throw e;
    } finally {
      clearTimeout(timer);
      this.request = undefined;
    }
  }

  async run(checking: boolean, rows: Download[]): Promise<void> {
    if (this.closed || this.current || !rows.length) return;
    const batch: BatchState = { checking, total: rows.length, done: 0, stopping: false, result: '', issues: [] };
    this.current = batch;
    this.report();
    let count = 0;
    let bytes = 0;
    const failures: string[] = [];
    for (const selected of rows) {
      if (this.closed || batch.stopping) break;
      const item = selected.item.item_id;
      try {
        const current = this.files.find(item);
        if (!current || current.version !== selected.version || current.updated !== selected.updated ||
          current.status !== selected.status || current.bytes !== selected.bytes) {
          throw new Error('下载记录已变化，已跳过');
        }
        if (checking) {
          if (current.status !== 'ready') throw new Error('下载尚未完成');
          await this.review(item);
        } else {
          if (['running', 'queued', 'removing'].includes(current.status)) throw new Error('任务进行中，已跳过');
          if (this.playing() === item) throw new Error('正在收听，已跳过');
          await this.files.remove(item);
          bytes += current.bytes;
        }
        count++;
      } catch (e) {
        failures.push(selected.item.title + ' · ' + explain(e as Error));
      }
      batch.done++;
      this.report();
    }
    const skipped = batch.total - batch.done;
    batch.issues = failures;
    batch.result = (checking ? count + ' 本许可可用' : '已移除 ' + count + ' 本，约 ' + humanBytes(bytes)) +
      (skipped ? '，' + skipped + ' 本未处理' : '') + (failures.length ? '，' + failures.length + ' 本需处理' : '');
    this.report();
  }
}

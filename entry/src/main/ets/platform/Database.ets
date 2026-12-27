import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Services, Store } from '../core/Store';
import { digest, randomId } from './Network';
import { Branch, Resume } from '../core/Sync';
import { dirty, Note } from '../core/Notes';

export class NativeServices implements Services {
  id(): string {
    return randomId();
  }

  hash(text: string): string {
    return digest(text);
  }

  wait(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, ms);
    });
  }
}

export class Database implements Store {
  private db: relationalStore.RdbStore;

  private constructor(db: relationalStore.RdbStore) {
    this.db = db;
  }

  close(): Promise<void> {
    return this.db.close();
  }

  static async open(context: common.UIAbilityContext): Promise<Database> {
    const store = await relationalStore.getRdbStore(context, {
      name: 'reader.db', securityLevel: relationalStore.SecurityLevel.S3, encrypt: true
    });
    const result = new Database(store);
    if (store.version < 2) result.upgrade(store.version);
    return result;
  }

  private upgrade(version: number): void {
    this.transaction(() => {
      if (!version) {
        this.db.executeSync('CREATE TABLE IF NOT EXISTS records (' +
          'owner TEXT NOT NULL, box TEXT NOT NULL, name TEXT NOT NULL, value TEXT NOT NULL, ' +
          "priority INTEGER NOT NULL DEFAULT 0, bucket TEXT NOT NULL DEFAULT '', PRIMARY KEY (owner,box,name))");
      } else {
        this.db.executeSync('ALTER TABLE records ADD COLUMN priority INTEGER NOT NULL DEFAULT 0');
        this.db.executeSync("ALTER TABLE records ADD COLUMN bucket TEXT NOT NULL DEFAULT ''");
        this.upgradeRows();
      }
      this.db.executeSync('CREATE INDEX IF NOT EXISTS ranked_records ON records(owner,box,priority DESC,name)');
      this.db.executeSync("CREATE INDEX IF NOT EXISTS grouped_records ON records(owner,box,bucket,name) WHERE box='notes'");
      this.db.version = 2;
    });
  }

  // Preserve offline queues and notes from development builds. No full archive is kept in memory.
  private upgradeRows(): void {
    let cursor = 0;
    while (true) {
      const rows = this.db.querySqlSync("SELECT rowid,box,value FROM records WHERE rowid>? AND box IN " +
        "('notes','recent','branches','receipts') ORDER BY rowid LIMIT 64", [cursor]);
      let fetched = false;
      try {
        while (rows.goToNextRow()) {
          fetched = true;
          cursor = rows.getLong(0);
          const box = rows.getString(1);
          const data = rows.getString(2);
          let priority = cursor;
          let group = '';
          if (box === 'branches') {
            const b = JSON.parse(data) as Branch;
            priority = b.unsent || b.frozen || b.conflict || b.pending || b.needsClose ? Math.max(1, b.touched ?? 0) : 0;
          } else if (box === 'notes') {
            const n = JSON.parse(data) as Note;
            priority = dirty(n) ? Math.max(1, n.updated) : 0;
            group = n.item.item_id;
          } else if (box === 'recent') priority = (JSON.parse(data) as Resume).at;
          this.db.executeSync('UPDATE records SET priority=?,bucket=? WHERE rowid=?', [priority, group, cursor]);
        }
      } finally {
        rows.close();
      }
      if (!fetched) return;
    }
  }

  read<T>(owner: string, box: string, key: string): T | undefined {
    const rows = this.db.querySqlSync('SELECT value FROM records WHERE owner=? AND box=? AND name=?',
      [owner, box, key]);
    try {
      return rows.goToFirstRow() ? JSON.parse(rows.getString(0)) as T : undefined;
    } finally {
      rows.close();
    }
  }

  list<T>(owner: string, box: string, limit: number = -1, group?: string): T[] {
    if (group !== undefined) {
      return this.values<T>('SELECT value FROM records WHERE owner=? AND box=? AND bucket=? ORDER BY name LIMIT ?',
        [owner, box, group, limit]);
    }
    return this.values<T>('SELECT value FROM records WHERE owner=? AND box=? ORDER BY name LIMIT ?', [owner, box, limit]);
  }

  ranked<T>(owner: string, box: string, minimum: number, limit: number = -1, offset: number = 0): T[] {
    return this.values<T>('SELECT value FROM records WHERE owner=? AND box=? AND priority>=? ' +
      'ORDER BY priority DESC,name LIMIT ? OFFSET ?', [owner, box, minimum, limit, offset]);
  }

  private values<T>(sql: string, args: relationalStore.ValueType[]): T[] {
    const rows = this.db.querySqlSync(sql, args);
    const values: T[] = [];
    try {
      while (rows.goToNextRow()) values.push(JSON.parse(rows.getString(0)) as T);
    } finally {
      rows.close();
    }
    return values;
  }

  write<T>(owner: string, box: string, key: string, value: T, priority: number = 0, group: string = ''): void {
    this.db.executeSync('INSERT OR REPLACE INTO records (owner,box,name,value,priority,bucket) VALUES (?,?,?,?,?,?)',
      [owner, box, key, JSON.stringify(value), priority, group]);
  }

  remove(owner: string, box: string, key: string): void {
    this.db.executeSync('DELETE FROM records WHERE owner=? AND box=? AND name=?', [owner, box, key]);
  }

  removeBox(owner: string, box: string): void {
    this.db.executeSync('DELETE FROM records WHERE owner=? AND box=?', [owner, box]);
  }

  transaction(action: () => void): void {
    this.db.beginTransaction();
    try {
      action();
      this.db.commit();
    } catch (e) {
      this.db.rollBack();
      throw e as Error;
    }
  }
}

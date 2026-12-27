import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Services, Store } from '../core/Store';
import { digest, randomId } from './Network';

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

  static async open(context: common.UIAbilityContext): Promise<Database> {
    const store = await relationalStore.getRdbStore(context, {
      name: 'reader.db', securityLevel: relationalStore.SecurityLevel.S3, encrypt: true
    });
    if (store.version === 0) {
      await store.executeSql('CREATE TABLE IF NOT EXISTS records (' +
        'owner TEXT NOT NULL, box TEXT NOT NULL, name TEXT NOT NULL, value TEXT NOT NULL, ' +
        'PRIMARY KEY (owner,box,name))');
      store.version = 1;
    }
    return new Database(store);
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

  list<T>(owner: string, box: string, limit: number = -1): T[] {
    const rows = this.db.querySqlSync('SELECT value FROM records WHERE owner=? AND box=? ORDER BY name LIMIT ?',
      [owner, box, limit]);
    const values: T[] = [];
    try {
      while (rows.goToNextRow()) values.push(JSON.parse(rows.getString(0)) as T);
    } finally {
      rows.close();
    }
    return values;
  }

  write<T>(owner: string, box: string, key: string, value: T): void {
    this.db.executeSync('INSERT OR REPLACE INTO records (owner,box,name,value) VALUES (?,?,?,?)',
      [owner, box, key, JSON.stringify(value)]);
  }

  remove(owner: string, box: string, key: string): void {
    this.db.executeSync('DELETE FROM records WHERE owner=? AND box=? AND name=?', [owner, box, key]);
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

import { Store } from './Store';

export interface SavedCover {
  key: string;
  tag: string;
  bytes: number;
}

const INDEX = 'coverIndex';
const DATA = 'coverBytes';
const MAX_BYTES = 16 * 1024 * 1024;
const MAX_FILES = 256;

export function usableTag(tag?: string): boolean {
  return !!tag && /^(?:W\/)?"[\x21\x23-\x7e]{1,180}"$/.test(tag);
}

// Persist only bounded station cover thumbnails, separate from offline
// licenses and playback data. Every disk hit requires an authorized 304.
export class CoverCache {
  private db: Store;
  private owner: string;
  private index = new Map<string, SavedCover>();
  private bytes = 0;

  constructor(db: Store, owner: string) {
    this.db = db;
    this.owner = owner;
    try {
      const recent = db.ranked<SavedCover>(owner, INDEX, 0).reverse();
      for (const row of recent) {
        if (!row.key || !usableTag(row.tag) || row.bytes <= 0) continue;
        this.index.set(row.key, row);
        this.bytes += row.bytes;
      }
    } catch {}
  }

  get size(): number { return this.bytes; }

  tag(key: string): string | undefined {
    return this.index.get(key)?.tag;
  }

  read(key: string, tag: string): string | undefined {
    const entry = this.index.get(key);
    if (!entry || entry.tag !== tag) return undefined;
    try {
      const data = this.db.read<string>(this.owner, DATA, key);
      if (data && data.length === Math.ceil(entry.bytes / 3) * 4) {
        this.index.delete(key);
        this.index.set(key, entry);
        this.db.write(this.owner, INDEX, key, entry, Date.now());
        return data;
      }
      this.remove(key);
    } catch {}
    return undefined;
  }

  remove(key: string): void {
    const old = this.index.get(key);
    if (!old) return;
    try {
      this.db.transaction(() => {
        this.db.remove(this.owner, INDEX, key);
        this.db.remove(this.owner, DATA, key);
      });
      this.bytes -= old.bytes;
      this.index.delete(key);
    } catch {}
  }

  put(key: string, tag: string, bytes: number, encoded: string): void {
    if (!usableTag(tag) || !Number.isSafeInteger(bytes) || bytes > 524288 || bytes <= 0 ||
      !/^\/api\/v1\/media\/[\w-]{1,128}\/covers\/[\w-]{1,128}\/(240|480)$/.test(key) ||
      encoded.length !== Math.ceil(bytes / 3) * 4) return;
    const row: SavedCover = { key, tag, bytes };
    const evict: SavedCover[] = [];
    let total = this.bytes + bytes - (this.index.get(key)?.bytes ?? 0);
    let count = this.index.size + (this.index.has(key) ? 0 : 1);
    for (const old of Array.from(this.index.values())) {
      if (count <= MAX_FILES && total <= MAX_BYTES) break;
      if (old.key === key) continue;
      evict.push(old);
      total -= old.bytes;
      count--;
    }
    try {
      this.db.transaction(() => {
        this.db.write(this.owner, DATA, key, encoded);
        this.db.write(this.owner, INDEX, key, row, Date.now());
        for (const old of evict) {
          this.db.remove(this.owner, DATA, old.key);
          this.db.remove(this.owner, INDEX, old.key);
        }
      });
      this.bytes = total;
      for (const old of evict) this.index.delete(old.key);
      this.index.delete(key);
      this.index.set(key, row);
    } catch {}
  }

  clear(): void {
    clearCovers(this.db, this.owner);
    this.index.clear();
    this.bytes = 0;
  }
}

export function clearCovers(db: Store, owner: string): void {
  db.transaction(() => {
    db.removeBox(owner, INDEX);
    db.removeBox(owner, DATA);
  });
}

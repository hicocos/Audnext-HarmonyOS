/** All operations within a transaction run synchronously, never across a network await. */
export interface Store {
  read<T>(owner: string, box: string, key: string): T | undefined;
  list<T>(owner: string, box: string, limit?: number, group?: string): T[];
  ranked<T>(owner: string, box: string, minimum: number, limit?: number, offset?: number): T[];
  write<T>(owner: string, box: string, key: string, value: T, priority?: number, group?: string): void;
  remove(owner: string, box: string, key: string): void;
  removeBox(owner: string, box: string): void;
  transaction(action: () => void): void;
  close?(): Promise<void>;
}

export interface Services {
  id(): string;
  hash(text: string): string;
  wait(ms: number): Promise<void>;
}

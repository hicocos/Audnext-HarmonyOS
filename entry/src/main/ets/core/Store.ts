/** All operations within a transaction run synchronously, never across a network await. */
export interface Store {
  read<T>(owner: string, box: string, key: string): T | undefined;
  list<T>(owner: string, box: string, limit?: number): T[];
  write<T>(owner: string, box: string, key: string, value: T): void;
  remove(owner: string, box: string, key: string): void;
  transaction(action: () => void): void;
}

export interface Services {
  id(): string;
  hash(text: string): string;
  wait(ms: number): Promise<void>;
}

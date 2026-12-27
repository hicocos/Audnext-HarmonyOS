// Shared by ArkTS and host tests. A listener can abort a native request. watch() also releases
// callers blocked on a provider that cannot interrupt an in-flight operation.
export class Cancelled extends Error {
  constructor() { super('已取消当前操作'); }
}

export class Cancellation {
  private listeners = new Set<() => void>();
  private cancelled = false;

  get stopped(): boolean { return this.cancelled; }

  check(): void {
    if (this.cancelled) throw new Cancelled();
  }

  cancel(): void {
    if (this.cancelled) return;
    this.cancelled = true;
    for (const listener of Array.from(this.listeners)) {
      try { listener(); } catch {}
    }
    this.listeners.clear();
  }

  listen(fn: () => void): () => void {
    if (this.cancelled) fn();
    else this.listeners.add(fn);
    return () => { this.listeners.delete(fn); };
  }

  watch<T>(task: Promise<T>): Promise<T> {
    return new Promise<T>((resolve, reject) => {
      const remove = this.listen(() => reject(new Cancelled()));
      task.then(value => {
        remove();
        resolve(value);
      }, error => {
        remove();
        reject(error);
      });
    });
  }
}

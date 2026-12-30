import { Cancellation } from './Cancel';
import { Client } from './Site';

// One per connection. The existing player pulse is also available with the
// screen off. Neither the progress journal nor the download queue owns this.
export class Presence {
  private client: Client;
  private last: string = '';
  private sentAt: number = 0;
  private pending?: Cancellation;

  constructor(client: Client) {
    this.client = client;
  }

  update(online: boolean, visible: boolean, playing: boolean, now: number = Date.now()): void {
    if (!online) {
      this.pending?.cancel();
      this.last = '';
      return;
    }
    const state = playing ? (visible ? 'playing' : 'background_playing') : (visible ? 'foreground' : 'idle');
    if (!this.last && state === 'idle') return;
    if (this.last === state && (state === 'idle' ||
      (now >= this.sentAt && now - this.sentAt < (playing ? 30000 : 60000)))) return;
    this.last = state;
    this.sentAt = now;
    this.send(state, 6000).catch(() => {});
  }

  private async send(state: string, deadline: number): Promise<void> {
    this.pending?.cancel();
    const signal = new Cancellation();
    this.pending = signal;
    const timer = setTimeout(() => signal.cancel(), deadline);
    try {
      await this.client.json<object>('PUT', 'me/presence?client=harmonyos&state=' + state,
        undefined, undefined, signal);
    } finally {
      clearTimeout(timer);
      if (this.pending === signal) this.pending = undefined;
    }
  }

  async close(keepLogin: boolean): Promise<void> {
    this.pending?.cancel();
    const clear = this.last !== '' && (this.last !== 'idle' || !!this.pending);
    this.last = '';
    if (keepLogin && clear) await this.send('idle', 1200).catch(() => {});
  }
}

import { unpackLevels } from '../core/SoundLight';
import engine from 'libaudnext.so';
import { OutputEvents } from '../core/Player';

export class NativeAudio {
  meter?: (levels: number[]) => void;
  private handle?: object;
  private events: OutputEvents;
  private timer = -1;
  private cancel?: () => void;
  private buffering = false;
  private playing = false;
  private stopped = false;
  private starvedAt = 0;
  private duck: (active: boolean) => void;
  private failed: () => void;

  constructor(events: OutputEvents, duck: (active: boolean) => void, failed: () => void) {
    this.events = events;
    this.duck = duck;
    this.failed = failed;
  }

  start(uri: string, fd: number, length: number, offset: number, preset: string, skip: boolean,
    speed: number, level: number): Promise<void> {
    this.handle = engine.open(uri, fd, length, offset);
    this.configure(preset, skip, speed, level);
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      const start = Date.now();
      this.cancel = () => reject(new Error('已取消音频处理'));
      this.timer = setInterval(() => {
        if (!this.handle) return;
        try {
          const state = engine.inspect(this.handle);
          if (state.status < 0 || Date.now() - start > 12000) throw new Error('无法开启音频处理');
          if (state.status === 0) return;
          clearInterval(this.timer);
          this.cancel = undefined;
          this.timer = setInterval(() => this.poll(), 100);
          resolve();
        } catch (e) {
          clearInterval(this.timer);
          this.cancel = undefined;
          reject(e as Error);
        }
      }, 45);
    });
  }

  configure(preset: string, skip: boolean, speed: number, level: number): void {
    if (this.handle && !engine.configure(this.handle, preset, skip, speed, level)) {
      throw new Error('当前设备无法应用音频设置');
    }
  }

  play(enabled: boolean): void {
    if (enabled === this.playing) return;
    if (!this.handle || !engine.play(this.handle, enabled)) throw new Error('系统音频输出暂不可用');
    this.playing = enabled;
    this.starvedAt = 0;
  }

  private poll(): void {
    if (!this.handle || this.stopped) return;
    try {
      const state = engine.inspect(this.handle, !!this.meter && this.playing);
      if (state.status < 0) throw new Error('原生解码中断');
      // The first six interrupt bits are OH_AudioInterrupt_Hint, bit 6 is device removal.
      if ((state.events & 64) !== 0) this.events.interrupt('disconnect');
      else if ((state.events & 8) !== 0) this.events.interrupt('stop');
      else {
        if ((state.events & 4) !== 0) this.events.interrupt('pause');
        if ((state.events & 2) !== 0) this.events.interrupt('resume');
      }
      if ((state.events & 16) !== 0) this.duck(true);
      if ((state.events & 32) !== 0) this.duck(false);
      if (!this.playing) return;
      if (this.buffering !== (state.status === 2)) {
        this.buffering = state.status === 2;
        this.events.buffering(this.buffering);
      }
      if (this.buffering) {
        if (!this.starvedAt) this.starvedAt = Date.now();
        if (Date.now() - this.starvedAt > 25000) throw new Error('音频缓冲超时');
        return;
      }
      this.starvedAt = 0;
      if (this.meter && state.older !== undefined && state.newer !== undefined) {
        this.meter(unpackLevels(state.older, state.newer));
      }
      this.events.time(state.position);
      if (state.status === 3) {
        this.stopped = true;
        this.events.completed();
      }
    } catch {
      this.stopped = true;
      this.failed();
    }
  }

  close(): void {
    clearInterval(this.timer);
    this.cancel?.();
    this.cancel = undefined;
    if (this.handle) engine.close(this.handle);
    this.handle = undefined;
    this.meter = undefined;
    this.stopped = true;
  }
}

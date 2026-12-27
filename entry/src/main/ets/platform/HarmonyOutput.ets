import { fileIo as fs } from '@kit.CoreFileKit';
import { AudioFiles } from './Storage';
import { audio } from '@kit.AudioKit';
import { media } from '@kit.MediaKit';
import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { MediaResource } from '../core/Models';
import { Client, NetworkError } from '../core/Site';
import { AudioOutput, DecodeError, OutputEvents } from '../core/Player';
import { Format } from '../core/Playback';
import { Loopback } from './Loopback';

export function rates(): number[] {
  const choices: number[] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2];
  if (deviceInfo.sdkApiVersion >= 13) choices.push(3);
  return choices;
}

function playbackSpeed(rate: number): media.PlaybackSpeed {
  switch (rate) {
    case 0.5: return media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
    case 0.75: return media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
    case 1.25: return media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
    case 1.5: return media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
    case 1.75: return media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
    case 2: return media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
    case 3:
      if (deviceInfo.sdkApiVersion >= 13) return media.PlaybackSpeed.SPEED_FORWARD_3_00_X;
      break;
  }
  return media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
}

export class HarmonyOutput implements AudioOutput {
  private current?: media.AVPlayer;
  private loop: Loopback;
  private store: AudioFiles;
  private file?: fs.File;
  private client: Client;
  private volume: number = 1;
  private timerGain: number = 1;
  private generation: number = 0;
  private effects: boolean = true;
  private ducked: boolean = false;
  private cancelLoad?: () => void;
  private cancelSeek?: () => void;

  constructor(client: Client, loop: Loopback, store: AudioFiles) {
    this.client = client;
    this.loop = loop;
    this.store = store;
  }

  now(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
  }

  formats(): Format[] {
    return [
      { container: 'mp3', codec: 'mp3' },
      { container: 'mp4', codec: 'aac' },
      { container: 'flac', codec: 'flac' },
      { container: 'wav', codec: 'pcm_s16le' }
    ];
  }

  async load(source: MediaResource, version: string, offset: number, speed: number, events: OutputEvents): Promise<void> {
    const release = this.release();
    const id = this.generation;
    const check = (): void => {
      if (this.generation !== id) throw new Error('已取消播放');
    };
    await release;
    check();
    const local = source.kind === 'offline';
    const url = local ? '' : await this.loop.open(source, version, this.client);
    check();
    if (local) {
      const file = await this.store.open(source.url);
      if (id !== this.generation) await fs.close(file).catch(() => {});
      check();
      this.file = file;
    }
    const av = await media.createAVPlayer();
    if (id !== this.generation) await av.release().catch(() => {});
    check();
    this.current = av;
    const valid = (): boolean => this.current === av && id === this.generation;
    av.on('timeUpdate', (ms: number) => {
      if (valid()) events.time(ms);
    });
    av.on('bufferingUpdate', (kind: media.BufferingInfoType, _value: number) => {
      if (!valid()) return;
      if (kind === media.BufferingInfoType.BUFFERING_START) events.buffering(true);
      if (kind === media.BufferingInfoType.BUFFERING_END) events.buffering(false);
    });
    av.on('audioInterrupt', (event: audio.InterruptEvent) => {
      if (!valid()) return;
      switch (event.hintType) {
        case audio.InterruptHint.INTERRUPT_HINT_PAUSE: events.interrupt('pause'); break;
        case audio.InterruptHint.INTERRUPT_HINT_STOP: events.interrupt('stop'); break;
        case audio.InterruptHint.INTERRUPT_HINT_RESUME: events.interrupt('resume'); break;
        case audio.InterruptHint.INTERRUPT_HINT_DUCK: this.ducked = true; this.applyVolume(); break;
        case audio.InterruptHint.INTERRUPT_HINT_UNDUCK: this.ducked = false; this.applyVolume(); break;
      }
    });
    av.on('audioOutputDeviceChangeWithInfo', (info: audio.AudioStreamDeviceChangeInfo) => {
      if (valid() && info.changeReason === audio.AudioStreamDeviceChangeReason.REASON_OLD_DEVICE_UNAVAILABLE) {
        events.interrupt('disconnect');
      }
    });
    await new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      let pending = true;
      const timer = setTimeout(() => {
        if (pending) failed(new NetworkError('音频加载超时，请检查连接后重试') as Error);
      }, 45000);
      const failed = (e: Error): void => {
        if (!valid()) return;
        if (pending) {
          pending = false;
          clearTimeout(timer);
          this.cancelLoad = undefined;
          reject(e);
        } else {
          events.error(e);
        }
      };
      this.cancelLoad = () => {
        pending = false;
        clearTimeout(timer);
        reject(new Error('已取消播放'));
      };
      av.on('error', (_err: BusinessError) => failed(this.loop.failure ?? new DecodeError()));
      av.on('stateChange', (state: media.AVPlayerState) => {
        if (!valid()) return;
        if (state === 'initialized') {
          try {
            av.audioRendererInfo = { usage: audio.StreamUsage.STREAM_USAGE_AUDIOBOOK, rendererFlags: 0 };
            av.audioInterruptMode = audio.InterruptMode.INDEPENDENT_MODE;
            av.prepare().catch(() => failed(this.loop.failure ?? new DecodeError()));
          } catch {
            failed(new DecodeError() as Error);
          }
        } else if (state === 'prepared' && pending) {
          pending = false;
          clearTimeout(timer);
          this.cancelLoad = undefined;
          resolve();
        } else if (state === 'completed') events.completed();
      });
      if (local && this.file) av.fdSrc = { fd: this.file.fd, offset: 0, length: source.length_bytes! };
      else av.url = url;
    });
    check();
    this.ducked = false;
    this.applySound();
    if (offset > 0) await this.seek(offset);
    check();
    if (speed !== 1) this.speed(speed);
  }

  async play(): Promise<void> {
    const av = this.current;
    if (!av) throw new Error('请重新打开音频');
    if (av.state !== 'playing') await av.play();
  }

  async pause(): Promise<void> {
    const av = this.current;
    if (av?.state === 'playing') await av.pause();
  }

  async seek(offset: number): Promise<void> {
    const av = this.current;
    if (!av) throw new Error('没有可定位的音轨');
    await new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      let pending = true;
      const timer = setTimeout(() => done(false), 15000);
      const done = (ok: boolean): void => {
        if (!pending) return;
        pending = false;
        clearTimeout(timer);
        this.cancelSeek = undefined;
        av.off('seekDone');
        if (ok) resolve();
        else reject(this.loop.failure ?? new Error('无法定位到该位置，请重新选择章节'));
      };
      this.cancelSeek = () => done(false);
      av.on('seekDone', (_ms: number) => done(true));
      try {
        av.seek(Math.floor(offset), media.SeekMode.SEEK_CLOSEST);
      } catch {
        done(false);
      }
    });
  }

  sound(volume: number, effects: boolean): void {
    this.volume = Math.max(0, Math.min(volume / 100, 1));
    this.effects = effects;
    this.applySound();
  }

  private applySound(): void {
    const av = this.current;
    if (av && (av.state === 'playing' || av.state === 'prepared' || av.state === 'paused')) {
      this.applyVolume();
      av.audioEffectMode = this.effects ? audio.AudioEffectMode.EFFECT_DEFAULT : audio.AudioEffectMode.EFFECT_NONE;
    }
  }

  gain(scale: number): void {
    this.timerGain = scale;
    this.applyVolume();
  }

  private applyVolume(): void {
    const av = this.current;
    if (av && (av.state === 'playing' || av.state === 'prepared' || av.state === 'paused')) {
      av.setVolume(this.volume * this.timerGain * (this.ducked ? 0.2 : 1));
    }
  }

  speed(rate: number): void {
    this.current?.setSpeed(playbackSpeed(rate));
  }

  buffered(): boolean {
    return this.loop.current?.complete() ?? false;
  }

  cancelPending(): void {
    this.generation++;
    this.cancelSeek?.();
    this.cancelLoad?.();
    this.cancelLoad = undefined;
  }

  async release(): Promise<void> {
    this.cancelPending();
    const av = this.current;
    const file = this.file;
    this.file = undefined;
    this.current = undefined;
    this.loop.stop();
    if (av) await av.release().catch(() => {});
    if (file) await fs.close(file).catch(() => {});
  }
}

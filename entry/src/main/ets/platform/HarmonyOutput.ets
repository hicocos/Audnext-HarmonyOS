import { fileIo as fs } from '@kit.CoreFileKit';
import { AudioFiles } from './Storage';
import { audio } from '@kit.AudioKit';
import { media } from '@kit.MediaKit';
import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { MediaResource } from '../core/Models';
import { Cancellation } from '../core/Cancel';
import { Client, NetworkError } from '../core/Site';
import { AudioOutput, DecodeError, OutputEvents, ProcessingError } from '../core/Player';
import { ORIGINAL } from '../core/AudioSettings';
import { NativeAudio } from './NativeAudio';
import { Format } from '../core/Playback';
import { Loopback } from './Loopback';

function rates(): number[] {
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
  private observer?: (levels: number[], volume: number, pcm: boolean) => void;
  private observed?: media.AVPlayer;
  private systemLevels?: (levels: number[]) => void;

  set onLevels(listener: ((levels: number[], volume: number, pcm: boolean) => void) | undefined) {
    this.observer = listener;
    this.observe();
  }

  private observe(): void {
    const av = this.current;
    if (this.pcm) {
      this.pcm.meter = this.observer ? (levels: number[]) => this.observer?.(levels, this.level(), true) : undefined;
    }
    if (deviceInfo.sdkApiVersion < 13) return;
    if (this.observed && (!this.observer || this.observed !== av)) {
      try { this.observed.off('amplitudeUpdate', this.systemLevels); } catch {}
      this.observed = undefined;
      this.systemLevels = undefined;
    }
    if (!this.observer || !av || av === this.observed) return;
    try {
      this.systemLevels = (levels: number[]) => {
        if (this.current === av && Array.isArray(levels) && levels.length) this.observer?.(levels, this.level(), false);
      };
      av.on('amplitudeUpdate', this.systemLevels);
      this.observed = av;
    } catch {
      // Optional renderer event. Keep the static equalizer on older devices.
      this.systemLevels = undefined;
    }
  }

  private loop: Loopback;
  private store: AudioFiles;
  private file?: fs.File;
  private client: Client;
  private volume: number = 1;
  private timerGain: number = 1;
  private generation: number = 0;
  private pcm?: NativeAudio;
  private preset = ORIGINAL;
  private skip = false;
  private basic = false;
  private skipOnce = false;
  private problem?: () => void;
  actualRate: number = 1;
  soundIssue: string = '';
  private effects: boolean = true;
  private ducked: boolean = false;
  private disconnected: boolean = false;
  private mix = false;
  private audible = false;
  private session?: audio.AudioSessionManager;
  private policy: Promise<void> = Promise.resolve();
  onNotice?: (text: string) => void;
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
    let url = local ? '' : await this.loop.open(source, version, this.client);
    check();
    if (local) {
      const file = await this.store.open(source.url);
      if (id !== this.generation) await fs.close(file).catch(() => {});
      check();
      this.file = file;
    }
    this.actualRate = speed;
    this.soundIssue = '';
    this.ducked = false;
    this.disconnected = false;
    this.basic = this.skipOnce;
    this.skipOnce = false;
    if (this.needsReload(speed)) {
      const failed = (): void => {
        if (this.generation !== id || !this.pcm) return;
        this.skipOnce = true;
        events.error(this.loop.failure instanceof NetworkError ? this.loop.failure : new ProcessingError());
      };
      const output = new NativeAudio(events, (duck: boolean) => {
        if (this.generation !== id) return;
        this.ducked = duck;
        this.applyVolume();
      }, failed);
      this.pcm = output;
      this.observe();
      this.problem = failed;
      try {
        await output.start(url, this.file?.fd ?? -1, source.length_bytes ?? 0, offset, this.preset, this.skip,
          speed, this.level());
        check();
        return;
      } catch {
        output.close();
        check();
        this.pcm = undefined;
        this.problem = undefined;
        this.basic = true;
        if (!local) url = await this.loop.open(source, version, this.client);
        check();
      }
    }
    const av = await media.createAVPlayer();
    if (id !== this.generation) await av.release().catch(() => {});
    check();
    this.current = av;
    this.observe();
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
        // Mute before the serialized pause command. A late UNDUCK event or
        // timer adjustment must never restore the speaker before explicit play.
        this.disconnected = true;
        try {
          this.applyVolume();
        } catch {
          if (av.state === 'playing') av.pause().catch(() => {});
        }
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
    this.speed(speed);
  }

  mixAudio(enabled: boolean): void {
    if (this.mix === enabled) return;
    this.mix = enabled;
    if (this.audible) this.applyPolicy(true);
  }

  // Audio sessions are process-wide. Finish releasing the previous policy
  // before changing outputs, and never override a system interruption.
  private applyPolicy(playing: boolean): Promise<void> {
    this.audible = playing;
    this.policy = this.policy.then(async () => {
      if (this.audible && this.mix) {
        if (this.session?.isAudioSessionActivated()) return;
        const manager = audio.getAudioManager().getSessionManager();
        await manager.activateAudioSession({ concurrencyMode: audio.AudioConcurrencyMode.CONCURRENCY_MIX_WITH_OTHERS });
        this.session = manager;
      } else if (this.session) {
        if (this.session.isAudioSessionActivated()) await this.session.deactivateAudioSession();
        this.session = undefined;
      }
    }).catch(() => {
      this.onNotice?.(this.mix && this.audible ? '系统未开启混播，本次按默认方式播放' : '系统未能恢复默认音频策略');
    });
    return this.policy;
  }

  async play(): Promise<void> {
    const id = this.generation;
    await this.applyPolicy(true);
    if (this.generation !== id) throw new Error('已取消播放');
    if (this.pcm) {
      try { this.pcm.play(true); }
      catch { this.skipOnce = true; throw new ProcessingError(); }
      return;
    }
    const av = this.current;
    if (!av) throw new Error('请重新打开音频');
    if (this.disconnected) {
      this.disconnected = false;
      this.applyVolume();
    }
    if (av.state !== 'playing') await av.play();
  }

  async pause(): Promise<void> {
    try {
      if (this.pcm) {
        this.pcm.play(false);
        return;
      }
      const av = this.current;
      if (av?.state === 'playing') await av.pause();
    } finally {
      await this.applyPolicy(false);
    }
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

  sound(volume: number, effects: boolean, preset: string, skip: boolean): boolean {
    const changed = this.preset !== preset || skip !== this.skip;
    this.volume = Math.max(0, Math.min(volume / 100, 1));
    this.effects = effects;
    this.preset = preset;
    this.skip = skip;
    if (changed) this.basic = false;
    this.applySound();
    return changed;
  }

  nativeSeek(): boolean {
    return !this.pcm;
  }

  needsReload(rate: number): boolean {
    return !this.pcm && !this.basic && (this.preset !== ORIGINAL || this.skip || !rates().includes(rate));
  }

  private applySound(): void {
    if (this.pcm) {
      this.applyVolume();
      return;
    }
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

  private level(): number {
    return this.disconnected ? 0 : this.volume * this.timerGain * (this.ducked ? 0.2 : 1);
  }

  private applyVolume(): void {
    if (this.pcm) {
      try { this.pcm.configure(this.preset, this.skip, this.actualRate, this.level()); }
      catch { this.problem?.(); }
      return;
    }
    const av = this.current;
    if (av && (av.state === 'playing' || av.state === 'prepared' || av.state === 'paused')) {
      av.setVolume(this.level());
    }
  }

  speed(rate: number): void {
    this.soundIssue = '';
    if (this.pcm) {
      this.actualRate = rate;
      this.applyVolume();
      return;
    }
    const choices = rates();
    this.actualRate = choices.reduce((best: number, v: number) =>
      Math.abs(v - rate) < Math.abs(best - rate) ? v : best, 1);
    if (this.basic && (this.preset !== ORIGINAL || this.skip || this.actualRate !== rate)) {
      this.soundIssue = '这段音频暂不支持自定义处理，已用原声 ' + this.actualRate + '× 播放';
    }
    this.current?.setSpeed(playbackSpeed(this.actualRate));
  }

  prefetch(source: MediaResource, version: string, signal: Cancellation): void {
    this.loop.prefetch(source, version, this.client, signal);
  }

  buffered(): boolean {
    return this.loop.current?.complete() ?? false;
  }

  cancelPending(): void {
    this.generation++;
    this.pcm?.close();
    this.pcm = undefined;
    this.problem = undefined;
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
    this.observe();
    this.loop.stop();
    if (av) await av.release().catch(() => {});
    await this.applyPolicy(false);
    if (file) await fs.close(file).catch(() => {});
  }
}

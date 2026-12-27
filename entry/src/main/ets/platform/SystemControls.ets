import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { image } from '@kit.ImageKit';
import { NowPlaying, Player } from '../core/Player';
import { people } from '../core/Models';
import { Artworks } from './Artwork';
import { rateAllowed } from '../core/AudioSettings';

export class SystemControls {
  private context: common.UIAbilityContext;
  private player: Player;
  private art: Artworks;
  private session?: avSession.AVSession;
  private launcher?: WantAgent;
  private running: boolean = false;
  private serial: Promise<void> = Promise.resolve();
  private key: string = '';
  private last: string = '';
  private tick: number = 0;
  private position: number = 0;
  private warned: boolean = false;
  changeSpeed?: (speed: number) => void;

  constructor(context: common.UIAbilityContext, player: Player, art: Artworks) {
    this.context = context;
    this.player = player;
    this.art = art;
  }

  private async activate(): Promise<void> {
    const session = await avSession.createAVSession(this.context, 'Audnext', 'audio');
    try {
      session.on('play', () => { this.player.play(); });
      session.on('pause', () => { this.player.pause(); });
      session.on('stop', () => { this.player.stop(); });
      session.on('playNext', () => { this.player.chapter(true); });
      session.on('playPrevious', () => { this.player.chapter(false); });
      session.on('fastForward', () => { this.player.jump(true); });
      session.on('rewind', () => { this.player.jump(false); });
      session.on('seek', (at: number) => { this.player.seek(at); });
      session.on('setSpeed', (speed: number) => {
        if (rateAllowed(speed)) this.changeSpeed?.(speed);
      });
      this.launcher = await wantAgent.getWantAgent({
        wants: [{ bundleName: this.context.abilityInfo.bundleName, abilityName: this.context.abilityInfo.name,
          parameters: { player: true } }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 1,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      await session.setLaunchAbility(this.launcher);
      await session.activate();
      this.session = session;
    } catch (e) {
      await session.destroy().catch(() => {});
      throw e as Error;
    }
  }

  update(state: NowPlaying): void {
    const key = [state.book?.item_id ?? '', state.index, state.speed, state.playing, state.loading,
      state.error, state.message].join('|');
    const t = Date.now();
    const estimated = this.position + (state.playing && !state.loading ? (t - this.tick) * state.speed : 0);
    const moved = state.playing ? Math.abs(state.position - estimated) > 1100 : state.position !== this.position;
    if (key === this.last && !moved && t - this.tick < 3000) return;
    this.last = key;
    this.tick = t;
    this.position = state.position;
    this.serial = this.serial.then(() => this.apply(state)).catch(() => {
      if (this.warned) return;
      this.warned = true;
      this.player.onMessage?.('系统播控或后台任务未启动，切到后台后可能暂停');
    });
  }

  private metadata(state: NowPlaying, pixels?: image.PixelMap): avSession.AVMetadata {
    const book = state.book!;
    return {
      assetId: book.item_id, title: state.chapter?.title || book.title, album: book.title,
      artist: [book.title, people(book, true) || people(book)].filter((s: string) => s.length > 0).join(' · '),
      duration: state.duration, mediaImage: pixels
    };
  }

  private async apply(state: NowPlaying): Promise<void> {
    if (!state.book || state.message === '已听完') {
      if (!state.loading) await this.release();
      return;
    }
    if (!this.session && state.playing) await this.activate();
    const session = this.session;
    if (!session) return;
    const key = state.book.item_id + '/' + state.book.media_version_id + '/' + state.index;
    if (key !== this.key) {
      this.key = key;
      await session.setAVMetadata(this.metadata(state));
      const url = state.book.cover?.url;
      if (url) {
        this.art.load(url, true).then(result => {
          if (result && this.session === session && this.key === key) {
            session.setAVMetadata(this.metadata(state, result.pixels)).catch(() => {});
          }
        });
      }
    }
    await session.setAVPlaybackState({
      state: state.loading ? avSession.PlaybackState.PLAYBACK_STATE_BUFFERING :
        state.playing ? avSession.PlaybackState.PLAYBACK_STATE_PLAY : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      position: { elapsedTime: state.position, updateTime: Date.now() },
      speed: state.playing ? state.speed : 0
    });
    if (state.playing && !this.running && this.launcher &&
      canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      await backgroundTaskManager.startBackgroundRunning(this.context, ['audioPlayback'], this.launcher);
      this.running = true;
    } else if (!state.playing && !state.loading && this.running) {
      await this.stopTask();
    }
  }

  private async stopTask(): Promise<void> {
    if (this.running && canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      await backgroundTaskManager.stopBackgroundRunning(this.context).catch(() => {});
      this.running = false;
    }
  }

  private async release(): Promise<void> {
    await this.stopTask();
    const session = this.session;
    this.session = undefined;
    this.launcher = undefined;
    this.key = '';
    if (session) {
      await session.deactivate().catch(() => {});
      await session.destroy().catch(() => {});
    }
  }

  async close(): Promise<void> {
    await this.serial;
    await this.release();
  }
}

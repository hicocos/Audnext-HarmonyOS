import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { image } from '@kit.ImageKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { NowPlaying, Player } from '../core/Player';
import { MediaList } from '../core/MediaList';
import { people } from '../core/Models';
import { Artworks } from './Artwork';
import { rateAllowed } from '../core/AudioSettings';
import { FavoriteState } from '../core/TrackFavorites';

export class SystemControls {
  private context: common.UIAbilityContext;
  private player: Player;
  private art: Artworks;
  private session?: avSession.AVSession;
  private media = new MediaList();
  private canList = false;
  private lastHeart = '';
  private heartAt = 0;
  private launcher?: WantAgent;
  private running: boolean = false;
  private closed = false;
  private taskId?: number;
  private listening = false;
  private cancelled = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (this.closed || !this.running || this.taskId !== info.id) return;
    this.taskId = undefined;
    this.running = false;
    this.player.pause();
    this.player.onMessage?.('后台任务已结束，播放已暂停');
  };
  private serial: Promise<void> = Promise.resolve();
  private key: string = '';
  private last: string = '';
  private tick: number = 0;
  private position: number = 0;
  private warned: boolean = false;
  onCover?: (url: string, pixels: image.PixelMap) => void;
  changeSpeed?: (speed: number) => void;
  toggleFavorite?: (assetId: string) => void;
  private favoriteListener?: (assetId: string) => void;
  private assetId = '';

  constructor(context: common.UIAbilityContext, player: Player, art: Artworks) {
    this.context = context;
    this.player = player;
    this.art = art;
  }

  private async activate(): Promise<void> {
    const session = await avSession.createAVSession(this.context, 'Audnext', 'audio');
    try {
      const current = (): boolean => !this.closed && this.session === session;
      session.on('play', () => { if (current()) this.player.play(); });
      session.on('pause', () => { if (current()) this.player.pause(); });
      session.on('stop', () => { if (current()) this.player.stop(); });
      session.on('playNext', () => { if (current()) this.player.chapter(true); });
      session.on('playPrevious', () => { if (current()) this.player.chapter(false); });
      session.on('fastForward', () => { if (current()) this.player.jump(true); });
      session.on('rewind', () => { if (current()) this.player.jump(false); });
      session.on('seek', (at: number) => {
        if (!current() || !Number.isFinite(at)) return;
        const state = this.player.snapshot;
        const track = state.singleTrack ? state.chapter : undefined;
        this.player.seek(track ? Math.min(track.end_ms - 1, track.start_ms + Math.max(0, at)) : at);
      });
      try {
        session.on('skipToQueueItem', (id: number) => {
          if (current() && this.canList) this.media.select(this.player, id);
        });
        this.canList = true;
      } catch { this.canList = false; }
      session.on('setSpeed', (speed: number) => {
        if (current() && rateAllowed(speed)) this.changeSpeed?.(speed);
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

  update(state: NowPlaying, favorite?: FavoriteState): void {
    if (this.closed) return;
    this.assetId = favorite?.assetId ?? '';
    const key = [state.book?.item_id ?? '', state.book?.media_version_id, state.chapter?.chapter_id, state.singleTrack,
      state.index, state.queueIndex, this.player.orderVersion, state.speed, state.playing, state.loading, this.assetId, favorite?.saved,
      state.error, state.message].join('|');
    const t = Date.now();
    const estimated = this.position + (state.playing && !state.loading ? (t - this.tick) * state.speed : 0);
    const moved = state.playing ? Math.abs(state.position - estimated) > 1100 : state.position !== this.position;
    if (key === this.last && !moved && t - this.tick < 3000) return;
    this.last = key;
    this.tick = t;
    this.position = state.position;
    this.serial = this.serial.then(() => this.apply(state, favorite)).catch(() => {
      if (this.warned) return;
      this.warned = true;
      this.player.onMessage?.('系统播控或后台任务未启动，切到后台后可能暂停');
    });
  }

  private metadata(state: NowPlaying, favorite?: FavoriteState, pixels?: image.PixelMap): avSession.AVMetadata {
    const book = state.book!;
    const track = state.singleTrack ? state.chapter : undefined;
    return {
      assetId: favorite?.assetId ?? (track ? book.item_id + '/' + track.chapter_id : book.item_id),
      title: state.chapter?.title || book.title, album: book.title,
      artist: [book.title, people(book, true) || people(book)].filter((s: string) => s.length > 0).join(' · '),
      duration: track ? track.end_ms - track.start_ms : state.duration, mediaImage: pixels
    };
  }

  private bindFavorite(session: avSession.AVSession, enabled: boolean): void {
    try {
      if (enabled && !this.favoriteListener) {
        const listener = (id: string): void => {
          if (this.closed || this.session !== session || !id || id !== this.assetId) return;
          const now = Date.now();
          if (id === this.lastHeart && now >= this.heartAt && now - this.heartAt < 450) return;
          this.lastHeart = id;
          this.heartAt = now;
          this.toggleFavorite?.(id);
        };
        session.on('toggleFavorite', listener);
        this.favoriteListener = listener;
      } else if (!enabled && this.favoriteListener) {
        session.off('toggleFavorite', this.favoriteListener);
        this.favoriteListener = undefined;
      }
    } catch {
      // An optional command must not prevent background playback.
    }
  }

  private async publishList(session: avSession.AVSession, state: NowPlaying): Promise<number | undefined> {
    if (!this.canList) return undefined;
    try {
      const page = this.media.current(this.player, state);
      if (!page) return undefined;
      if (page.changed) {
        const items: avSession.AVQueueItem[] = page.rows.map((row): avSession.AVQueueItem => {
          return { itemId: row.id, description: { assetId: 'audnext-' + row.id, title: row.title, subtitle: row.subtitle } };
        });
        await session.setAVQueueItems(items);
        await session.setAVQueueTitle(page.title).catch(() => {});
      }
      return page.active;
    } catch {
      this.media.clear();
      this.canList = false;
      return undefined;
    }
  }

  private async apply(state: NowPlaying, favorite?: FavoriteState): Promise<void> {
    if (this.closed) return;
    if (!state.book || state.message === '已听完') {
      if (!state.loading) await this.release();
      return;
    }
    if (!this.session && state.playing) await this.activate();
    const session = this.session;
    if (!session || this.closed) return;
    if (!state.playing && !state.loading && this.running) await this.stopTask();
    this.bindFavorite(session, !!favorite);
    const track = state.singleTrack ? state.chapter : undefined;
    const key = state.book.item_id + '/' + state.book.media_version_id + '/' +
      (track ? 'track/' + track.chapter_id : state.index) + '/' + (favorite?.assetId ?? '');
    if (key !== this.key) {
      await session.setAVMetadata(this.metadata(state, favorite));
      this.key = key;
      const url = state.book.cover?.url;
      if (url) {
        this.art.load(url, true).then(result => {
          if (result && !this.closed && this.session === session && this.key === key) {
            this.onCover?.(url, result.pixels);
            session.setAVMetadata(this.metadata(state, favorite, result.pixels)).catch(() => {});
          }
        });
      }
    }
    const active = await this.publishList(session, state);
    await session.setAVPlaybackState({
      activeItemId: active,
      state: state.loading ? avSession.PlaybackState.PLAYBACK_STATE_BUFFERING :
        state.playing ? avSession.PlaybackState.PLAYBACK_STATE_PLAY : avSession.PlaybackState.PLAYBACK_STATE_PAUSE,
      position: { elapsedTime: Math.max(0, state.position - (track?.start_ms ?? 0)), updateTime: Date.now() },
      isFavorite: favorite?.saved ?? false,
      speed: state.playing ? state.speed : 0
    });
    if (!this.closed && state.playing && !this.running && this.launcher &&
      canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.Core') &&
      canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      if (deviceInfo.sdkApiVersion >= 15 && !this.listening) {
        try {
          backgroundTaskManager.on('continuousTaskCancel', this.cancelled);
          this.listening = true;
        } catch {}
      }
      const task = await backgroundTaskManager.startBackgroundRunning(this.context, ['audioPlayback'], this.launcher);
      if (deviceInfo.sdkApiVersion >= 15) this.taskId = task.continuousTaskId;
      this.running = true;
    }
  }

  private async stopTask(): Promise<void> {
    if (this.running && canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.Core') &&
      canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      this.taskId = undefined;
      this.running = false;
      await backgroundTaskManager.stopBackgroundRunning(this.context).catch(() => {});
    }
  }

  private async release(): Promise<void> {
    await this.stopTask();
    const session = this.session;
    this.session = undefined;
    this.launcher = undefined;
    this.key = '';
    this.favoriteListener = undefined;
    this.canList = false;
    this.media.clear();
    this.lastHeart = '';
    if (session) {
      await session.deactivate().catch(() => {});
      await session.destroy().catch(() => {});
    }
  }

  async close(): Promise<void> {
    this.closed = true;
    await this.serial;
    await this.release();
    if (this.listening && deviceInfo.sdkApiVersion >= 15 &&
      canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.Core') &&
      canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.ContinuousTask')) {
      try {
        backgroundTaskManager.off('continuousTaskCancel', this.cancelled);
      } catch {}
      this.listening = false;
    }
  }
}

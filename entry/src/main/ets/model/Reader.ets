import { soundLight, SoundLight } from '../core/SoundLight';
import { clearCovers } from '../core/CoverCache';
import { DesktopCards } from '../platform/Desktop';
import { CardAction } from '../core/Cards';
import { clock } from '../core/Timeline';
import { SkipStore } from '../core/SkipStore';
import { Download, Downloads, validCopy } from '../core/Downloads';
import { BatchState, CopyBatch } from '../core/CopyBatch';
import { FoldLine, PageName, PanelName, windowFold } from '../core/Navigation';
import { BookLink } from '../core/Sharing';
import { localHttp } from '../core/Lan';
import { LocalNetwork } from '../platform/LocalNetwork';
import { SleepRecord } from '../core/Practice';
import { offlineTitles } from '../core/Orders';
import { FavoriteState, TrackFavorites } from '../core/TrackFavorites';
import { canDownload, DownloadGrant, permitted } from '../core/Library';
import { Cancellation } from '../core/Cancel';
import { Presence } from '../core/Presence';
import { AudioFiles, networkType, networkLabel, unmetered } from '../platform/Storage';
import { cachedRelease, canRemind, checkDue, latestRelease, ReleaseInfo, snooze, UpdateSchedule } from '../core/Release';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { deviceInfo, settings } from '@kit.BasicServicesKit';
import { display, window } from '@kit.ArkUI';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { notificationManager } from '@kit.NotificationKit';
import { Book, Profile, Site, ownerKey, Point, Bookmark } from '../core/Models';
import { ApiError, CaptchaProof, Client, explain, originOf, PublicSite, safeId } from '../core/Site';
import { Player, NowPlaying, emptyPlayer, QueueItem } from '../core/Player';
import { PlaybackApi } from '../core/Playback';
import { Journal, PendingFinish, SyncEngine } from '../core/Sync';
import { Store } from '../core/Store';
import { Database, NativeServices } from '../platform/Database';
import { HarmonyTransport, SystemVault, randomId, digest } from '../platform/Network';
import { Artworks } from '../platform/Artwork';
import { HarmonyOutput } from '../platform/HarmonyOutput';
import { rateAllowed } from '../core/AudioSettings';
import { SystemControls } from '../platform/SystemControls';
import { Loopback } from '../platform/Loopback';
import { Palette } from '../ui/Theme';
import { Preferences, readPreferences, savePreferences, migratePreferences } from '../core/Preferences';
import { Books } from './Books';

export class Route {
  name: PageName;
  shared?: BookLink;
  arg: string;
  label: string;
  key: number;
  returnToPlayer: boolean = false;

  constructor(name: PageName, arg: string, label: string, key: number) {
    this.name = name;
    this.arg = arg;
    this.label = label;
    this.key = key;
  }
}

const DEVICE = '@device';

@ObservedV2
export class Reader {
  @Trace profile?: Profile;
  @Trace profiles: Profile[] = [];
  @Trace signedProfiles: Set<string> = new Set();
  private credentialRead = 0;
  reconnectProfile = false;
  @Trace prefs: Preferences = new Preferences();
  @Trace p: Palette = new Palette();
  @Trace systemColor: number = 0x366CA8;
  @Trace pp: Palette = new Palette();
  @Trace books?: Books;
  @Trace audio: NowPlaying = emptyPlayer();
  @Trace light?: SoundLight;
  private lightScope: string = '';
  private lightTimer = -1;
  private lightTime = 0;
  @Trace trackFavorite?: FavoriteState;
  private favorites?: TrackFavorites;
  @Trace individualSpeed?: number;
  @Trace rememberSleep: boolean = true;
  @Trace sleepRecord?: SleepRecord;
  @Trace copies: Download[] = [];
  @Trace batch?: BatchState;
  copyBatch?: CopyBatch;
  @Trace grants: Map<string, DownloadGrant> = new Map();
  private grantSerial = 0;
  private latestGrant = new Map<string, number>();
  private denials = new Map<string, number>();
  @Trace connected: boolean = true;
  @Trace networkLabel: string = '';
  @Trace coverBytes: number = 0;
  @Trace waiting: string = "";
  downloads?: Downloads;
  private checkAt: number = 0;
  private checkingFile = false;
  @Trace art?: Artworks;
  @Trace routes: Route[] = [];
  @Trace tab: number = 0;
  @Trace reselected: number = 0;
  @Trace shelf: number = 0;
  @Trace expanded: boolean = false;
  @Trace panel: PanelName = '';
  @Trace incoming?: BookLink;
  @Trace toast: string = '';
  @Trace loginError: string = '';
  @Trace loginOrigin: string = '';
  loginCA?: string;
  @Trace loginName: string = '';
  @Trace localAddress: string = '';
  @Trace localCandidate: string = '';
  @Trace localRemember: boolean = false;
  private localNetwork?: LocalNetwork;
  private afterConsent?: () => void;
  private prompted = '';
  @Trace width: number = 390;
  @Trace height: number = 784;
  @Trace top: number = 0;
  @Trace bottom: number = 0;
  @Trace fold?: FoldLine;
  private foldListener = (): void => this.insets();
  private followsFold = false;
  @Trace busy: boolean = false;
  @Trace syncSignal: number = 0;
  @Trace foregroundId: number = 0;
  @Trace syncBusy: boolean = false;
  @Trace pending: number = 0;
  @Trace finishes: PendingFinish[] = [];
  @Trace pendingSkips: number = 0;
  skips?: SkipStore;
  @Trace seconds: number = 0;
  @Trace checking: boolean = false;
  @Trace notificationsEnabled: boolean = false;
  private notificationDialog = false;
  @Trace updateStatus: string = '';
  @Trace release: string = '';
  @Trace releaseInfo?: ReleaseInfo;
  private updatesLoaded: boolean = false;
  private updates: UpdateSchedule = {};
  @Trace editingBook?: Book;
  sharePosition?: number;
  @Trace selectedTrack: string = '';
  @Trace editingMark?: Bookmark;
  @Trace editingAt?: Point;
  @Trace loginKey: number = 0;
  loginBack?: () => boolean;
  sheetBack?: () => boolean;
  context?: common.UIAbilityContext;
  db?: Store;
  client?: Client;
  player?: Player;
  sync?: SyncEngine;
  journal?: Journal;
  private platform = new NativeServices();
  private loop = new Loopback();
  private network = new HarmonyTransport();
  private vault = new SystemVault();
  private controls?: SystemControls;
  private cards?: DesktopCards;
  savingUpdate: boolean = false;
  private output?: HarmonyOutput;
  private timer: number = -1;
  private notice: number = -1;
  private routeId = 0;
  private systemDark: boolean = false;
  private systemMotion: boolean = true;
  private mainWindow?: window.Window;
  @Trace closing: boolean = false;
  private identityRead = 0;
  private foreground: boolean = true;
  private presence?: Presence;
  private lastAttempt = 0;
  private lastNetworkCheck = 0;
  private lifecycle = 0;
  private detaching?: Promise<void>;
  private destroying?: Promise<void>;

  async boot(context: common.UIAbilityContext, win: window.Window): Promise<void> {
    const id = ++this.lifecycle;
    if (this.destroying) await this.destroying;
    if (id !== this.lifecycle) return;
    this.foreground = true;
    this.context = context;
    this.readSystemColor();
    this.mainWindow = win;
    this.systemDark = context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    await win.setWindowLayoutFullScreen(true).catch(() => {});
    if (id !== this.lifecycle) return;
    this.insets();
    try { win.on('avoidAreaChange', this.foldListener); } catch {}
    try { win.on('windowSizeChange', this.foldListener); } catch {}
    try {
      if (display.isFoldable()) {
        display.on('foldStatusChange', this.foldListener);
        this.followsFold = true;
        win.on('windowRectChange', this.foldListener);
      }
    } catch {}
    try {
      const db = await Database.open(context);
      if (id !== this.lifecycle) {
        await db.close();
        return;
      }
      this.db = db;
      this.updatesLoaded = false;
      migratePreferences(db);
      this.readNotifications();
      this.readPrefs();
      this.readProfiles();
      const active = this.db.read<string>(DEVICE, 'settings', 'active');
      const profile = this.profiles.find((v: Profile) => ownerKey(v) === active);
      if (profile) {
        const api = await this.publicSite(profile.origin, profile.localCA).restore(profile);
        if (id !== this.lifecycle) return;
        if (api) this.attach(api, profile);
        else this.preselect(profile);
      }
    } catch (e) {
      if (id !== this.lifecycle) return;
      this.loginError = this.db ? explain(e as Error) : '无法打开本机数据库，请检查存储空间并重新启动';
    }
    if (this.db && canIUse('SystemCapability.Ability.Form')) {
      this.cards = new DesktopCards(context, this.db, () => this.updateDesktop());
      this.cards.refresh();
    }
    this.appearance();
    clearInterval(this.timer);
    this.timer = setInterval(() => this.pulse(), 1000);
    this.check(true);
  }

  private saveUpdates(): void {
    try {
      this.db?.write(DEVICE, 'settings', 'updates', this.updates);
    } catch {
      this.message('未能保存更新提醒设置');
    }
  }

  readNotifications(): void {
    try {
      this.notificationsEnabled = canIUse('SystemCapability.Notification.Notification') &&
        notificationManager.isNotificationEnabledSync();
    } catch { this.notificationsEnabled = false; }
  }

  async notifications(automatic: boolean = false): Promise<void> {
    const context = this.context;
    if (!context || !this.visible || this.notificationDialog) return;
    this.readNotifications();
    this.notificationDialog = true;
    try {
      const asked = !!this.db?.read<boolean>(DEVICE, 'settings', 'askedNotifications');
      if (automatic && (this.notificationsEnabled || asked)) return;
      if (!automatic && deviceInfo.sdkApiVersion >= 13 && canIUse('SystemCapability.Notification.NotificationSettings')) {
        await notificationManager.openNotificationSettings(context);
      } else if (!this.notificationsEnabled && canIUse('SystemCapability.Notification.Notification')) {
        this.db?.write(DEVICE, 'settings', 'askedNotifications', true);
        await notificationManager.requestEnableNotification(context);
      } else if (!automatic) this.message('请在系统设置的通知管理中选择 Audnext');
    } catch {
      if (!automatic) this.message('请在系统设置的通知管理中选择 Audnext');
    } finally {
      this.notificationDialog = false;
      this.readNotifications();
    }
  }

  private remind(): void {
    if (!this.visible || !this.prefs.updates || this.busy || this.panel || this.incoming ||
      this.expanded || this.routes.length || !canRemind(this.updates, this.release, Date.now())) return;
    this.panel = 'newRelease';
  }

  later(): void {
    if (this.panel !== 'newRelease') return;
    this.panel = '';
    snooze(this.updates, this.release, Date.now());
    this.saveUpdates();
  }

  async check(automatic: boolean = false): Promise<void> {
    if (this.checking || this.savingUpdate || (automatic && (!this.prefs.updates || !this.visible || !this.db))) return;
    const lifecycle = this.lifecycle;
    if (automatic) {
      if (!checkDue(this.updates, Date.now())) {
        this.release = cachedRelease(this.updates, Date.now());
        this.releaseInfo = this.updates.info?.tag === this.release ? this.updates.info : undefined;
        if (this.release) this.updateStatus = '可更新至 ' + this.release;
        this.remind();
        return;
      }
      if (networkType() === 'offline') return;
      this.updates.attemptedAt = Date.now();
      this.saveUpdates();
    }
    this.checking = true;
    try {
      const info = await latestRelease(this.network);
      const version = info?.tag ?? '';
      if (this.lifecycle !== lifecycle || (automatic && !this.prefs.updates)) return;
      this.release = version;
      this.releaseInfo = info;
      this.updates.info = info;
      this.updates.available = version;
      this.updates.checkedAt = Date.now();
      this.saveUpdates();
      this.updateStatus = this.release ? '可更新至 ' + this.release : '已是最新';
      if (automatic) this.remind();
    } catch {
      if (this.lifecycle !== lifecycle || (automatic && !this.prefs.updates)) return;
      this.release = '';
      this.releaseInfo = undefined;
      this.updateStatus = '检查失败，请稍后重试';
    } finally {
      if (this.lifecycle === lifecycle) this.checking = false;
    }
  }

  private insets(): void {
    const win = this.mainWindow;
    if (!win) return;
    let line: FoldLine | undefined;
    try {
      const screen = display.getDefaultDisplaySync();
      const density = screen.densityPixels;
      const system = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const nav = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.top = system.topRect.height / density;
      this.bottom = Math.max(system.bottomRect.height, nav.bottomRect.height) / density;
      if (display.isFoldable() && display.getFoldStatus() === display.FoldStatus.FOLD_STATUS_HALF_FOLDED) {
        const info = win.getWindowProperties();
        const region = display.getCurrentFoldCreaseRegion();
        if ((info.displayId ?? screen.id) === screen.id && region.displayId === screen.id &&
          region.creaseRects.length === 1) {
          line = windowFold(screen, info.windowRect, region.creaseRects[0]);
        }
      }
    } catch {} // The stage may be between displays. Keep the last known insets.
    if (this.fold?.vertical !== line?.vertical || this.fold?.start !== line?.start ||
      this.fold?.gap !== line?.gap) this.fold = line;
  }

  updateMode(dark: boolean): void {
    this.systemDark = dark;
    this.readSystemColor();
    this.appearance();
  }

  private readSystemColor(): void {
    try {
      const color = this.context?.resourceManager.getColorSync($r('sys.color.ohos_id_color_emphasize'));
      if (color !== undefined) this.systemColor = color;
    } catch {
      this.systemColor = 0x366CA8;
    }
  }

  private readMotion(): void {
    const context = this.context;
    if (!context) return;
    try {
      const scale = settings.getValueSync(context, settings.display.TRANSITION_ANIMATION_SCALE, '1');
      const windows = settings.getValueSync(context, settings.display.WINDOW_ANIMATION_SCALE, '1');
      this.systemMotion = Number(scale) !== 0 && Number(windows) !== 0;
    } catch { this.systemMotion = true; }
  }

  private appearance(): void {
    this.p = new Palette(this.prefs, this.systemDark, false, this.systemColor);
    this.pp = new Palette(this.prefs, this.systemDark, true, this.systemColor);
    if (!this.systemMotion) {
      this.p.move = false;
      this.pp.move = false;
    }
    Palette.animateIcons = this.p.move;
    this.bars();
    this.updateDesktop();
  }

  private updateLight(): void {
    const output = this.output;
    const state = this.audio;
    const top = this.routes[this.routes.length - 1];
    const active = output && this.visible && state.book && state.playing && !state.loading && !state.error &&
      this.p.clear && this.p.move && this.prefs.soundLight && top?.name !== 'captions' &&
      !(this.prefs.bedtime && (this.expanded || this.beside));
    const scope = active ? state.book!.item_id + '/' + state.book!.media_version_id : '';
    if (this.lightScope === scope) return;
    this.lightScope = scope;
    clearTimeout(this.lightTimer);
    this.light = undefined;
    this.lightTime = 0;
    if (!output) return;
    if (!scope) {
      output.onLevels = undefined;
      return;
    }
    output.onLevels = (values: number[], volume: number, pcm: boolean) => {
      if (this.output !== output || this.lightScope !== scope) return;
      const now = Date.now();
      if (now >= this.lightTime && now - this.lightTime < 46) return;
      this.lightTime = now;
      this.light = soundLight(this.light, values, volume, pcm);
      clearTimeout(this.lightTimer);
      this.lightTimer = setTimeout(() => { this.light = undefined; }, 360);
    };
  }

  private bars(): void {
    this.updateLight();
    const p = this.expanded ? this.pp : this.p;
    const artwork = !this.expanded && (!p.clear && this.routes[this.routes.length - 1]?.name === 'detail' ||
      (!this.profile && !this.routes.length && this.p.clear));
    this.mainWindow?.setWindowSystemBarProperties({
      statusBarColor: '#00000000', navigationBarColor: '#00000000',
      statusBarContentColor: p.dark || artwork ? '#FFFFFF' : '#152925',
      navigationBarContentColor: p.dark ? '#FFFFFF' : '#152925'
    }).catch(() => {});
  }

  private readPrefs(): void {
    this.readMotion();
    this.prefs = readPreferences(this.db, this.client?.owner);
    if (!this.updatesLoaded && this.db) {
      this.updatesLoaded = true;
      this.updates = this.db.read<UpdateSchedule>(DEVICE, 'settings', 'updates') ?? {};
      this.release = cachedRelease(this.updates, Date.now());
      this.releaseInfo = this.updates.info?.tag === this.release ? this.updates.info : undefined;
      this.updateStatus = this.release ? '可更新至 ' + this.release : '';
    }
    if (!rateAllowed(this.prefs.speed)) this.prefs.speed = 1;
    this.scale();
    this.appearance();
  }

  get adjustable(): boolean {
    return deviceInfo.sdkApiVersion >= 13;
  }

  private scale(): void {
    if (this.adjustable && this.prefs.font >= 80 && this.prefs.font <= 150) {
      try {
        this.context?.getApplicationContext().setFontSizeScale(this.prefs.font / 100);
      } catch {
        this.message('当前设备无法调整界面字号');
      }
    }
  }

  awake(enabled: boolean): void {
    this.mainWindow?.setWindowKeepScreenOn(enabled).catch(() => {
      if (enabled) this.message('未能保持屏幕常亮');
    });
  }

  settings(change: (p: Preferences) => void): void {
    const prefs = JSON.parse(JSON.stringify(this.prefs)) as Preferences;
    change(prefs);
    if (this.db) savePreferences(this.db, this.client?.owner, prefs);
    const resize = prefs.font !== this.prefs.font;
    this.prefs = prefs;
    if (resize) this.scale();
    this.appearance();
    this.applyPlayback();
  }

  private applyPlayback(): void {
    if (this.player) {
      this.player.backSeconds = this.prefs.back;
      this.player.forwardSeconds = this.prefs.forward;
      this.player.rewindSeconds = this.prefs.rewind;
      this.player.fadeSeconds = this.prefs.fade;
      this.player.finishTimerChapter = this.prefs.finishChapter;
      this.player.preference = this.prefs.playback;
      this.player.automatic = this.prefs.automatic;
      this.output?.mixAudio(this.prefs.mixAudio);
      this.player.preferLocal = this.prefs.preferLocal;
      if (this.downloads) this.downloads.wifiOnly = this.prefs.wifiOnly;
      const changed = this.output?.sound(this.prefs.volume, this.prefs.systemEffects, this.prefs.effect, this.prefs.skipSilence);
      const rate = this.individualSpeed ?? this.prefs.speed;
      if (this.player.snapshot.speed !== rate || changed) this.player.setSpeed(rate);
    }
  }

  private savedSpeed(item: string): number | undefined {
    if (!this.client || !this.db) return undefined;
    const value = this.db.read<number>(this.client.owner, 'titleSpeed', item);
    return value && rateAllowed(value) ? value : undefined;
  }

  titleSpeed(separate: boolean, rate: number): void {
    const item = this.audio.book?.item_id;
    if (!this.client || !this.db || !item || !rateAllowed(rate)) return;
    if (separate) this.db.write(this.client.owner, 'titleSpeed', item, rate);
    else this.db.remove(this.client.owner, 'titleSpeed', item);
    this.individualSpeed = separate ? rate : undefined;
    this.player?.setSpeed(this.individualSpeed ?? this.prefs.speed);
  }

  changeSpeed(speed: number, current: boolean = true): void {
    if (!rateAllowed(speed)) return;
    if (current && this.individualSpeed !== undefined) this.titleSpeed(true, speed);
    else this.settings(p => { p.speed = speed; });
  }

  bedtime(enabled: boolean): void {
    if (!this.client || !this.db) return;
    this.db.write(this.client.owner, 'prefs', 'rememberSleep', enabled);
    this.rememberSleep = enabled;
    this.player?.rememberBedtime(enabled);
    if (!enabled) this.clearSleepRecord();
  }

  clearSleepRecord(): void {
    if (this.client) this.db?.remove(this.client.owner, 'prefs', 'sleepRecord');
    this.sleepRecord = undefined;
  }

  message(text: string): void {
    clearTimeout(this.notice);
    this.toast = text;
    this.notice = setTimeout(() => { this.toast = ''; }, 2700);
  }

  async run(task: () => Promise<void>): Promise<void> {
    const client = this.client;
    try {
      await task();
    } catch (e) {
      if (this.client === client) this.message(explain(e as Error));
    }
  }

  publicSite(origin: string, ca?: string): PublicSite {
    if (ca) return new PublicSite(origin, new HarmonyTransport(origin, ca), this.vault);
    if (localHttp(origin)) this.enableLocal();
    return new PublicSite(origin, this.network, this.vault);
  }

  private enableLocal(): LocalNetwork {
    if (this.localNetwork) return this.localNetwork;
    if (!this.context || !this.db) throw new Error('请等待应用完成初始化');
    const network = new LocalNetwork(this.context, this.db);
    this.localNetwork = network;
    this.network.local = spec => network.send(spec);
    network.onChange = () => {
      if (this.localNetwork !== network) return;
      this.localCandidate = network.access.token;
      this.localRemember = network.access.canRemember;
      this.updateLocalStatus();
    };
    this.localCandidate = network.access.token;
    this.localRemember = network.access.canRemember;
    return network;
  }

  readNetwork(): void {
    this.networkLabel = this.localPaused ? '局域网连接已暂停' : this.connected ? networkLabel() : '当前未联网';
  }

  private stationNetwork(): 'offline' | 'metered' | 'wifi' {
    const origin = this.profile?.origin;
    if (origin && localHttp(origin) && !this.localNetwork?.access.current(origin)) return 'offline';
    return networkType();
  }

  get localPaused(): boolean {
    return !!this.profile && localHttp(this.profile.origin) && !this.connected;
  }

  private updateLocalStatus(): void {
    if (!this.profile || !localHttp(this.profile.origin) || this.closing) return;
    const online = this.stationNetwork() !== 'offline';
    if (this.connected === online) return;
    this.connected = online;
    if (!online) {
      if (this.audio.mode !== 'offline' && (this.audio.requested || this.audio.playing || this.audio.loading)) {
        this.player?.pause().catch(() => {});
      }
      this.clearGrants();
      this.followTrack();
    } else {
      if (this.visible) this.refreshConnection();
      this.sync?.flush().catch(() => {});
      this.books?.notes.flush().catch(() => {});
      if (this.pendingSkips) this.skips?.flush().catch(() => {});
      this.downloads?.run();
    }
  }

  // Require reader approval before even the public site probe. Keep the exact
  // action in memory, never a password or a resumable request on disk.
  askLocal(origin: string, proceed?: () => void): boolean {
    if (!localHttp(origin)) return false;
    const network = this.enableLocal();
    network.refresh();
    if (network.access.current(origin)) return false;
    this.prompted = origin + '/' + this.localCandidate;
    this.localAddress = origin;
    this.afterConsent = proceed;
    this.panel = 'localHttp';
    return true;
  }

  pauseLocal(): void {
    if (!this.profile || !localHttp(this.profile.origin)) return;
    this.localNetwork?.access.revoke(this.profile.origin);
    this.prompted = this.profile.origin + '/' + this.localCandidate;
    this.updateLocalStatus();
    this.message('局域网连接已暂停');
  }

  cancelLocal(): void {
    this.afterConsent = undefined;
    this.localAddress = '';
    if (this.panel === 'localHttp') this.panel = '';
  }

  approveLocal(origin: string, candidate: string): void {
    const network = this.enableLocal();
    network.refresh();
    if (this.panel !== 'localHttp' || this.localAddress !== origin || !candidate) throw new Error('请重新确认站点');
    network.access.approve(origin, candidate);
    const proceed = this.afterConsent;
    this.cancelLocal();
    this.updateLocalStatus();
    proceed?.();
  }

  async scan(): Promise<string> {
    if (!this.context || !canIUse('SystemCapability.Multimedia.Scan.ScanBarcode')) {
      throw new Error('当前设备不支持扫码，请手动填写站点地址');
    }
    const result = await scanBarcode.startScanForResult(this.context,
      { scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true });
    return originOf(result.originalValue, true);
  }

  async readLogins(): Promise<void> {
    const generation = ++this.credentialRead;
    const signed = new Set<string>();
    for (const profile of this.profiles) {
      if (generation !== this.credentialRead) return;
      const key = ownerKey(profile);
      try {
        const tokens = await this.vault.read(key);
        if (tokens && ownerKey(tokens) === key && tokens.refreshUntil > Date.now()) signed.add(key);
      } catch {}
    }
    if (generation === this.credentialRead) this.signedProfiles = signed;
  }

  private readProfiles(): void {
    this.profiles = (this.db?.list<Profile>(DEVICE, 'profiles') ?? [])
      .sort((a: Profile, b: Profile) => b.updated - a.updated);
  }

  private remember(profile: Profile): void {
    const id = ownerKey(profile);
    const key = this.deviceKey(profile.origin, profile.account.username);
    this.db?.transaction(() => {
      this.db!.write(DEVICE, 'profiles', id, profile);
      this.db!.write(DEVICE, 'devices', key, profile.deviceId);
      this.db!.write(DEVICE, 'settings', 'active', id);
    });
    this.readProfiles();
  }

  private deviceKey(origin: string, name: string): string {
    return digest(origin + '\n' + name.trim().toLowerCase());
  }

  async login(site: Site, origin: string, name: string, password: string, code?: string,
    proof?: CaptchaProof, replace: boolean = false, ca?: string): Promise<void> {
    if (!this.db) throw new Error('本机存储尚未就绪');
    if (this.busy || this.closing || this.client) throw new Error('正在切换账号，请稍后重试');
    const saved = this.db.read<string>(DEVICE, 'devices', this.deviceKey(origin, name));
    const lifecycle = this.lifecycle;
    this.busy = true;
    let api: Client | undefined;
    try {
      api = await this.publicSite(origin, ca).login(name, password, replace ? undefined : saved, code, proof);
      if (lifecycle !== this.lifecycle) throw new Error('请重新登录');
      const profile = await api.profile(site);
      if (ca) profile.localCA = ca;
      if (lifecycle !== this.lifecycle || this.closing || this.client) throw new Error('账号已切换，请重新登录');
      this.db.removeBox(api.owner, 'homePreview');
      this.attach(api, profile);
    } catch (e) {
      await api?.disconnect(true).catch(() => {});
      throw e as Error;
    } finally {
      this.busy = false;
    }
  }

  private attach(client: Client, profile: Profile): void {
    if (!this.db) throw new Error('无法加载本站账号');
    this.remember(profile);
    this.profile = profile;
    this.client = client;
    this.presence = new Presence(client);
    this.readPrefs();
    this.reconnectProfile = false;
    this.loginOrigin = '';
    this.loginCA = undefined;
    this.loginName = '';
    this.loginError = '';
    this.resetNavigation();
    this.art = new Artworks(client, this.db);
    this.coverBytes = this.art.stored;
    this.art.onSize = (size: number) => {
      if (this.client === client) this.coverBytes = size;
    };
    const journal = new Journal(client.owner, this.db, this.platform);
    const sync = new SyncEngine(client, journal, profile.account.limits?.sync_batch ?? 1);
    const commands = new PlaybackApi(client, journal, this.db, this.platform);
    const files = new AudioFiles(this.context!.filesDir);
    this.output = new HarmonyOutput(client, this.loop, files);
    this.output.onNotice = (text: string) => { if (client === this.client) this.message(text); };
    const player = new Player(commands, sync, this.output, this.platform, profile.site);
    this.rememberSleep = this.db.read<boolean>(client.owner, 'prefs', 'rememberSleep') ?? true;
    this.sleepRecord = this.rememberSleep ? this.db.read<SleepRecord>(client.owner, 'prefs', 'sleepRecord') : undefined;
    player.rememberBedtime(this.rememberSleep);
    player.onBedtime = (point: SleepRecord) => {
      if (client !== this.client || !this.rememberSleep) return;
      try {
        this.db?.write(client.owner, 'prefs', 'sleepRecord', point);
        this.sleepRecord = point;
      } catch {
        this.message('未能保存睡前位置');
      }
    };
    const downloads = new Downloads(client, this.db, this.platform, files, commands, sync);
    this.downloads = downloads;
    this.copyBatch = new CopyBatch(downloads, () => this.audio.book?.item_id);
    this.copyBatch.onChange = (next?: BatchState) => {
      if (this.downloads !== downloads || this.closing) return;
      this.batch = next;
      this.ensureShelf();
      if (next?.result) this.message(next.result);
    };
    this.connected = this.stationNetwork() !== 'offline';
    downloads.network = () => this.stationNetwork();
    sync.online = () => this.connected;
    downloads.onChange = () => {
      if (this.downloads !== downloads) return;
      this.copies = downloads.list();
      for (const row of this.copies) {
        if (row.status === 'denied' && this.grants.has(row.item.item_id)) this.grants.delete(row.item.item_id);
      }
      this.ensureShelf();
    };
    downloads.onMessage = (text: string) => {
      if (this.downloads === downloads) this.message(text);
    };
    player.downloads = downloads;
    this.copies = downloads.list();
    this.player = player;
    const skips = commands.skips;
    this.skips = skips;
    this.pendingSkips = skips.count();
    skips.online = () => this.connected && this.client === client && !this.closing;
    skips.onChange = value => {
      if (this.client !== client || this.closing) return;
      player.updateSkip(value);
      this.pendingSkips = skips.count();
    };
    skips.onConflict = () => this.message('其他设备已修改片头片尾，已采用最新设置');
    if (this.connected && this.pendingSkips) skips.flush().catch(() => {});
    this.sync = sync;
    this.journal = journal;
    const books = new Books(client, profile, this.db, journal);
    books.online = () => this.connected && this.client === client && !this.closing;
    books.warm = (path: string, large: boolean, prefetch: boolean) => {
      if (this.art && this.client === client && this.visible && this.connected && (!prefetch || unmetered())) {
        this.art.load(path, large).catch(() => {});
      }
    };
    books.leadChanged = (book: Book) => {
      if (!this.visible || this.client !== client || this.profile?.site.web_download === false ||
        this.profile?.site.maintenance || this.latestGrant.has(book.item_id) || this.grants.has(book.item_id)) return;
      this.detail(book.item_id).catch(() => {});
    };
    books.downloads = downloads;
    this.books = books;
    if (this.connected) books.notes.flush().catch(() => {});
    const controls = new SystemControls(this.context!, player, this.art);
    controls.onCover = (path, pixels) => {
      if (this.player === player && !this.prefs.privateWidget && !this.closing) {
        this.cards?.received(path, pixels).catch(() => {});
      }
    };
    controls.changeSpeed = (speed: number) => {
      if (this.player === player) this.changeSpeed(speed);
    };
    player.speedFor = (item: string) => this.savedSpeed(item) ?? this.prefs.speed;
    this.controls = controls;
    const favorites = new TrackFavorites(client);
    this.favorites = favorites;
    favorites.onChange = (refreshShelf: boolean) => {
      if (this.favorites !== favorites || this.closing) return;
      if (refreshShelf) books.trackSignal++;
      this.publishAudio();
    };
    controls.toggleFavorite = (assetId: string) => {
      if (this.player === player) this.toggleTrack(assetId);
    };
    player.onChange = (state: NowPlaying) => {
      if (client !== this.client) return;
      if (this.audio.book?.item_id !== state.book?.item_id) {
        this.individualSpeed = state.book ? this.savedSpeed(state.book.item_id) : undefined;
      }
      if (state.playing && !this.audio.playing) this.notifications(true);
      this.audio = state;
      this.reportPresence();
      this.followTrack();
    };
    player.onMessage = (text: string) => {
      if (client === this.client) this.message(text);
    };
    player.onFinished = (book: Book, branch: string, end: Point) => {
      if (client === this.client) journal.finished(book, branch, end);
    };
    sync.onCompleted = state => {
      if (client !== this.client || this.closing) return;
      books.rememberCompletion(state);
      this.run(() => books.refreshHome());
    };
    this.applyPlayback();
    this.updateDesktop();
    this.waiting = downloads.waiting();
    this.checkAt = 0;
    downloads.restore();
    const initial = journal.working();
    this.pending = journal.pending(initial);
    this.finishes = journal.finishes();
    books.updateQueue(initial);
    let revision = journal.revision;
    let status = sync.message;
    sync.onChange = () => {
      if (client !== this.client) return;
      this.syncBusy = sync.busy();
      if (this.syncBusy || (revision === journal.revision && status === sync.message)) return;
      revision = journal.revision;
      status = sync.message;
      const rows = journal.working();
      this.pending = journal.pending(rows);
      this.finishes = journal.finishes();
      books.updateQueue(rows);
      if (this.visible && this.tab === 0) books.refreshToday();
      this.syncSignal++;
      books.history = journal.history(48);
      if (!this.audio.book) this.updateDesktop();
    };
    client.onExpired = () => {
      if (client === this.client && !this.closing) {
        this.run(async () => {
          await this.leave(false);
          this.preselect(profile);
          this.loginError = '登录已失效，请重新登录';
        });
      }
    };
    this.run(async () => {
      await commands.recover();
      if (client !== this.client) return;
      await sync.flush();
    });
    this.run(() => books.start());
    this.reportPresence();
    if (this.connected) this.refreshIdentity().catch(() => {});
    const shared = this.incoming;
    this.incoming = undefined;
    if (shared?.origin === profile.origin) this.go('detail', shared.item, '', shared);
  }

  private followTrack(refresh: boolean = false): void {
    this.favorites?.follow(this.audio, this.player?.clock,
      this.connected && !!this.profile?.site.track_favorites && !this.closing, refresh);
    this.publishAudio();
  }

  private publishAudio(): void {
    const favorite = this.favorites?.current;
    if (favorite?.assetId !== this.trackFavorite?.assetId || favorite?.saved !== this.trackFavorite?.saved ||
      favorite?.issue !== this.trackFavorite?.issue || favorite?.stale !== this.trackFavorite?.stale) {
      this.trackFavorite = favorite;
    }
    this.controls?.update(this.audio, favorite);
    this.updateLight();
    this.updateDesktop();
  }

  private updateDesktop(): void {
    if (!this.cards || this.closing) return;
    this.cards.show(this.client?.owner ?? '', this.audio, this.books?.history[0],
      this.prefs.privateWidget, this.p.dark, this.p.primary, this.art);
  }

  cardControl(value: CardAction): boolean {
    const player = this.player;
    const books = this.books;
    if (this.closing || !player || !books || !this.cards?.accepts(value)) return false;
    const command = value.command;
    if (command === 'resume') {
      const recent = books.history[0];
      if (!recent) return false;
      this.play(recent.book);
    } else if (command === 'back' || command === 'forward') {
      player.jump(command === 'forward');
    } else if (command === 'play') {
      player.play();
    } else if (command === 'pause') {
      player.pause();
    } else if (command === 'mark') {
      const book = this.audio.book;
      const point = player.clock?.point(this.audio.position);
      if (!book || !point || book.media_version_id !== point.media_version_id) return false;
      books.notes.edit(book, point, '');
      this.message('已在 ' + clock(point.book_ms) + ' 添加书签');
      if (this.connected) books.notes.flush().catch(() => {});
    } else return false;
    return true;
  }

  async toggleTrack(assetId?: string): Promise<void> {
    if (!this.connected) {
      this.message('联网后可收藏音频');
      return;
    }
    const favorites = this.favorites;
    // On the screen a failed read becomes a refresh button. The AVSession
    // toggle command still waits for an in-flight read of its exact asset.
    if (!assetId && this.trackFavorite?.issue) {
      if (this.trackFavorite.stale) this.message('音频版本已更新，请从专辑页重新播放');
      else {
        this.message(this.trackFavorite.issue);
        this.followTrack(true);
      }
      return;
    }
    const id = assetId ?? this.trackFavorite?.assetId;
    if (!favorites || !id || this.closing) return;
    try {
      const added = await favorites.toggle(id);
      if (this.favorites === favorites && added !== undefined && id === favorites.current?.assetId) {
        this.message(added ? '已收藏本集' : '已取消收藏本集');
      }
    } catch (e) {
      if (this.favorites === favorites && id === favorites.current?.assetId) this.message(explain(e as Error));
    }
  }

  preselect(profile: Profile): void {
    this.reconnectProfile = true;
    this.loginOrigin = profile.origin;
    this.loginCA = profile.localCA;
    this.loginName = profile.account.username;
    this.loginKey++;
  }

  async switchTo(profile: Profile): Promise<void> {
    if (this.busy || this.closing || this.client?.owner === ownerKey(profile)) return;
    if (this.askLocal(profile.origin, () => this.run(() => this.switchTo(profile)))) return;
    const lifecycle = this.lifecycle;
    this.busy = true;
    try {
      const site = this.publicSite(profile.origin, profile.localCA);
      const api = await site.restore(profile);
      if (this.closing || lifecycle !== this.lifecycle) return;
      if (this.client) await this.leave(false);
      if (this.closing || lifecycle !== this.lifecycle) return;
      if (api) this.attach(api, profile);
      else this.preselect(profile);
    } finally {
      this.busy = false;
    }
  }

  async remove(profile: Profile): Promise<void> {
    if (this.busy || this.closing) return;
    this.busy = true;
    try {
      const key = ownerKey(profile);
      if (this.client?.owner === key) await this.leave(true);
      await this.vault.remove(key);
      this.db?.remove(DEVICE, 'profiles', key);
      this.db?.removeBox(key, 'homePreview');
      if (this.db) clearCovers(this.db, key);
      if (!this.client && this.loginOrigin === profile.origin && this.loginName === profile.account.username) {
        this.loginOrigin = '';
        this.loginCA = undefined;
        this.loginName = '';
        this.loginKey++;
      }
      this.readProfiles();
      this.readLogins();
      if (localHttp(profile.origin) && !this.profiles.some((p: Profile) => p.origin === profile.origin)) {
        this.enableLocal().access.revoke(profile.origin);
      }
      if (this.panel === 'removeProfile') this.panel = '';
      this.message('已移除本机账号记录');
    } catch (e) {
      this.message(explain(e as Error));
    } finally {
      this.busy = false;
    }
  }

  async refreshIdentity(site?: Site): Promise<void> {
    const client = this.client;
    if (!client || this.closing) return;
    const id = ++this.identityRead;
    const current = site ?? await client.site();
    if (this.client !== client || this.closing || this.identityRead !== id) return;
    this.player?.updateSite(current);
    if (this.profile) {
      const prior = this.profile;
      this.profile = { origin: prior.origin, userId: prior.userId, deviceId: prior.deviceId,
        localCA: prior.localCA, account: prior.account, updated: prior.updated, site: current };
      this.books?.updateProfile(this.profile);
      this.reportPresence();
      if (prior.site.track_favorites !== current.track_favorites) this.followTrack();
    }
    if (current.web_download === false || current.maintenance) this.clearGrants();
    if (current.web_playback === false && this.audio.book && this.audio.mode !== 'offline') {
      await this.player?.stop();
      if (client === this.client) this.message('站点已关闭在线播放');
    }
    const profile = await client.profile(current);
    if (this.client !== client || this.closing || this.identityRead !== id) return;
    if (this.profile?.localCA) profile.localCA = this.profile.localCA;
    this.profile = profile;
    this.books?.updateProfile(profile);
    this.remember(profile);
  }

  updateAvatar(client: Client, avatar?: string): void {
    if (this.client !== client || !this.profile || this.closing) return;
    this.identityRead++;
    const profile = JSON.parse(JSON.stringify(this.profile)) as Profile;
    profile.account.avatar_id = avatar;
    this.profile = profile;
    this.books?.updateProfile(profile);
    this.remember(profile);
  }

  private resetNavigation(): void {
    this.cancelLocal();
    this.sheetBack = undefined;
    this.routes = [];
    this.tab = 0;
    this.shelf = 0;
    this.expanded = false;
    this.panel = '';
    this.editingBook = undefined;
    this.sharePosition = undefined;
    this.selectedTrack = '';
    this.editingMark = undefined;
    this.editingAt = undefined;
    this.toast = '';
    this.bars();
  }

  leave(logout: boolean, keepActive: boolean = false): Promise<void> {
    if (this.detaching) return this.detaching;
    this.closing = true;
    this.updateLight();
    this.identityRead++;
    this.detaching = this.releaseAccount(logout, keepActive).finally(() => {
      this.closing = false;
      this.detaching = undefined;
    });
    return this.detaching;
  }

  private async releaseAccount(logout: boolean, keepActive: boolean): Promise<void> {
    const client = this.client;
    if (client) client.onExpired = undefined;
    const idle = this.presence?.close(!logout && this.connected);
    this.presence = undefined;
    if (!keepActive) this.cards?.clear(client?.owner ?? '');
    this.skips?.close();
    this.skips = undefined;
    this.pendingSkips = 0;
    this.favorites?.close();
    this.favorites = undefined;
    this.trackFavorite = undefined;
    this.copyBatch?.close();
    this.copyBatch = undefined;
    this.batch = undefined;
    try {
      const paused = this.downloads?.stop().catch(() => {});
      await this.player?.stop().catch(() => {});
      await this.controls?.close().catch(() => {});
      await paused;
      if (logout || keepActive) await this.sync?.flush().catch(() => {});
    } finally {
      this.downloads = undefined;
      this.copies = [];
      this.clearGrants();
      this.checkingFile = false;
      this.sync?.stop();
      this.player = undefined;
      this.output = undefined;
      this.controls = undefined;
      this.sync = undefined;
      if (keepActive && client && this.cards) {
        try {
          this.cards.show(client.owner, emptyPlayer(), this.journal?.history(1)[0],
            this.prefs.privateWidget, this.p.dark, this.p.primary);
        } catch { this.cards.clear(client.owner); }
      }
      this.journal = undefined;
      this.art?.close(keepActive);
      this.coverBytes = 0;
      this.art = undefined;
      this.books?.close(keepActive);
      this.books = undefined;
      this.client = undefined;
      this.profile = undefined;
      if (!keepActive && this.context) this.readPrefs();
      this.audio = emptyPlayer();
      this.individualSpeed = undefined;
      this.sleepRecord = undefined;
      this.incoming = undefined;
      this.waiting = '';
      this.rememberSleep = true;
      this.reconnectProfile = false;
      this.loginOrigin = '';
      this.loginCA = undefined;
      this.loginName = '';
      this.loginError = '';
      this.pending = 0;
      this.finishes = [];
      this.syncBusy = false;
      this.resetNavigation();
      if (!keepActive) {
        try { this.db?.remove(DEVICE, 'settings', 'active'); } catch {
          this.loginError = '未能清除上次登录记录，请检查本机存储空间';
        }
      }
      try {
        await idle;
        await client?.disconnect(logout);
      } catch (e) {
        this.loginError = explain(e as Error);
      }
      if (!keepActive) this.readLogins();
    }
  }

  get visible(): boolean {
    return this.foreground && !this.closing;
  }

  get verticalFold(): boolean {
    return !!this.fold?.vertical && this.fold.start >= 260 && this.width - this.fold.start - this.fold.gap >= 260;
  }

  get tabletop(): boolean {
    return !!this.fold && !this.fold.vertical && this.fold.start >= this.top + 192 &&
      this.height - this.bottom - this.fold.start - this.fold.gap >= 190;
  }

  get foldBeside(): boolean {
    return this.verticalFold && this.fold!.start >= 315 && this.width - this.fold!.start - this.fold!.gap >= 315;
  }

  get sideAllowed(): boolean {
    if (!this.profile || !this.prefs.sidePlayer || this.tabletop ||
      (this.verticalFold ? !this.foldBeside : this.width < 830 || this.height < 430)) return false;
    const top = this.routes[this.routes.length - 1]?.name;
    return !top || ['find', 'entity', 'collection', 'audioFavorites', 'history', 'marks', 'downloads'].includes(top);
  }

  get beside(): boolean {
    return this.sideAllowed && (!!this.audio.book || this.audio.loading || !!this.audio.error);
  }

  get sideGap(): number { return this.foldBeside ? this.fold!.gap + 16 : 1; }

  get sideWidth(): number {
    if (this.foldBeside) return this.width - this.fold!.start - this.fold!.gap - 8;
    return Math.min(465, Math.max(328, Math.round(this.width * 0.4)));
  }

  get contentWidth(): number {
    return this.beside ? this.width - this.sideWidth - this.sideGap : this.width;
  }

  background(): void {
    this.foreground = false;
    this.reportPresence();
    this.updateLight();
    if (this.panel === 'newRelease' && !this.savingUpdate) this.panel = '';
    this.sync?.flush().catch(() => {});
  }

  resume(): void {
    if (this.foreground) return;
    this.foreground = true;
    this.insets();
    this.cards?.refresh();
    const moving = this.systemMotion;
    this.readNotifications();
    this.readMotion();
    if (moving !== this.systemMotion) this.appearance();
    this.updateLight();
    this.localNetwork?.refresh();
    this.connected = this.stationNetwork() !== 'offline';
    this.lastNetworkCheck = Date.now();
    this.check(true);
    this.refreshConnection();
    this.pulse();
  }

  private refreshConnection(): void {
    const epoch = ++this.foregroundId;
    this.checkAt = 0;
    this.ensureShelf();
    if (this.connected && this.pendingSkips) this.skips?.flush().catch(() => {});
    this.followTrack(true);
    if (!this.connected) return;
    const books = this.books;
    const client = this.client;
    if (client && books) {
      const samples = new Map<string, string>();
      this.grants.forEach((grant: DownloadGrant, item: string) => {
        if (!samples.has(grant.library)) samples.set(grant.library, item);
      });
      this.clearGrants();
      this.run(async () => {
        await this.refreshIdentity();
        if (client !== this.client || !this.profile || !this.visible || epoch !== this.foregroundId) return;
        this.player?.refreshPaused();
        books.refreshHome();
        books.notifications();
        if (!books.libraries.length) books.loadLibraries().catch(() => {});
        // One previously permitted title per library is sufficient to restore
        // the download center. Mounted detail pages reload their own titles.
        for (const item of Array.from(samples.values())) {
          if (client !== this.client || !this.visible || !this.connected || epoch !== this.foregroundId ||
            this.profile?.site.web_download === false || this.profile?.site.maintenance) return;
          if (!this.routes.some((route: Route) => route.name === 'detail' && route.arg === item)) {
            await this.detail(item).catch(() => {});
          }
        }
      });
    }
  }

  shutdown(): Promise<void> {
    if (this.destroying) return this.destroying;
    this.lifecycle++;
    this.checking = false;
    clearInterval(this.timer);
    clearTimeout(this.notice);
    this.foreground = false;
    try { this.mainWindow?.off('avoidAreaChange', this.foldListener); } catch {}
    try { this.mainWindow?.off('windowSizeChange', this.foldListener); } catch {}
    if (this.followsFold) {
      try { display.off('foldStatusChange', this.foldListener); } catch {}
      try { this.mainWindow?.off('windowRectChange', this.foldListener); } catch {}
      this.followsFold = false;
    }
    this.fold = undefined;
    this.mainWindow = undefined;
    this.destroying = this.leave(false, true).finally(async () => {
      await this.cards?.close().catch(() => {});
      this.cards = undefined;
      this.loop.destroy();
      this.network.local = undefined;
      this.localNetwork?.close();
      this.localNetwork = undefined;
      this.prompted = '';
      this.localCandidate = '';
      this.credentialRead++;
      this.signedProfiles = new Set();
      this.profiles = [];
      this.context = undefined;
      this.loginBack = undefined;
      await this.db?.close?.().catch(() => {});
      this.db = undefined;
      this.destroying = undefined;
    });
    return this.destroying;
  }

  private reportPresence(): void {
    if (this.closing) return;
    this.presence?.update(this.connected && this.profile?.site.presence_state === true, this.foreground,
      this.audio.playing && !this.audio.loading && !this.audio.error);
  }

  private pulse(): void {
    if (this.closing) return;
    const downloads = this.downloads;
    const watching = this.foreground || this.audio.playing;
    if (this.localNetwork && watching) {
      this.localNetwork.refresh();
      const origin = this.profile?.origin;
      if (this.foreground && origin && this.localPaused && this.localCandidate && !this.panel && !this.busy &&
        !this.expanded && !this.routes.length && this.prompted !== origin + '/' + this.localCandidate) this.askLocal(origin);
    }
    if (this.client && watching && (this.copies.length > 0 || Date.now() - this.lastNetworkCheck >= 3000)) {
      this.lastNetworkCheck = Date.now();
      const next = this.stationNetwork() !== 'offline';
      const prior = this.connected;
      this.connected = next;
      const top = this.routes[this.routes.length - 1]?.name;
      if (this.foreground && (top === 'settings' || top === 'connection')) this.readNetwork();
      if (prior && !next) this.ensureShelf();
      if (prior !== next && (!next || !this.visible)) this.followTrack(true);
      if (next && !prior) {
        this.checkAt = 0;
        this.lastAttempt = Date.now();
        this.sync?.flush().catch(() => {});
        this.books?.notes.flush().catch(() => {});
        if (this.pendingSkips) this.skips?.flush().catch(() => {});
        if (this.visible) this.refreshConnection();
      }
    }
    if (downloads && watching && this.copies.length > 0) {
      this.waiting = downloads.waiting();
      if (this.copies.some((v: Download) => v.status === 'queued')) downloads.run();
      const book = this.audio.book;
      if (this.connected && book && this.audio.mode === 'offline' && !this.checkingFile && Date.now() >= this.checkAt) {
        this.checkAt = Date.now() + 600000;
        this.checkingFile = true;
        downloads.review(book.item_id).catch(() => {}).finally(() => {
          if (this.downloads === downloads) this.checkingFile = false;
        });
      }
    }
    this.player?.pulse();
    this.reportPresence();
    if (this.audio.timerAt > 0) this.seconds = Math.max(0, Math.ceil((this.audio.timerAt - Date.now()) / 1000));
    if (this.foreground && this.connected && Date.now() > this.lastAttempt + 30000 && !this.audio.playing && this.sync) {
      this.lastAttempt = Date.now();
      this.books?.notes.flush().catch(() => {});
      if (this.pendingSkips) this.skips?.flush().catch(() => {});
      this.sync.flush().catch(() => {});
    }
  }

  receive(link: BookLink): void {
    if (this.closing || this.busy) {
      this.message('正在切换账号，请稍后重新打开链接');
      return;
    }
    if (link.origin === this.profile?.origin) {
      this.incoming = undefined;
      this.go('detail', link.item, '', link);
    } else {
      this.incoming = link;
      this.panel = 'sharedSite';
    }
  }

  async acceptSite(): Promise<void> {
    const link = this.incoming;
    if (!link || this.busy || this.closing) return;
    this.panel = '';
    if (this.client) await this.leave(false);
    this.incoming = link;
    this.loginOrigin = link.origin;
    this.loginCA = undefined;
    this.loginName = '';
    this.loginKey++;
  }

  go(name: PageName, arg: string = '', label: string = '', shared?: BookLink): void {
    const route = new Route(name, arg, label, ++this.routeId);
    route.shared = shared;
    route.returnToPlayer = this.expanded;
    this.panel = '';
    this.expanded = false;
    this.routes.push(route);
    this.bars();
  }

  select(index: number, shelf: number = 0): void {
    if (index === 2) {
      this.expand(true);
      return;
    }
    if (this.tab === index && !this.routes.length && !this.panel && !this.expanded && (index !== 3 || shelf === this.shelf)) {
      this.reselected++;
      return;
    }
    this.routes = [];
    this.tab = index;
    if (index === 3) this.shelf = shelf;
    this.panel = '';
    this.expanded = false;
    this.bars();
  }

  back(): boolean {
    if (this.busy || this.closing) return true;
    if (this.panel) {
      if (this.sheetBack?.()) return true;
      if (this.panel === 'newRelease') this.later();
      if (this.panel === 'localHttp') this.cancelLocal();
      if (this.panel === 'sharedSite') this.incoming = undefined;
      if (this.panel === 'reviewCopies' || this.panel === 'organizeCopies') this.copyBatch?.reset();
      this.panel = '';
    }
    else if (this.expanded) this.expanded = false;
    else if (this.routes.length) {
      const route = this.routes.pop();
      if (route?.returnToPlayer && this.audio.book) this.expanded = true;
    }
    else if (!this.profile && this.loginBack?.()) return true;
    else if (this.profile && this.tab !== 0) this.tab = 0;
    else return false;
    this.bars();
    return true;
  }

  lead(): Book | undefined {
    const data = this.books;
    if (this.audio.book) return this.audio.book;
    if (!this.connected || data?.usingCopies) {
      return offlineTitles(this.copies, data?.history ?? []).find(book => !data?.library || book.library_id === data.library);
    }
    if (data?.denied) return undefined;
    const suggestion = this.tab === 1 ? data?.featured : undefined;
    return data?.continued[0] ?? suggestion ?? data?.home?.recently_added?.find(book =>
      book.card?.has_audio !== false && (!book.availability || book.availability === 'available'));
  }

  expand(start: boolean): void {
    const lead = this.lead();
    if (!lead && !this.audio.error && !this.player?.requestedItem) {
      this.go('find');
      return;
    }
    this.panel = '';
    this.expanded = true;
    this.bars();
    if (!this.audio.book && lead && !this.audio.error && !this.player?.requestedItem) {
      this.player?.open(lead.item_id, undefined, start);
    } else if (start && !this.audio.playing && !this.audio.loading) this.player?.play();
  }

  play(book: Book, at?: number, chapterStart: boolean = false): void {
    this.panel = '';
    this.expanded = this.expanded || !this.sideAllowed;
    this.bars();
    if (this.audio.book?.item_id === book.item_id && !this.audio.error && this.audio.message !== '已听完' &&
      (at === undefined || book.media_version_id === this.audio.book.media_version_id)) {
      if (at !== undefined && chapterStart) this.player?.seekChapter(at);
      else if (at !== undefined) this.player?.seek(at);
      this.player?.play();
    } else this.player?.open(book.item_id, at, true, undefined, at !== undefined ? book.media_version_id : undefined, chapterStart);
  }

  playQueue(items: QueueItem[], index: number, title: string = '收藏连播', exact: boolean = false): void {
    if (!items.length) return;
    this.panel = '';
    this.expanded = this.expanded || !this.sideAllowed;
    this.bars();
    this.player?.playQueue(items, index, title, exact);
  }

  get mayDownload(): boolean {
    return this.connected && !!this.profile && this.profile.site.web_download !== false &&
      !this.profile.site.maintenance && this.grants.size > 0;
  }

  get showDownloads(): boolean {
    return this.mayDownload || this.copies.length > 0 || !!this.batch;
  }

  private clearGrants(): void {
    this.grants.clear();
    this.latestGrant.clear();
    this.denials.clear();
    this.ensureShelf();
  }

  private ensureShelf(): void {
    if (!this.showDownloads && this.shelf === 3) this.shelf = 0;
  }

  private revoke(item: string, library: string, request: number): void {
    this.grants.delete(item);
    if (library) {
      this.denials.set(library, Math.max(this.denials.get(library) ?? 0, request));
      this.grants.forEach((v: DownloadGrant, key: string) => {
        if (v.library === library) this.grants.delete(key);
      });
    }
    this.ensureShelf();
  }

  // A late detail request must not restore controls for a different account,
  // a previous foreground period, or a library with a newer denial.
  async detail(item: string, signal?: Cancellation): Promise<Book> {
    const client = this.client;
    if (!client) throw new Error('请先登录');
    const serial = ++this.grantSerial;
    const epoch = this.foregroundId;
    this.latestGrant.set(item, serial);
    const current = (): boolean => this.client === client && this.visible && epoch === this.foregroundId &&
      !signal?.stopped && this.latestGrant.get(item) === serial;
    try {
      const book = await client.get<Book>('items/' + safeId(item), signal);
      if (book.item_id !== item || !book.title) throw new Error('书目信息不匹配');
      if (current()) this.grant(book, serial);
      return book;
    } catch (e) {
      if (current() && e instanceof ApiError && [401, 403, 404, 410].includes(e.status)) {
        this.revoke(item, this.grants.get(item)?.library ?? '', serial);
      }
      throw e as Error;
    } finally {
      if (this.latestGrant.get(item) === serial) this.latestGrant.delete(item);
    }
  }

  grant(book: Book, request: number = ++this.grantSerial): void {
    if (!this.profile || !this.visible || !this.connected) return;
    const library = book.library_id ?? '';
    if (request < (this.denials.get(library) ?? 0)) return;
    if (canDownload(this.profile.site, book)) {
      this.grants.set(book.item_id, { library: library, version: book.media_version_id! });
    } else {
      this.revoke(book.item_id, book.permissions?.download === false && book.availability === 'available' ? library : '', request);
    }
  }

  allowed(book: Book): boolean {
    return !!this.profile && this.connected && canDownload(this.profile.site, book) &&
      permitted(this.grants, book);
  }

  local(item: string): Download | undefined {
    return this.copies.find((v: Download) => v.item.item_id === item);
  }

  playableCopy(book: Book): boolean {
    const row = this.local(book.item_id);
    return !!row && validCopy(row) && row.version === book.media_version_id;
  }

  download(book: Book): void {
    if (this.local(book.item_id)) {
      this.go('downloads');
    } else if (this.allowed(book)) {
      this.bookPanel(book, 'download');
    }
  }

  listenLocal(item: string): void {
    this.panel = '';
    this.expanded = this.expanded || !this.sideAllowed;
    this.bars();
    this.player?.open(item, undefined, true, 'offline');
  }

  bookPanel(book: Book, panel: PanelName = 'book', track: string = '', position?: number): void {
    this.sharePosition = position;
    this.editingBook = book;
    this.selectedTrack = track;
    this.panel = panel;
  }

  favorite(book: Book): void {
    const books = this.books;
    if (books) this.run(async () => {
      const added = await books.toggle(book);
      if (this.books === books) this.message(added ? '已收藏专辑' : '已取消收藏');
    });
  }

  mark(book: Book, point: Point, edit?: Bookmark): void {
    this.editingBook = book;
    this.editingAt = point;
    this.editingMark = edit;
    this.panel = 'mark';
  }

  async saveMark(note: string, remove: boolean = false): Promise<void> {
    const book = this.editingBook;
    const books = this.books;
    if (!book || !books || !this.editingAt) return;
    const key = books.notes.edit(book, this.editingAt, remove ? null : note, this.editingMark);
    this.panel = '';
    this.message(remove ? '已删除书签' : '书签已保存');
    if (!this.connected) return;
    try {
      await books.notes.flush();
      if (this.books === books && books.notes.get(key)?.issue) this.message('书签未同步，请在书签汇总中处理');
    } catch {
      if (this.books === books) this.message('已保存到本机，联网后继续同步');
    }
  }

  async complete(book: Book, finished: boolean, expected?: number): Promise<void> {
    const sync = this.sync;
    if (!sync || !this.connected) throw new Error('请联网后再更新听完标记');
    try {
      await sync.complete(book.item_id, finished, randomId(), expected);
    } catch (e) {
      if (sync === this.sync && e instanceof ApiError && e.status === 409) {
        await this.books?.loadCompletion(book.item_id).catch(() => {});
        throw new Error('听完标记已变化，请核对后重试');
      }
      throw e as Error;
    }
  }
}

export const r: Reader = new Reader();

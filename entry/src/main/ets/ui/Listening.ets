import { Book, Chapter, Bookmark, Track, people } from '../core/Models';
import { clock, clamp, percent } from '../core/Timeline';
import { NowPlaying } from '../core/Player';
import { explain, safeId } from '../core/Site';
import { r } from '../model/Reader';
import { action, alpha, Backdrop, Glass, glyph } from './Theme';
import { effectLabel } from '../core/AudioSettings';
import { Cover, coverTint } from './Cover';
import { hint, link, loading, progressLine } from './Common';
import { Chapters } from './Chapters';
import { QueueDirectory } from './Queue';
import { PanelName } from '../core/Navigation';

interface JacketArgs {
  book: Book;
}

interface SeekBarArgs {
  c: Chapter;
}

interface ToolArgs {
  label: string;
  name: PanelName;
  icon: Resource;
  enabled?: boolean;
  activeIcon?: Resource;
  value?: string;
}

interface ControlsArgs {
  c: Chapter;
}

interface BodyArgs {
  book: Book;
  chapter: Chapter;
}

interface TrackMarks {
  media_version_id?: string;
  track_ids: string[];
}

@ComponentV2
export struct ListeningPage {
  @Param @Require state: NowPlaying;
  @Param embedded: boolean = false;
  @Local preview: number = -1;
  @Local span: number = 0;
  @Local controlsWidth: number = 360;
  @Local ink: string = '';
  @Local favorites: string[] = [];
  @Local marks: Bookmark[] = [];
  @Local saving: boolean = false;
  @Local feedback: string = '';
  private request = 0;
  private favoriteRead = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.update();
  }

  aboutToDisappear(): void {
    this.request++;
    this.favoriteRead++;
    clearTimeout(this.timer);
  }

  @Computed
  get current(): string {
    return (this.state.book?.item_id ?? '') + '/' + (this.state.book?.media_version_id ?? '') + '/' + r.foregroundId;
  }

  @Computed
  get notesVersion(): number { return r.books?.marksSignal ?? 0; }

  @Monitor('notesVersion')
  changedMarks(): void {
    const item = this.state.book?.item_id;
    if (item && r.books) this.marks = r.books.notes.marks(item);
  }

  @Monitor('current')
  update(): void {
    const id = ++this.request;
    const read = ++this.favoriteRead;
    const book = this.state.book;
    this.favorites = [];
    this.marks = [];
    this.preview = -1;
    if (!book) return;
    this.ink = coverTint(book.title);
    this.loadMarks(book, id);
    if (r.connected && r.profile?.site.track_favorites) {
      r.client?.get<TrackMarks>('me/track-favorites/' + safeId(book.item_id)).then((value: TrackMarks) => {
        if (read === this.favoriteRead && value.media_version_id === book.media_version_id) {
          this.favorites = value.track_ids ?? [];
        }
      }).catch(() => {});
    }
  }

  private async loadMarks(book: Book, id: number): Promise<void> {
    try {
      const marks = await r.books?.marks(book);
      if (id === this.request) this.marks = marks ?? [];
    } catch {}
  }

  private track(): Track | undefined {
    return r.player?.clock?.track(this.state.position);
  }

  private async toggleTrack(): Promise<void> {
    const track = this.track();
    const item = this.state.book;
    const books = r.books;
    if (!track || !item || !books || this.saving) return;
    if (!r.connected) {
      r.message('联网后可收藏音频');
      return;
    }
    const request = this.request;
    const id = track.track_id;
    const added = !this.favorites.includes(id);
    this.saving = true;
    try {
      await r.client!.json<Object>(added ? 'PUT' : 'DELETE', 'me/track-favorites/' +
        safeId(item.item_id) + '/' + safeId(id));
      if (r.books !== books) return;
      books.trackSignal++;
      if (this.request !== request) return;
      this.favoriteRead++;
      this.favorites = added ? this.favorites.concat([id]) : this.favorites.filter((t: string) => t !== id);
      r.message(added ? '已收藏本集' : '已取消收藏本集');
    } catch (e) {
      if (r.books === books && request === this.request) r.message(explain(e as Error));
    } finally {
      this.saving = false;
    }
  }

  private jump(forward: boolean): void {
    const seconds = forward ? r.prefs.forward : r.prefs.back;
    this.feedback = (forward ? '快进 ' : '后退 ') + seconds + ' 秒';
    clearTimeout(this.timer);
    this.timer = setTimeout(() => { this.feedback = ''; }, 820);
    r.player?.jump(forward);
  }

  private heading(): string {
    if (this.state.error) return '播放遇到问题';
    if (this.state.message) return this.state.message;
    const book = this.state.book;
    if (!book) return '播放器';
    if (this.state.mode === 'offline') return (this.state.localOnly ? '仅本机 · ' : '离线 · ') + book.title;
    if (this.state.chapter?.title !== book.title) return book.title;
    return this.state.playing ? '正在收听' : '已暂停';
  }

  private get compact(): boolean {
    return this.embedded || r.height - r.top - r.bottom < 670;
  }

  private get shortPanel(): boolean {
    const usable = r.height - r.top - r.bottom;
    return this.embedded ? usable < 500 : (this.landscape && usable < 380 || !this.landscape && usable < 590);
  }

  private get landscape(): boolean {
    return r.width > r.height || r.width >= 760;
  }

  private get side(): number {
    const available = r.height - r.top - r.bottom - 60;
    if (this.landscape) return Math.min(r.width * 0.36, available * 0.87, 380);
    const extra = (r.width < 312 ? 48 : 0) + (this.state.error ? 63 : 0) +
      (this.state.timerEnd || this.state.timerAt || this.state.timerItems ? 32 : 0) +
      (this.state.repeatA >= 0 ? 36 : 0);
    return Math.max(105, Math.min(r.width * 0.68, available * 0.46, available - (this.compact ? 342 : 390) - extra, 370));
  }

  @Builder
  header() {
    Row() {
      Stack() {
        action({ icon: $r('app.media.ic_keyboard_arrow_down'), label: '收起播放器', color: r.pp.ink, tap: () => r.back(), size: 26 })
      }.width(48).height(48).attributeModifier(new Glass(r.pp, 24))
      Column({ space: 6 }) {
        if (r.pp.glass) {
          Row().width(31).height(4).borderRadius(3).backgroundColor(alpha(r.pp.ink, 0.32))
        }
        Text(this.heading()).fontSize(r.pp.glass ? 14 : 16).fontWeight(600).fontColor(r.pp.ink)
          .textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).padding({ top: 6, bottom: 6, left: 6, right: 6 }).onClick(() => {
        if (this.state.book) r.go('detail', this.state.book.item_id);
      })
      if (r.profile?.site.track_favorites && this.state.book) {
        Stack() {
          action({ icon: this.favorites.includes(this.track()?.track_id ?? '') ? $r('app.media.ic_favorite_filled') :
            $r('app.media.ic_favorite'), label: '收藏当前单集', color: r.pp.primary, tap: () => this.toggleTrack() })
        }.width(48).height(48).attributeModifier(new Glass(r.pp, 24))
      } else { Row().width(48) }
    }.width('100%').height(60).padding({ left: 16, right: 16 })
      .gesture(PanGesture({ direction: PanDirection.Down, distance: 16 }).onActionEnd(() => r.back()))
  }

  @Builder
  jacket($$: JacketArgs) {
    Stack() {
      Cover({ book: $$.book, large: true, radius: 21, onInk: (color: string) => { this.ink = color; } })
        .width('100%').height('100%')
      if (r.prefs.bedtime) {
        Row().width('100%').height('100%').borderRadius(21).backgroundColor('#73000000')
      }
      if (this.feedback) {
        Text(this.feedback).fontColor('#FFFFFF').fontSize(15).fontWeight(600)
          .padding({ top: 11, bottom: 11, left: 18, right: 18 }).borderRadius(28).backgroundColor('#AD000000')
      }
    }.width(this.side).height(this.side).padding(r.pp.glass ? 6 : 0)
      .attributeModifier(new Glass(r.pp, 29, r.pp.clear ? '#72FFFFFF' : r.pp.surface))
      .scale({ x: this.state.playing || !r.pp.move ? 1 : 0.925, y: this.state.playing || !r.pp.move ? 1 : 0.925 })
      .animation({ duration: r.pp.move ? 290 : 0, curve: Curve.EaseOut })
      .accessibilityText($$.book.title + '封面')
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false }).onAction(() => {
          if (!r.prefs.gestures) return;
          const at = r.player?.clock?.point(this.state.position);
          if (at) r.mark($$.book, at);
        }),
        TapGesture({ count: 2 }).onAction((e: GestureEvent) => {
          if (!r.prefs.gestures) return;
          const x = e.fingerList[0]?.localX ?? this.side / 2;
          if (x < this.side * 0.42) this.jump(false);
          else if (x > this.side * 0.58) this.jump(true);
          else r.player?.toggle();
        })
      ))
  }

  private at(c: Chapter): number {
    return this.preview < 0 ? this.state.position : c.start_ms +
      Math.round(this.preview * (c.end_ms - c.start_ms));
  }

  private ratio(c: Chapter): number {
    return clamp((this.at(c) - c.start_ms) / (c.end_ms - c.start_ms), 0, 1);
  }

  private detail(c: Chapter): string {
    if (this.state.singleTrack) {
      return '第 ' + (this.state.queueIndex + 1) + ' / ' + this.state.queueSize + ' 条  ·  已听 ' +
        percent(this.at(c) - c.start_ms, c.end_ms - c.start_ms);
    }
    const prefix = this.state.total <= 1 ? '' : this.state.index < 0 ? '全 ' + this.state.total + ' 章  ·  ' :
      '第 ' + (this.state.index + 1) + ' / ' + this.state.total + ' 章  ·  ';
    return prefix + '已听 ' + percent(this.at(c), this.state.duration);
  }

  @Builder
  seekBar($$: SeekBarArgs) {
    Stack({ alignContent: Alignment.Start }) {
      Row().height(7).width('100%').backgroundColor(alpha(r.pp.primary, 0.24)).borderRadius(6)
      Row().height(7).width(this.span * this.ratio($$.c)).backgroundColor(r.pp.primary).borderRadius(6)
      ForEach(this.marks.filter((m: Bookmark) => m.position.book_ms >= $$.c.start_ms && m.position.book_ms < $$.c.end_ms &&
        m.position.media_version_id === this.state.book?.media_version_id), (m: Bookmark) => {
        Circle().width(5).height(5).fill(r.pp.onPrimary)
          .translate({ x: (this.span - 5) * (m.position.book_ms - $$.c.start_ms) / ($$.c.end_ms - $$.c.start_ms) })
      }, (m: Bookmark) => m.bookmark_id)
      Stack() {
        Row().height(11).width(3).borderRadius(3).backgroundColor(r.pp.primary)
      }.width(28).height(21).attributeModifier(new Glass(r.pp, 16, alpha(r.pp.surface, 0.68), 5))
        .scale({ x: this.preview >= 0 ? 1.22 : 1, y: this.preview >= 0 ? 1.2 : 1 })
        .translate({ x: Math.max(0, this.span - 28) * this.ratio($$.c) })
      Slider({ min: 0, max: 10000, value: this.ratio($$.c) * 10000, step: 1, style: SliderStyle.OutSet })
        .width('100%').height(48).blockSize({ width: 28, height: 21 })
        .opacity(0.001).accessibilityText('本章播放进度 ' + clock(this.at($$.c) - $$.c.start_ms))
        .onChange((value: number, mode: SliderChangeMode) => {
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            const at = Math.min($$.c.end_ms - 1, $$.c.start_ms +
              Math.floor(($$.c.end_ms - $$.c.start_ms) * value / 10000));
            if (at !== undefined) r.player?.seek(at);
            this.preview = -1;
          } else this.preview = value / 10000;
        })
    }.width('100%').height(this.shortPanel ? 40 : 48).onAreaChange((_old: Area, area: Area) => { this.span = Number(area.width); })
    Row() {
      Text(clock(this.at($$.c) - $$.c.start_ms)).fontSize(13).fontColor(r.pp.muted)
      Blank()
      Text(this.state.singleTrack ? '本条剩余 ' + clock(($$.c.end_ms - this.at($$.c)) / this.state.speed) :
        r.prefs.remaining ? '全书剩余 ' + clock((this.state.duration - this.at($$.c)) / this.state.speed) :
        '全书 ' + clock(this.state.duration)).fontSize(13).fontColor(r.pp.muted).maxLines(1)
        .onClick(() => r.settings(p => { p.remaining = !p.remaining; }))
      Blank()
      Text(clock($$.c.end_ms - $$.c.start_ms)).fontSize(13).fontColor(r.pp.muted)
    }.width('100%').height(this.shortPanel ? 24 : 32)
  }

  @Builder
  transport() {
    Row() {
      action({ icon: $r('app.media.ic_skip_previous'), label: '上一章', color: r.pp.ink, tap: () => { r.player?.chapter(false); }, size: 26 })
      action({ icon: $r('app.media.ic_fast_rewind'), label: '快退 ' + r.prefs.back + ' 秒', color: r.pp.ink, tap: () => this.jump(false), size: 26 })
      Button({ type: ButtonType.Circle }) {
        Stack() {
          glyph({ icon: this.state.error || this.state.message === '已听完' ? $r('app.media.ic_replay') :
            this.state.requested || this.state.playing ? $r('app.media.ic_pause') : $r('app.media.ic_play_arrow'),
            color: r.pp.onPrimary, size: 34 })
          if (this.state.loading) {
            LoadingProgress().width('92%').height('92%').color(r.pp.onPrimary)
          }
        }
      }.width(this.shortPanel ? 54 : this.compact || r.width < 350 ? 62 : 74).aspectRatio(1).padding(0)
        .backgroundColor(r.pp.primary).linearGradient({ angle: 170, colors: [['#29FFFFFF', 0], ['#00FFFFFF', 0.4],
          ['#00FFFFFF', 0.75], ['#18FFFFFF', 1]] })
        .shadow({ radius: 11, offsetY: 4, color: alpha(r.pp.primary, 0.3) })
        .accessibilityText(this.state.error ? '重试' : this.state.requested || this.state.playing ? '暂停' : '播放')
        .onClick(() => { r.player?.toggle(); })
      action({ icon: $r('app.media.ic_fast_forward'), label: '快进 ' + r.prefs.forward + ' 秒', color: r.pp.ink, tap: () => this.jump(true), size: 26 })
      action({ icon: $r('app.media.ic_skip_next'), label: '下一章', color: r.pp.ink, tap: () => { r.player?.chapter(true); }, size: 26 })
    }.width('100%').justifyContent(FlexAlign.SpaceBetween).margin({ top: this.shortPanel ? 7 : this.compact ? 11 : 22,
      bottom: this.shortPanel ? 7 : this.compact ? 12 : 25 })
  }

  @Builder
  tool($$: ToolArgs) {
    Stack() {
      glyph({ icon: $$.enabled && $$.activeIcon ? $$.activeIcon : $$.icon, color: $$.enabled ? r.pp.primary : r.pp.ink, size: 26 })
      if ($$.enabled) { Circle().width(4).height(4).fill(r.pp.primary).translate({ y: 18 }) }
    }.width(this.controlsWidth >= 288 ? '16.6666%' : this.controlsWidth >= 144 ? '33.3333%' :
      this.controlsWidth >= 96 ? '50%' : '100%').height(48).borderRadius(26)
      .accessibilityText($$.label + ($$.value ? '，' + $$.value : '')).onClick(() => { r.panel = $$.name; })
  }

  @Builder
  controls($$: ControlsArgs) {
    Column() {
      Column() {
        Text($$.c.title || this.state.book?.title).fontColor(r.pp.ink).fontSize(this.compact ? 19 : 22)
          .fontWeight(FontWeight.Bold).maxLines(2).lineHeight(29).textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center).onClick(() => { r.panel = 'chapters'; })
        if (!this.shortPanel || !this.embedded && !this.landscape) {
          Text(this.detail($$.c)).fontColor(r.pp.muted).fontSize(13).lineHeight(21).margin({ top: 7 })
        }
        if (this.state.timerAt || this.state.timerEnd || this.state.timerItems) {
          Text(this.state.timerAt ? '定时 · ' + clock(r.seconds * 1000) :
            this.state.timerItems ? '听完 ' + this.state.timerItems + ' 条后暂停' :
            '听至 ' + clock(this.state.timerEnd) + ' 后暂停').fontColor(r.pp.primary)
            .fontSize(14).padding(5).onClick(() => { r.panel = 'timer'; })
        }
        if (this.state.repeatA >= 0) {
          Text('片段复听  ' + clock(this.state.repeatA) + ' – ' +
            (this.state.repeatB >= 0 ? clock(this.state.repeatB) + ' · ' + this.state.repeatPass + '/' +
              (this.state.repeatCount || '∞') : '设置终点'))
            .fontSize(14).fontColor(r.pp.primary).padding(5).onClick(() => { r.panel = 'repeat'; })
        }
        if (this.state.error) {
          Text(this.state.error).fontSize(14).fontColor(r.pp.danger).maxLines(3).textAlign(TextAlign.Center)
            .padding(5).onClick(() => { r.panel = 'source'; })
        }
        Row().height(this.compact ? 6 : 15)
        this.seekBar({ c: $$.c })
        this.transport()
      }.width('100%').padding({ left: 16, right: 16 })
      Flex({ wrap: FlexWrap.Wrap }) {
        this.tool({ label: '目录', name: 'chapters', icon: $r('app.media.ic_list') })
        this.tool({ label: '倍速', name: 'speed', icon: $r('app.media.ic_speed'), activeIcon: $r('app.media.ic_speed_filled'),
          value: this.state.speed + ' 倍', enabled: this.state.speed !== 1 })
        this.tool({ label: '定时', name: 'timer', icon: $r('app.media.ic_timer'),
          activeIcon: $r('app.media.ic_timer_filled'),
          value: this.state.timerAt ? clock(r.seconds * 1000) : this.state.timerItems ? '剩余 ' + this.state.timerItems + ' 条' :
            this.state.timerEnd ? '听至 ' + clock(this.state.timerEnd) : '关闭',
          enabled: !!(this.state.timerAt || this.state.timerEnd || this.state.timerItems) })
        this.tool({ label: '音效', name: 'sound', icon: $r('app.media.ic_equalizer'),
          activeIcon: $r('app.media.ic_equalizer_filled'),
          value: this.state.soundIssue || effectLabel(r.prefs.effect) + (r.prefs.skipSilence ? ' · 快节奏' : ''),
          enabled: !this.state.soundIssue && (r.prefs.effect !== 'original' || r.prefs.skipSilence) })
        this.tool({ label: '书签', name: 'bookmarks', icon: $r('app.media.ic_bookmarks') })
        this.tool({ label: '更多', name: 'more', icon: $r('app.media.ic_more_horiz') })
      }.width('100%').constraintSize({ maxWidth: 440 }).padding(4).attributeModifier(new Glass(r.pp, 28))
        .onAreaChange((_before: Area, area: Area) => { this.controlsWidth = Number(area.width) - 8; })
    }.width('100%')
  }

  @Builder
  body($$: BodyArgs) {
    if (this.landscape) {
      Row({ space: 26 }) {
        this.jacket({ book: $$.book })
        Scroll() {
          this.controls({ c: $$.chapter })
        }.layoutWeight(1).scrollBar(BarState.Off)
      }.width('100%').layoutWeight(1).padding({ left: 24, right: 24, bottom: 12 })
    } else {
      Scroll() {
        Column() {
          Stack() {
            this.jacket({ book: $$.book })
          }.width('100%').constraintSize({ minHeight: this.side + 30 }).layoutWeight(1)
          this.controls({ c: $$.chapter })
        }.width('100%').constraintSize({ minHeight: r.height - r.top - r.bottom - 60 })
          .padding({ left: 8, right: 8, top: 6, bottom: 14 }).justifyContent(FlexAlign.SpaceBetween)
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
    }
  }

  private get directory(): boolean {
    return r.height - r.top - r.bottom >= 710 && r.prefs.font <= 120 && !this.state.error &&
      this.state.repeatA < 0 && !!r.player?.clock && !r.prefs.bedtime;
  }

  private get panelArt(): number {
    const height = r.height - r.top - r.bottom;
    if (this.shortPanel) return 55;
    return this.directory ? clamp(height * 0.14, 90, Math.min(164, r.sideWidth * 0.31)) :
      clamp(height - 395, 72, Math.min(248, r.sideWidth * 0.7));
  }

  @Builder
  panelBook($$: BodyArgs) {
    if (this.directory || this.panelArt < 145) {
      Row({ space: 13 }) {
        Cover({ book: $$.book, radius: 15 }).width(this.panelArt).height(this.panelArt)
        Column({ space: 5 }) {
          Text($$.book.title).fontSize(19).lineHeight(25).fontWeight(700).fontColor(r.pp.ink)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(people($$.book) || people($$.book, true)).fontSize(14).fontColor(r.pp.muted)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          progressLine({ at: this.state.position, total: this.state.duration, p: r.pp })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').padding(this.shortPanel ? 8 : 11).borderRadius(20).backgroundColor(r.pp.selected)
        .accessibilityGroup(true).onClick(() => r.go('detail', $$.book.item_id))
    } else {
      Cover({ book: $$.book, radius: 21, large: true }).width(this.panelArt).height(this.panelArt)
        .onClick(() => r.go('detail', $$.book.item_id))
      Text($$.book.title).fontSize(14).fontColor(r.pp.muted).margin({ top: 12 })
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    Row().height(this.shortPanel ? 8 : 16)
    this.controls({ c: $$.chapter })
    Row().height(10)
  }

  @Builder
  unavailable() {
    Column() {
      hint({ title: '暂时无法播放', message: this.state.error, icon: $r('app.media.ic_headset_off') })
      link({ label: '重试', tap: () => { r.player?.play(); } })
    }.width('100%')
  }

  @Builder
  sidebar() {
    Column() {
      Row() {
        Text(this.state.message === '已听完' ? '播放完毕' : this.state.playing ? '正在收听' : '播放器')
          .fontSize(17).fontWeight(700).fontColor(r.pp.primary).layoutWeight(1)
        action({ icon: $r('app.media.ic_open_in_full'), label: '展开播放器', color: r.pp.ink, tap: () => r.expand(false) })
        action({ icon: $r('app.media.ic_close'), label: '关闭播放器', color: r.pp.ink, tap: () => { r.player?.stop(); } })
      }.height(this.shortPanel ? 48 : 58).width('100%')
      if (this.state.book && this.state.chapter) {
        if (this.directory) {
          this.panelBook({ book: this.state.book, chapter: this.state.chapter })
          Divider().color(r.p.hairline).margin({ top: 5, bottom: 9 })
          Column() {
            if (this.state.queueSize) {
              QueueDirectory({ current: this.state.queueIndex })
            } else {
              Chapters({ book: this.state.book, time: r.player!.clock!, at: this.state.position,
                inPlayer: true, marks: this.marks })
            }
          }.layoutWeight(1).width('100%')
        } else {
          Scroll() {
            Column() {
              this.panelBook({ book: this.state.book, chapter: this.state.chapter })
            }.width('100%')
          }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        }
      } else if (this.state.error) {
        this.unavailable()
      } else {
        loading({ label: this.state.message || '正在准备音频' })
      }
    }.padding({ top: r.top, bottom: r.bottom + 10, left: 17, right: 17 }).width('100%').height('100%')
      .attributeModifier(new Glass(r.pp, r.pp.glass ? 26 : 0, r.pp.clear ? alpha(r.pp.surface, 0.52) : r.pp.surface))
  }

  @Builder
  fullScreen() {
    Stack() {
      Backdrop({ p: r.pp, wash: r.pp.dark ? 0.4 : 0.62 })
      if (r.pp.clear && !r.pp.night && this.state.book) {
        Column().width('100%').height('100%')
          .linearGradient({ angle: 180, colors: [
            [alpha(this.ink || '#2F5954', r.pp.dark ? 0.31 : 0.19), 0],
            [alpha(this.ink || '#2F5954', 0.12), 0.48], [alpha(r.pp.paper, 0.21), 1]] })
        if (this.state.book!.cover?.url) {
          Cover({ book: this.state.book!, radius: 0, lettering: false }).width(158).height(158)
            .blur(45).scale({ x: r.height / 125, y: r.height / 125 }).opacity(0.23)
            .hitTestBehavior(HitTestMode.None)
        }
      }
      Column() {
        this.header()
        if (this.state.book && this.state.chapter) {
          this.body({ book: this.state.book, chapter: this.state.chapter })
        } else if (this.state.error) {
          this.unavailable()
        } else if (this.state.message === '已暂停') {
          Button('继续播放').backgroundColor(r.pp.primary).fontColor(r.pp.onPrimary).margin(32)
            .onClick(() => { r.player?.play(); })
        } else {
          loading({ label: this.state.message || '正在准备音频' })
          if (this.state.requested) {
            Button('暂停').backgroundColor(r.pp.selected).fontColor(r.pp.primary).margin(12)
              .onClick(() => { r.player?.pause(); })
          }
        }
      }.width('100%').height('100%').constraintSize({ maxWidth: this.landscape ? 1040 : 520 })
        .padding({ top: r.top, bottom: r.bottom })
    }.width('100%').height('100%').backgroundColor(r.pp.paper).clip(true)
      .gesture(PanGesture({ direction: PanDirection.Down, distance: 88 }).onActionEnd(() => r.back()))
  }

  build() {
    if (this.embedded) { this.sidebar() }
    else { this.fullScreen() }
  }
}

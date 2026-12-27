import { TransportSymbol } from './TransportSymbol';
import { JacketLight } from '../core/Jacket';
import { JacketWash } from './JacketWash';
import { SoundBars } from './SoundLight';
import { Book, Chapter, Bookmark, people } from '../core/Models';
import { clock, clamp, percent } from '../core/Timeline';
import { NowPlaying } from '../core/Player';
import { subtitleKey } from '../core/TimedText';
import { r } from '../model/Reader';
import { action, alpha, Backdrop, Glass, glyph } from './Theme';
import { effectLabel } from '../core/AudioSettings';
import { Cover } from './Cover';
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

@ComponentV2
export struct ListeningPage {
  @Param @Require state: NowPlaying;
  @Param embedded: boolean = false;
  @Local preview: number = -1;
  @Local span: number = 0;
  @Local controlsWidth: number = 360;
  @Local controlsHeight: number = 0;
  @Local hasCaptions: boolean = false;
  @Local chapterMarks: Bookmark[] = [];
  @Local dots: Bookmark[] = [];
  private dragChapter = '';
  @Local tones?: JacketLight;
  @Local marks: Bookmark[] = [];
  @Local feedback: string = '';
  private request = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.update();
    this.captionStatus();
  }

  aboutToDisappear(): void {
    this.request++;
    clearTimeout(this.timer);
  }

  @Computed
  get current(): string {
    return (this.state.book?.item_id ?? '') + '/' + (this.state.book?.media_version_id ?? '') + '/' + r.foregroundId;
  }

  @Computed
  get captionTarget(): string {
    const count = r.books?.subtitleLines;
    if (!count || !this.state.book?.media_version_id) return '';
    return this.current + '/' + count + '/' + (r.player?.clock?.track(this.state.position).track_id ?? '');
  }

  @Monitor('captionTarget')
  captionStatus(): void {
    this.hasCaptions = false;
    const book = this.state.book;
    const time = r.player?.clock;
    if (!this.captionTarget || !book || !time || !r.books || !r.client ||
      book.media_version_id !== time.data.media_version_id) return;
    try {
      const id = subtitleKey(book);
      const single = r.db?.read<boolean>(r.client.owner, 'subtitleMode', id);
      this.hasCaptions = r.books.subtitles.has(single ? subtitleKey(book, time.track(this.state.position)) : id);
    } catch {} // The subtitle sheet can still explain any unreadable local copy.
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
    const book = this.state.book;
    this.marks = [];
    this.preview = -1;
    if (!book) return;
    this.tones = undefined;
    this.loadMarks(book, id);
  }

  private async loadMarks(book: Book, id: number): Promise<void> {
    try {
      const marks = await r.books?.marks(book);
      if (id === this.request) this.marks = marks ?? [];
    } catch {}
  }

  private jump(forward: boolean): void {
    if (this.state.error || this.state.message === '已听完') return;
    const seconds = forward ? r.prefs.forward : r.prefs.back;
    this.feedback = (forward ? '快进 ' : '后退 ') + seconds + ' 秒';
    clearTimeout(this.timer);
    this.timer = setTimeout(() => { this.feedback = ''; }, 820);
    r.player?.jump(forward);
  }

  private heading(): string {
    if (this.state.error) return '播放遇到问题';
    if (this.state.loading) return this.state.message || '正在缓冲';
    const book = this.state.book;
    if (!book) return '播放器';
    if (this.state.chapter?.title && this.state.chapter.title !== book.title) return book.title;
    if (this.state.message === '已听完') return '已听完';
    return this.state.playing ? '正在收听' : this.state.requested ? '正在缓冲' : '已暂停';
  }

  private get fontScale(): number {
    return r.prefs.font ? r.prefs.font / 100 : r.context?.config.fontSizeScale ?? 1;
  }

  private get compact(): boolean {
    return this.embedded || r.tabletop || this.fontScale > 1.2 || r.height - r.top - r.bottom < 670;
  }

  private get shortPanel(): boolean {
    const usable = r.height - r.top - r.bottom;
    if (r.tabletop) return r.height - r.bottom - r.fold!.start - r.fold!.gap < 350;
    return this.embedded ? usable < 500 : (this.landscape && usable < 380 || !this.landscape && usable < 590);
  }

  private get split(): boolean {
    return !r.tabletop && (r.width >= 850 || r.verticalFold && r.width >= 540);
  }

  private get landscape(): boolean {
    return this.split || !r.tabletop && r.width > 610 && r.width > r.height;
  }

  private get leftPane(): number {
    return r.verticalFold ? r.fold!.start - 9 : Math.round(Math.min(r.width, 1040) * 0.45);
  }

  private get upperPane(): number {
    return r.tabletop ? r.fold!.start - r.top - 70 : 0;
  }

  private get side(): number {
    const available = r.height - r.top - r.bottom - 60;
    if (r.tabletop) return Math.min(r.width * 0.6, this.upperPane * 0.87, 430);
    if (this.split) return Math.min(this.leftPane * 0.8, available * 0.8, 430);
    if (this.landscape) return Math.min(r.width * 0.34, available * 0.87, 380);
    const extra = (r.width < 312 ? 48 : 0) + (this.state.error ? 63 : 0) +
      (this.state.timerEnd || this.state.timerAt || this.state.timerItems ? 32 : 0) +
      (this.state.repeatA >= 0 ? 36 : 0);
    const panel = this.controlsHeight ? this.controlsHeight + (this.compact ? 47 : 58) :
      (this.compact ? 342 : 390) + extra + Math.max(0, this.fontScale - 1) * 105;
    return Math.max(100, Math.min(r.width * 0.68, available * 0.46, available - panel, 370));
  }

  @Builder
  heart() {
    Stack() {
      if (!r.connected) {
        action({ icon: $r('app.media.ic_favorite'), label: '联网后可以收藏音频', color: r.pp.muted,
          tap: () => r.toggleTrack() })
      } else if (r.trackFavorite?.issue) {
        action({ icon: r.trackFavorite.stale ? $r('app.media.ic_favorite') : $r('app.media.ic_refresh'),
          label: r.trackFavorite.stale ? '音频版本已更新' : '重新读取音频收藏', color: r.pp.muted,
          tap: () => r.toggleTrack() })
      } else if (r.trackFavorite?.saved === undefined) {
        LoadingProgress().width(20).height(20).color(r.pp.muted).accessibilityText('正在读取音频收藏')
      } else {
        action({ icon: r.trackFavorite.saved ? $r('app.media.ic_favorite_filled') : $r('app.media.ic_favorite'),
          liked: r.trackFavorite.saved, label: r.trackFavorite.saved ? '取消收藏音频' : '收藏音频',
          color: r.trackFavorite.saved ? r.pp.primary : r.pp.ink, tap: () => r.toggleTrack() })
      }
    }.width(48).height(48).attributeModifier(new Glass(r.pp, 24))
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
        Row({ space: 5 }) {
          if (this.state.playing && r.pp.clear && !r.prefs.bedtime) { SoundBars({ ink: r.pp.primary }) }
          Text(this.heading()).fontSize(r.pp.glass ? 14 : 16).fontWeight(600).fontColor(r.pp.ink)
            .textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '84%' })
        }.width('100%').justifyContent(FlexAlign.Center)
      }.layoutWeight(1).padding({ top: 6, bottom: 6, left: 6, right: 6 }).onClick(() => {
        if (this.state.book) r.go('detail', this.state.book.item_id);
      })
      if (r.profile?.site.track_favorites && this.state.book && this.state.chapter && !r.player?.selecting) {
        this.heart()
      } else { Row().width(48) }
    }.width('100%').height(60).padding({ left: 16, right: 16 })
      .gesture(PanGesture({ direction: PanDirection.Down, distance: 16 }).onActionEnd(() => r.back()))
  }

  @Builder
  jacket($$: JacketArgs) {
    Stack() {
      Cover({ book: $$.book, large: true, fitted: r.pp.clear, radius: 21,
        onLight: (tones: JacketLight) => { this.tones = tones; } }).width('100%').height('100%')
      if (r.prefs.bedtime) {
        Row().width('100%').height('100%').borderRadius(21).backgroundColor('#73000000')
      }
      if (this.hasCaptions) {
        Stack() {
          action({ icon: $r('app.media.ic_subtitles'), color: '#FFFFFF', label: '打开字幕跟读', size: 22,
            tap: () => r.go('captions', $$.book.item_id, $$.book.title) })
        }.width(46).height(46).borderRadius(24).backgroundColor('#99000000')
          .translate({ x: this.side * 0.5 - 30, y: this.side * 0.5 - 30 })
      }
      if (this.feedback) {
        Text(this.feedback).fontColor('#FFFFFF').fontSize(15).fontWeight(600)
          .padding({ top: 11, bottom: 11, left: 18, right: 18 }).borderRadius(28).backgroundColor('#AD000000')
      }
    }.width(this.side).height(this.side)
      .scale({ x: this.state.playing || !r.pp.move ? 1 : 0.925, y: this.state.playing || !r.pp.move ? 1 : 0.925 })
      .animation({ duration: r.pp.move ? 290 : 0, curve: Curve.EaseOut })
      .accessibilityText($$.book.title + '封面')
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false }).onAction(() => {
          const time = r.player?.clock;
          if (!r.prefs.gestures || this.state.error || !time || r.audio.book?.item_id !== $$.book.item_id ||
            time.data.media_version_id !== $$.book.media_version_id || r.player?.selecting) return;
          r.mark($$.book, time.point(this.state.position));
          r.run(() => r.saveMark(''));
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

  @Computed
  get chapterRange(): string {
    const chapter = this.state.chapter;
    return chapter ? this.current + '/' + chapter.start_ms + '/' + chapter.end_ms : '';
  }

  @Monitor('chapterRange')
  resetDrag(): void { this.preview = -1; }

  // A time tick should move only the thumb. Rebuild the marker positions on a
  // chapter or bookmark change, merging dots within one of 360 slots.
  @Monitor('marks', 'chapterRange')
  markPositions(): void {
    const chapter = this.state.chapter;
    const version = this.state.book?.media_version_id;
    const marks: Bookmark[] = [];
    const dots: Bookmark[] = [];
    const seen = new Set<number>();
    if (chapter) {
      for (const mark of this.marks) {
        const at = mark.position.book_ms;
        if (mark.position.media_version_id !== version || at < chapter.start_ms || at >= chapter.end_ms) continue;
        marks.push(mark);
        const cell = Math.round((at - chapter.start_ms) * 360 / (chapter.end_ms - chapter.start_ms));
        if (seen.has(cell)) continue;
        seen.add(cell);
        dots.push(mark);
      }
    }
    this.chapterMarks = marks;
    this.dots = dots;
  }

  @Computed
  get near(): Bookmark | undefined {
    const chapter = this.state.chapter;
    if (!chapter || this.preview < 0) return undefined;
    const at = this.at(chapter);
    let distance = clamp((chapter.end_ms - chapter.start_ms) / 100, 1000, 6000);
    let result: Bookmark | undefined;
    for (const mark of this.chapterMarks) {
      const delta = Math.abs(mark.position.book_ms - at);
      if (delta <= distance) {
        distance = delta;
        result = mark;
      }
    }
    return result;
  }

  private selectionName(): string {
    return r.player?.queuedItem(this.state.queueIndex)?.collection ? '书单选集' : '收藏连播';
  }

  private detail(c: Chapter): string {
    if (this.near) return '书签 ' + clock(this.near.position.book_ms) + '  ·  ' + this.near.note.replace(/\n/g, ' ');
    if (this.preview >= 0) return '定位到 ' + clock(this.at(c) - (this.state.singleTrack ? c.start_ms : 0)) +
      (this.state.singleTrack ? '' : '  ·  全书 ' + percent(this.at(c), this.state.duration));
    if (this.state.singleTrack) return this.selectionName() + ' · ' + (this.state.queueIndex + 1) + ' / ' + this.state.queueSize;
    const prefix = this.state.total <= 1 ? '' : this.state.index < 0 ? '全 ' + this.state.total + ' 章  ·  ' :
      this.compact ? (this.state.index + 1) + '/' + this.state.total + ' 章 · ' :
      '第 ' + (this.state.index + 1) + ' / ' + this.state.total + ' 章  ·  ';
    return prefix + (this.fontScale > 1.2 ? '' : '已听 ') + percent(this.at(c), this.state.duration);
  }

  @Builder
  seekBar($$: SeekBarArgs) {
    Stack({ alignContent: Alignment.Start }) {
      Row().height(7).width('100%').backgroundColor(alpha(r.pp.primary, 0.24)).borderRadius(6)
      Row().height(7).width(this.span * this.ratio($$.c)).backgroundColor(r.pp.primary).borderRadius(6)
      ForEach(this.dots, (m: Bookmark) => {
        Circle().width(5).height(5).fill(r.pp.onPrimary)
          .translate({ x: (this.span - 5) * (m.position.book_ms - $$.c.start_ms) / ($$.c.end_ms - $$.c.start_ms) })
      }, (m: Bookmark) => m.bookmark_id + '/' + m.position.book_ms)
      Stack() {
        Row().height(11).width(3).borderRadius(3).backgroundColor(this.near ? r.pp.orange : r.pp.primary)
      }.width(28).height(21).attributeModifier(new Glass(r.pp, 16, alpha(r.pp.surface, 0.68), 5))
        .scale({ x: this.preview >= 0 ? 1.22 : 1, y: this.preview >= 0 ? 1.2 : 1 })
        .translate({ x: Math.max(0, this.span - 28) * this.ratio($$.c) })
      Slider({ min: 0, max: 10000, value: this.ratio($$.c) * 10000, step: 1, style: SliderStyle.OutSet })
        .width('100%').height(48).blockSize({ width: 28, height: 21 })
        .opacity(0.001).accessibilityText((this.state.singleTrack ? '本条音频播放进度 ' : '本章播放进度 ') + clock(this.at($$.c) - $$.c.start_ms))
        .onChange((value: number, mode: SliderChangeMode) => {
          if (mode === SliderChangeMode.Begin) this.dragChapter = this.chapterRange;
          if (mode !== SliderChangeMode.Click && this.dragChapter !== this.chapterRange) return;
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.dragChapter = '';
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
      Text(this.state.singleTrack ? '本集剩余 ' + clock(($$.c.end_ms - this.at($$.c)) / this.state.speed) :
        r.prefs.remaining ? '全书剩余 ' + clock((this.state.duration - this.at($$.c)) / this.state.speed) :
        '全书 ' + clock(this.state.duration)).fontSize(13).fontColor(r.pp.muted).maxLines(1)
        .onClick(() => r.settings(p => { p.remaining = !p.remaining; }))
      Blank()
      Text(clock($$.c.end_ms - $$.c.start_ms)).fontSize(13).fontColor(r.pp.muted)
    }.width('100%').height(this.shortPanel ? 24 : 32)
  }

  private get mainSize(): number {
    return this.shortPanel ? 54 : this.compact || this.controlsWidth < 312 ? 62 : 74;
  }

  private skipLabel(next: boolean): string {
    const direction = next ? '下一' : '上一';
    if (!this.state.singleTrack) return direction + '章';
    return direction + (this.selectionName() === '书单选集' ? '条书单音频' : '条收藏音频');
  }

  @Builder
  transport() {
    Stack() {
      if (r.pp.clear) {
        Row().width('100%').height(this.mainSize + 8).attributeModifier(new Glass(r.pp, 50, '', 20))
          .hitTestBehavior(HitTestMode.None)
      }
      Row() {
        action({ icon: $r('app.media.ic_skip_previous'), label: this.skipLabel(false), color: r.pp.ink, tap: () => { r.player?.chapter(false); }, size: 26 })
        action({ icon: $r('app.media.ic_fast_rewind'), label: '快退 ' + r.prefs.back + ' 秒', color: r.pp.ink, tap: () => this.jump(false), size: 26 })
        Button({ type: ButtonType.Circle }) {
          Stack() {
            TransportSymbol({ palette: r.pp, main: true, diameter: this.mainSize, pause: this.state.requested,
              replay: !!this.state.error || this.state.message === '已听完' })
            if (this.state.loading) {
              LoadingProgress().width('88%').height('88%').color(r.pp.clear ? '#FFFFFF' : r.pp.onPrimary)
            }
          }
        }.width(this.mainSize).height(this.mainSize).padding(0).backgroundColor(r.pp.primary)
          .shadow({ radius: 11, offsetY: 4, color: alpha(r.pp.primary, 0.3) })
          .accessibilityText(this.state.error ? '重试' : this.state.message === '已听完' ? '重新收听' : this.state.requested ? '暂停' : '播放')
          .onClick(() => { r.player?.toggle(); })
        action({ icon: $r('app.media.ic_fast_forward'), label: '快进 ' + r.prefs.forward + ' 秒', color: r.pp.ink, tap: () => this.jump(true), size: 26 })
        action({ icon: $r('app.media.ic_skip_next'), label: this.skipLabel(true), color: r.pp.ink, tap: () => { r.player?.chapter(true); }, size: 26 })
      }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        .padding({ left: r.pp.clear ? this.controlsWidth > 326 ? 10 : 3 : 0, right: r.pp.clear ? this.controlsWidth > 326 ? 10 : 3 : 0 })
    }.width('100%').margin({ top: this.shortPanel ? 2 : this.compact ? 11 : 22,
      bottom: this.shortPanel ? 5 : this.compact ? 12 : 25 })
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
          Text(this.detail($$.c)).fontColor(this.near ? r.pp.primary : r.pp.muted).fontSize(13).lineHeight(21)
            .margin({ top: this.shortPanel ? 1 : 7 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .accessibilityDescription('切换播放来源').onClick(() => { r.panel = 'source'; })
        }
        if (this.state.localOnly) {
          Text('仅记录本机进度').fontSize(13).fontColor(r.pp.orange).padding(4).onClick(() => r.go('sync'))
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
          Text(this.state.error).fontSize(14).fontColor(r.pp.danger).maxLines(3).textAlign(TextAlign.Center).padding(5)
          this.recovery(true)
        } else if (this.state.message === '已听完') {
          Text(this.state.singleTrack ? this.selectionName() === '书单选集' ? '本集已播完' : '收藏音频已播完' : '已播放完毕')
            .fontSize(14).fontColor(r.pp.primary).padding(4)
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
    if (r.tabletop) {
      Stack() {
        this.jacket({ book: $$.book })
      }.width('100%').height(this.upperPane)
      Row().height(r.fold!.gap + 20)
      Scroll() {
        this.controls({ c: $$.chapter })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).padding({ left: 12, right: 12, bottom: 8 })
    } else if (this.split) {
      Row() {
        Stack() {
          this.jacket({ book: $$.book })
        }.width(this.leftPane).height('100%')
        if (r.verticalFold) {
          Row().width(r.fold!.gap + 18)
        } else {
          Stack() {
            Divider().vertical(true).strokeWidth(1).height('100%').color(r.pp.hairline)
          }.width(14).height('100%')
        }
        Scroll() {
          this.controls({ c: $$.chapter })
        }.layoutWeight(1).height('100%').scrollBar(BarState.Off)
          .padding({ left: r.verticalFold ? 5 : 20, right: r.verticalFold ? 5 : 20, bottom: 12 })
      }.width('100%').layoutWeight(1)
    } else if (this.landscape) {
      Row({ space: 32 }) {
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
          Column() {
            this.controls({ c: $$.chapter })
          }.width('100%').onAreaChange((_old: Area, area: Area) => { this.controlsHeight = Number(area.height); })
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
        Cover({ book: $$.book, fitted: r.pp.clear, radius: 15 }).width(this.panelArt).height(this.panelArt)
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
      Cover({ book: $$.book, fitted: r.pp.clear, radius: 21, large: true }).width(this.panelArt).height(this.panelArt)
        .onClick(() => r.go('detail', $$.book.item_id))
      Text($$.book.title).fontSize(14).fontColor(r.pp.muted).margin({ top: 12 })
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    Row().height(this.shortPanel ? 8 : 16)
    this.controls({ c: $$.chapter })
    Row().height(10)
  }

  private stopSession(): void {
    if (r.expanded) r.back();
    r.player?.stop();
  }

  private transcode(): void {
    const player = r.player;
    if (!player || !player.requestedItem || player.selecting || !this.state.error) return;
    r.run(async () => {
      r.settings(p => { p.playback = 'hls'; });
      await player.switchSource('online');
    });
  }

  @Builder
  recovery(hasTimeline: boolean) {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
      if (this.state.book && r.local(this.state.book.item_id)) {
        link({ label: '管理下载', tap: () => r.go('downloads'), color: r.pp.primary })
      }
      if (hasTimeline && !r.player?.selecting) {
        link({ label: '切换播放方式', tap: () => { r.panel = 'source'; }, color: r.pp.primary })
      }
      link({ label: '检查连接', tap: () => r.go('connection', r.player?.requestedItem ?? ''), color: r.pp.primary })
      if (!hasTimeline) {
        link({ label: '进度同步', tap: () => r.go('sync'), color: r.pp.primary })
        if (r.connected && !r.player?.selecting) {
          link({ label: '改用转码', tap: () => this.transcode(), color: r.pp.primary })
        }
      } else if (this.state.book) {
        link({ label: '反馈问题', tap: () => r.go('feedback', r.player?.requestedItem ?? '', this.state.book?.title ?? ''),
          color: r.pp.primary })
      }
    }.width('100%')
  }

  @Builder
  unavailable() {
    Scroll() {
      Column() {
        if (this.state.error) {
          hint({ title: '暂时无法播放', message: this.state.error, icon: $r('app.media.ic_headset_off') })
          link({ label: '重试', tap: () => { r.player?.play(); }, color: r.pp.primary })
          this.recovery(false)
        } else if (this.state.message === '已暂停') {
          Button('继续播放').backgroundColor(r.pp.primary).fontColor(r.pp.onPrimary).margin(32)
            .onClick(() => { r.player?.play(); })
        } else if (this.state.loading) {
          loading({ label: this.state.message || '正在准备音频' })
          if (this.state.requested) {
            Button('暂停').backgroundColor(r.pp.selected).fontColor(r.pp.primary).margin(12)
              .onClick(() => { r.player?.pause(); })
          }
        } else {
          hint({ title: '当前没有播放内容' })
          link({ label: '去找书', tap: () => r.go('find'), color: r.pp.primary })
        }
        if (r.player?.requestedItem) {
          link({ label: '结束本次播放', tap: () => this.stopSession(), color: r.pp.primary })
        }
      }.width('100%').padding(14)
    }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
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
              QueueDirectory({ current: this.state.queueIndex, order: r.player?.orderVersion ?? 0 })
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
      } else {
        this.unavailable()
      }
    }.padding({ top: r.top, bottom: r.bottom + 10, left: 17, right: 17 }).width('100%').height('100%')
      .attributeModifier(new Glass(r.pp, r.pp.glass ? 26 : 0, r.pp.clear ? alpha(r.pp.surface, 0.52) : r.pp.surface))
  }

  @Builder
  fullScreen() {
    Stack() {
      Backdrop({ p: r.pp })
      if (r.pp.clear && !r.pp.night && this.state.book && this.tones) {
        JacketWash({ tones: this.tones, dark: r.pp.dark })
      }
      Column() {
        this.header()
        if (this.state.book && this.state.chapter) {
          this.body({ book: this.state.book, chapter: this.state.chapter })
        } else {
          this.unavailable()
        }
      }.width('100%').height('100%').constraintSize({ maxWidth: r.verticalFold ? r.width : this.landscape ? 1040 : 520 })
        .padding({ top: r.top, bottom: r.bottom })
    }.width('100%').height('100%').backgroundColor(r.pp.paper).clip(true)
      .gesture(PanGesture({ direction: PanDirection.Down, distance: 88 }).onActionEnd(() => r.back()))
  }

  build() {
    if (this.embedded) { this.sidebar() }
    else { this.fullScreen() }
  }
}

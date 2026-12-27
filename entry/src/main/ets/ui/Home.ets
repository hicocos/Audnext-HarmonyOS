import { SectionScroll } from './TabBody';
import { ContinueCarousel } from './Harbor';
import { volumeLabel } from '../core/Works';
import { SoundBars } from './SoundLight';
import { offlineTitles } from '../core/Orders';
import { elapsed } from '../core/History';
import { Book, Home, people } from '../core/Models';
import { clock, percent } from '../core/Timeline';
import { Books } from '../model/Books';
import { r } from '../model/Reader';
import { action, alpha, caption, Glass, glyph, logo, pill } from './Theme';
import { HomeActions } from './HomeActions';
import { Cover } from './Cover';
import { active, bookPosition, BookRow, failure, hint, loading, progressLine, reach, section, strip } from './Common';

interface BannerArgs {
  book: Book;
  resume: boolean;
}

interface CountArgs {
  name: string;
  value: number;
  tap: () => void;
}

@ComponentV2
export struct HomePage {
  @Param @Require data: Books;
  @Local pulling: boolean = false;
  @Local featuredIndex: number = 0;

  @Computed
  get lead(): string {
    return [this.data.library, this.candidates[0]?.item_id ?? '', this.offline, r.p.clear].join('/');
  }

  @Monitor('lead')
  resetCarousel(): void { this.featuredIndex = 0; }

  @Computed
  get featured(): string | undefined {
    return this.candidates[this.featuredIndex]?.item_id ?? this.candidates[0]?.item_id ?? this.highlight?.item_id;
  }

  @Computed
  get otherBooks(): Book[] {
    return this.candidates.filter((book: Book) => book.item_id !== this.featured).slice(0, 3);
  }

  aboutToAppear(): void {
    this.data.refreshToday();
    this.data.refreshHome(false);
  }

  @Computed
  get overview(): Home | undefined { return this.data.home ?? this.data.preview; }

  @Builder
  summary() {
    Row({ space: 13 }) {
      Stack() {
        Progress({ value: this.data.todayMs, total: this.data.dailyGoal * 60000, type: ProgressType.Ring })
          .width(49).height(49).color(r.p.primary).backgroundColor(r.p.selected).style({ strokeWidth: 4 })
        glyph({ icon: this.data.todayMs >= this.data.dailyGoal * 60000 ? $r('app.media.ic_check') :
          $r('app.media.ic_headphones'), color: r.p.primary })
      }
      Column({ space: 3 }) {
        Text((this.data.todayLocal ? '今日收听 · 本机  ' : '今日收听  ') + elapsed(this.data.todayMs))
          .fontSize(16).fontColor(r.p.ink).fontWeight(600)
        caption({ text: this.data.todayMs >= this.data.dailyGoal * 60000 ? '已达成 ' + this.data.dailyGoal + ' 分钟目标' :
          '距离 ' + this.data.dailyGoal + ' 分钟目标还差 ' + elapsed(this.data.dailyGoal * 60000 - this.data.todayMs),
          color: r.p.muted, size: 13 })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 19 })
    }.width('100%').padding(16).backgroundColor(r.p.card).borderRadius(21).margin({ top: 14, bottom: 5 })
      .accessibilityGroup(true).onClick(() => r.go('journal'))
  }

  @Computed
  get candidates(): Book[] {
    const list = !r.connected || this.data.usingCopies ? offlineTitles(r.copies, this.data.history, true)
      .filter((book: Book) => !this.data.library || book.library_id === this.data.library) : this.data.continued;
    const current = r.audio.book;
    if (current && r.beside) return list.filter((book: Book) => book.item_id !== current.item_id);
    if (current && r.audio.message !== '已听完') {
      return [current].concat(list.filter((b: Book) => b.item_id !== current.item_id));
    }
    return list;
  }

  @Computed
  get offline(): boolean { return !r.connected || this.data.usingCopies; }

  @Computed
  get localBooks(): Book[] {
    return offlineTitles(r.copies, this.data.history).filter((b: Book) => !this.data.library || b.library_id === this.data.library);
  }

  @Computed
  get highlight(): Book | undefined {
    return this.data.home?.recently_added?.find(book => book.card?.has_audio !== false &&
      (!book.availability || book.availability === 'available') && (!r.beside || book.item_id !== r.audio.book?.item_id));
  }

  private added(): Book[] {
    if (this.offline) return [];
    const id = this.featured;
    return this.overview?.recently_added?.filter((v: Book) => v.item_id !== id && (!r.beside || r.audio.book?.item_id !== v.item_id)) ?? [];
  }

  private line(book: Book): string {
    const at = bookPosition(book);
    const chapter = r.audio.book?.item_id === book.item_id ? r.audio.chapter : undefined;
    if (chapter?.title && chapter.title !== book.title) {
      return chapter.title + '  ·  ' + clock(at - chapter.start_ms);
    }
    return '听至 ' + clock(at) + (book.duration_ms ? '  ·  ' + percent(at, book.duration_ms) : '');
  }

  @Computed
  get messageLabel(): string {
    const unread = this.data.inbox.unread;
    const announcement = this.data.announcement && this.data.announcement !== this.data.read;
    return '消息中心' + (unread > 0 ? '，' + unread + ' 条未读消息' : '') + (announcement ? '，有新站点公告' : '');
  }

  @Builder
  heading() {
    Row({ space: 8 }) {
      if (r.contentWidth >= (r.mayDownload ? 350 : 304) &&
        (r.contentWidth >= (r.mayDownload ? 405 : 364) || r.prefs.font <= 105)) {
        logo({ p: r.p, size: r.contentWidth < 340 ? 28 : 35 })
      } else {
        Image($r('app.media.brand')).width(35).height(35)
      }
      Blank()
      if (r.mayDownload) {
        Stack() {
          action({ icon: $r('app.media.ic_download'), label: '离线下载', color: r.p.primary, tap: () => r.go('downloads') })
        }.width(47).height(47).attributeModifier(new Glass(r.p, 24))
      }
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack() {
          action({ icon: $r('app.media.ic_notifications'), label: this.messageLabel, color: r.p.primary, tap: () => r.go('messages') })
        }.width(47).height(47).attributeModifier(new Glass(r.p, 24))
        if (this.data.inbox.unread > 0) {
          Text(this.data.inbox.unread > 99 ? '99+' : String(this.data.inbox.unread))
            .fontSize('12vp').fontColor('#FFFFFF').fontWeight(FontWeight.Bold).padding({ left: 5, right: 5 })
            .translate({ x: 3, y: -4 }).accessibilityLevel('no')
            .height(17).borderRadius(10).backgroundColor('#BA352B').hitTestBehavior(HitTestMode.None)
        } else if (this.data.announcement && this.data.announcement !== this.data.read) {
          Circle().width(9).height(9).fill('#BA352B').margin({ top: 4, right: 5 }).hitTestBehavior(HitTestMode.None)
        }
      }
      Row({ space: 4 }) {
        glyph({ icon: $r('app.media.ic_search'), color: r.p.primary, size: 19 })
        Text('找书').fontColor(r.p.primary).fontWeight(FontWeight.Medium).fontSize(14)
      }.height(48).padding({ left: 13, right: 14 }).attributeModifier(new Glass(r.p, 25))
        .accessibilityGroup(true).onClick(() => r.go('find'))
    }.width('100%').height(64).padding({ left: 19, right: 12 })
  }

  private bannerSize(): number {
    return Math.min(164, Math.floor((r.contentWidth - 72) * 0.39));
  }

  @Builder
  banner($$: BannerArgs) {
    Row({ space: 16 }) {
      Cover({ book: $$.book, large: true, radius: 21 }).width(this.bannerSize()).height(this.bannerSize())
        .onClick(() => r.go('detail', $$.book.item_id))
      Column({ space: 7 }) {
        Row({ space: 5 }) {
          if ($$.resume && active($$.book)) { SoundBars({ ink: r.p.primary, fallback: true }) }
          else if ($$.resume) { glyph({ icon: $r('app.media.ic_graphic_eq'), color: r.p.primary, size: 17 }) }
          Text($$.resume ? (active($$.book) ? '正在收听' : '上次听到') : '新书上架')
            .fontColor(r.p.primary).fontSize(13).fontWeight(600).lineHeight(20)
        }
        Text($$.book.title).fontSize(21).lineHeight(28).fontWeight(FontWeight.Bold)
          .fontColor(r.p.dark ? '#C5F5E8' : '#083E35').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .onClick(() => {
            if ($$.book.item_id === r.audio.book?.item_id) r.expand(false);
            else r.go('detail', $$.book.item_id);
          })
        Text($$.resume ? this.line($$.book) : people($$.book) || people($$.book, true))
          .fontSize(13).fontColor(r.p.muted).lineHeight(21).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if ($$.resume && $$.book.duration_ms) { progressLine({ at: bookPosition($$.book), total: $$.book.duration_ms, p: r.p }) }
        if ($$.resume) {
          Row({ space: 4 }) {
            pill({ text: active($$.book) ? '播放器' : r.contentWidth < 350 ? '续听' : '继续收听',
              icon: active($$.book) ? $r('app.media.ic_headphones_filled') : $r('app.media.ic_play_arrow'), p: r.p,
              tap: () => r.play($$.book) })
            if (active($$.book) && r.contentWidth > 355) {
              action({ icon: $r('app.media.ic_pause'), label: '暂停', color: r.p.primary, tap: () => { r.player?.pause(); } })
            }
          }
        } else {
          pill({ text: '查看详情', icon: $r('app.media.ic_chevron_right'), p: r.p, tap: () => r.go('detail', $$.book.item_id) })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').padding(17).attributeModifier(new Glass(r.p, 26, r.p.glass ? '' : r.p.selected))
  }

  @Builder
  count($$: CountArgs) {
    Column({ space: 2 }) {
      Text(String($$.value)).fontSize(20).fontWeight(FontWeight.Bold).fontColor(r.p.ink)
      caption({ text: $$.name, color: r.p.muted })
    }.layoutWeight(1).accessibilityGroup(true).onClick($$.tap)
  }

  @Builder
  content() {
    Column() {
      if (r.localPaused && r.profile) {
        Row({ space: 10 }) {
          glyph({ icon: $r('app.media.ic_cloud_off'), color: r.p.orange, size: 22 })
          Text('局域网连接已暂停').fontSize(15).fontColor(r.p.ink).layoutWeight(1)
          Text('确认连接').fontSize(14).fontColor(r.p.primary)
        }.width('100%').padding(15).backgroundColor(r.p.card).borderRadius(18).margin({ bottom: 12 })
          .accessibilityGroup(true).onClick(() => { if (r.profile) r.askLocal(r.profile.origin); })
      }
      if (this.data.conflicts) {
        Row({ space: 12 }) {
          glyph({ icon: $r('app.media.ic_sync_problem'), color: r.p.primary })
          Column({ space: 3 }) {
            Text('有 ' + this.data.conflicts + ' 处进度冲突').fontSize(16).fontColor(r.p.ink).fontWeight(600)
            caption({ text: '选择本机或服务器位置后继续同步', color: r.p.muted })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 19 })
        }.width('100%').padding(13).backgroundColor(r.p.selected).borderRadius(19).margin({ bottom: 10 })
          .accessibilityGroup(true).onClick(() => r.go('sync'))
      }
      if (this.candidates.length) {
        if (r.p.clear) {
          ContinueCarousel({ books: this.candidates.slice(0, this.offline ? 1 : 12),
            settled: (index: number) => { this.featuredIndex = index; } })
        } else { this.banner({ book: this.candidates[0], resume: true }) }
      } else if (this.offline && !this.localBooks.length) {
        hint({ title: '网络未连接', message: '联网后可查看书库和其他设备的收听记录。', icon: $r('app.media.ic_cloud_off') })
      } else if (!this.offline && this.data.busy && !this.data.home) {
        Column() {
          loading({ label: '正在读取书库' })
        }.height(Math.max(151, this.bannerSize() + 34)).justifyContent(FlexAlign.Center).width('100%')
          .attributeModifier(new Glass(r.p, 26))
      } else if (!this.offline && this.highlight) {
        if (r.p.clear) { ContinueCarousel({ books: [this.highlight], resume: false }) }
        else { this.banner({ book: this.highlight, resume: false }) }
      }
      if (!this.offline || r.copies.length) { HomeActions() }
      if (this.data.dailyGoal) { this.summary() }
      if (r.copies.length && (!r.connected || this.data.error)) {
        Row({ space: 9 }) {
          glyph({ icon: $r('app.media.ic_offline_pin'), color: r.p.primary })
          Text('查看本机已下载的音频').fontColor(r.p.primary).fontSize(15).layoutWeight(1)
          glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 19 })
        }.width('100%').padding(16).attributeModifier(new Glass(r.p, 19)).onClick(() => r.go('downloads'))
      } else if (this.data.error && r.connected) { failure({ message: this.data.error, retry: () => this.data.refreshHome() }) }
      if (this.offline && this.localBooks.some((book: Book) => book.item_id !== this.candidates[0]?.item_id)) {
        Column() {
          section({ title: '可离线收听', label: '全部下载', more: () => r.go('downloads') })
          ForEach(this.localBooks.filter((b: Book) => b.item_id !== this.candidates[0]?.item_id).slice(0, 5), (book: Book) => {
            BookRow({ book: book, listen: () => r.listenLocal(book.item_id) })
          }, (b: Book) => b.item_id + '/' + b.media_version_id)
        }.margin({ top: 11 })
      }
      if (this.candidates.length > 1 && !this.offline) {
        Column() {
          section({ title: '最近收听', label: '全部在听', more: () => r.select(3, 0) })
          ForEach(this.otherBooks, (book: Book) => {
            BookRow({ book: book })
          }, (book: Book) => book.item_id)
        }.margin({ top: 13 })
      }
      if (this.added().length) {
        Column() {
          section({ title: '最近入库', label: '更多书目', more: () => r.go('find') })
          ForEach([this.added()[0].item_id], (_id: string) => {
            strip({ books: this.added() })
          }, (id: string) => id)
        }.margin({ top: 12 })
      }
      if (!this.offline && this.data.home?.continue_series?.length) {
        Column() {
          section({ title: '系列下一卷' })
          ForEach(this.data.home!.continue_series.slice(0, 5), (book: Book) => {
            BookRow({ book: book, subtitle: volumeLabel(book) })
          }, (book: Book) => book.item_id)
        }.margin({ top: 11 })
      }
      if (!this.offline && this.overview?.counts && this.overview!.counts.readable_items >= 0) {
        Row() {
          this.count({ name: '馆藏', value: this.overview!.counts.readable_items, tap: () => r.go('find') })
          this.count({ name: '在听', value: this.overview!.counts.in_progress_items, tap: () => r.select(3, 0) })
          this.count({ name: '已听完', value: this.overview!.counts.completed_items, tap: () => r.go('find', 'completed') })
        }.width('100%').padding({ top: 13, bottom: 13 }).borderRadius(21)
          .backgroundColor(alpha(r.p.light, 0.75)).margin({ top: 18 })
      }
      if (r.connected && !this.data.busy && !this.data.error && !this.candidates.length && !this.data.home?.recently_added?.length) {
        hint({ title: '还没有可收听的书', message: '可以在「发现」中查看有权访问的书库。', icon: $r('app.media.ic_library_books') })
      }
    }.width('100%').padding({ left: 19, right: 19, top: 6, bottom: reach() })
  }

  build() {
    Column() {
      this.heading()
      Refresh({ refreshing: this.pulling }) {
        SectionScroll({ index: 0 }) {
          this.content()
        }
      }.layoutWeight(1).onRefreshing(() => {
        if (r.localPaused && r.profile) {
          r.askLocal(r.profile.origin);
          this.pulling = false;
          return;
        }
        this.pulling = true;
        this.data.notifications();
        this.data.refreshHome().finally(() => { this.pulling = false; });
      })
    }.width('100%').height('100%')
  }
}

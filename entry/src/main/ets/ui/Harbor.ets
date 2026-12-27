import { BannerLayout, bayInk } from '../core/Banner';
import { JacketLight } from '../core/Jacket';
import { Book, people } from '../core/Models';
import { clock, percent } from '../core/Timeline';
import { r } from '../model/Reader';
import { active, bookPosition } from './Common';
import { Cover, illustrationLight } from './Cover';
import { SoundBars } from './SoundLight';
import { action, alpha, glyph } from './Theme';

@ComponentV2
struct HarborBanner {
  @Param @Require book: Book;
  @Param @Require metrics: BannerLayout;
  @Param resume: boolean = true;
  @Param fontScale: number = 1;
  @Param lines: number = 1;
  @Local tones?: JacketLight;

  @Computed
  get sky(): string {
    return bayInk((this.tones ?? illustrationLight(this.book.title)).upper, r.p.dark);
  }

  @Computed
  get sea(): string {
    return bayInk((this.tones ?? illustrationLight(this.book.title)).lower, r.p.dark);
  }

  @Computed
  get same(): boolean {
    return this.resume && this.book.item_id === r.audio.book?.item_id && r.audio.message !== '已听完';
  }

  @Computed
  get live(): boolean { return this.same && (r.audio.requested || r.audio.playing); }

  @Computed
  get duration(): number {
    return this.same && r.audio.duration ? r.audio.duration : this.book.duration_ms ?? 0;
  }

  @Computed
  get captionText(): string {
    if (!this.resume) return people(this.book) || people(this.book, true) || '打开专辑查看目录';
    const at = bookPosition(this.book);
    const chapter = this.same ? r.audio.chapter : undefined;
    if (chapter?.title && chapter.title !== this.book.title) return chapter.title + ' · ' + clock(at - chapter.start_ms);
    return '听至 ' + clock(at) + (this.duration ? '  ·  ' + percent(at, this.duration) : '');
  }

  private open(): void {
    if (this.same) r.expand(false);
    else r.go('detail', this.book.item_id);
  }

  @Builder
  landscape() {
    Column().width('100%').height('100%').linearGradient({ angle: 180, colors: [[this.sky, 0], [this.sea, 1]] })
    Image(this.metrics.narrow ? $r('app.media.cove') : $r('app.media.lighthouse'))
      .width(this.metrics.artWidth).height(this.metrics.artHeight).objectFit(ImageFit.Fill)
      .position({ x: this.metrics.left, y: this.metrics.top }).opacity(r.p.dark ? 0.84 : 1).draggable(false)
      .accessibilityLevel('no')
    Row().width('100%').height('100%').linearGradient({ angle: 90, colors: [
      [this.sky, 0], [this.sky, this.metrics.start], [alpha(this.sky, 0.87), this.metrics.fade],
      [alpha(this.sky, 0.68), this.metrics.fade + this.metrics.reach * 0.31],
      [alpha(this.sky, 0.1), this.metrics.fade + this.metrics.reach * 0.79],
      [alpha(this.sky, 0), this.metrics.fade + this.metrics.reach]
    ] })
    Row().width('100%').height('100%').linearGradient({ angle: 180, colors: [
      [alpha(this.sea, 0), 0], [alpha(this.sea, 0), 0.69],
      [alpha(this.sea, this.metrics.narrow ? 0.64 : 0.24), 1]
    ] })
  }

  @Builder
  listen() {
    Row() {
      Button({ type: ButtonType.Capsule }) {
        Row({ space: 5 }) {
          if (!this.live || this.fontScale <= 1.18) {
            glyph({ icon: !this.resume ? $r('app.media.ic_chevron_right') : this.live ?
              $r('app.media.ic_headphones_filled') : $r('app.media.ic_play_arrow'), size: 17, color: '#083C3B' })
          }
          Text(!this.resume ? '查看详情' : this.live ? '播放器' : this.fontScale > 1.18 ? '续听' : '继续收听')
            .fontSize(14).fontColor('#083C3B').fontWeight(600).maxLines(1)
        }.padding({ left: this.live ? 8 : 13, right: this.live ? 8 : 13 })
      }.height(46).padding(0).backgroundColor('#9DF2DF')
        .onClick(() => {
          if (!this.resume) this.open();
          else if (this.same) r.expand(true);
          else r.play(this.book);
        })
      if (this.live) {
        action({ icon: $r('app.media.ic_pause'), label: '暂停', color: '#9DF2DF', tap: () => { r.player?.pause(); } })
      }
    }.height(48)
  }

  build() {
    Stack() {
      this.landscape()
      Row({ space: this.metrics.gap }) {
        Cover({ book: this.book, large: true, fitted: true, onLight: (value: JacketLight) => { this.tones = value; } })
          .width(this.metrics.cover).height(this.metrics.cover * 1.25)
          .onClick(() => r.go('detail', this.book.item_id))
          .gesture(LongPressGesture().onAction(() => r.bookPanel(this.book)))
        Column({ space: 5 }) {
          Row({ space: 5 }) {
            if (this.same) { SoundBars({ ink: '#9DF2DF', fallback: true }) }
            else if (this.resume) { glyph({ icon: $r('app.media.ic_graphic_eq'), color: '#9DF2DF', size: 17 }) }
            Text(this.resume ? active(this.book) ? '正在收听' : '上次听到' : '新书上架').fontSize(13)
              .lineHeight(20).fontWeight(500).fontColor('#9DF2DF').maxLines(1)
          }
          Text(this.book.title).fontSize(21).fontWeight(700).fontColor('#FFFFFF').lineHeight(27)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            .constraintSize({ minHeight: this.lines * 27 * this.fontScale }).onClick(() => this.open())
          Text(this.captionText).fontSize(13).lineHeight(20).fontColor('#E0F2F8')
            .maxLines(this.fontScale > 1.18 ? 2 : 1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.resume && this.duration > 0) {
            Progress({ value: Math.min(bookPosition(this.book), this.duration), total: this.duration })
              .width('100%').height(9).color('#9DF2DF').backgroundColor('#339DF2DF')
              .style({ strokeWidth: 4 }).accessibilityText('已听 ' + percent(bookPosition(this.book), this.duration))
          }
          this.listen()
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').padding({ left: this.metrics.inset, right: this.metrics.inset + this.metrics.end })
      Row().width('100%').height('100%').borderRadius(22)
        .border({ width: 1.1, radius: 22, color: { top: '#B3FFFFFF', right: '#48FFFFFF', bottom: '#5CFFFFFF', left: '#66FFFFFF' } })
        .hitTestBehavior(HitTestMode.None)
    }.width('100%').height(this.metrics.height).borderRadius(22).clip(true)
      .shadow({ radius: 5, offsetY: 2, color: '#36133749' })
  }
}

@ComponentV2
export struct ContinueCarousel {
  @Param @Require books: Book[];
  @Event settled: (index: number) => void = () => {};
  @Param resume: boolean = true;
  @Local index: number = 0;
  @Local measured: number = 0;
  private controller = new SwiperController();

  @Computed
  get fontScale(): number { return r.prefs.font ? r.prefs.font / 100 : r.context?.config.fontSizeScale ?? 1; }

  @Computed
  get span(): number { return this.measured || r.contentWidth - 38; }

  @Computed
  get leader(): string { return this.books[0]?.item_id ?? ''; }

  @Monitor('leader')
  reset(): void { this.index = 0; }

  @Computed
  get lines(): number {
    const max = new BannerLayout(this.span, this.fontScale).textWidth;
    const ctx = this.getUIContext();
    const wide = this.books.some((book: Book) => {
      try {
        return ctx.px2vp(ctx.getMeasureUtils().measureText({
          textContent: book.title, fontSize: 21, fontWeight: 700
        })) > max;
      } catch { return book.title.length * 21 * this.fontScale > max; }
    });
    return wide ? 2 : 1;
  }

  @Computed
  get metrics(): BannerLayout { return new BannerLayout(this.span, this.fontScale, this.lines, this.books.length); }

  private next(): void {
    if (this.books.length < 2) return;
    const target = (this.index + 1) % this.books.length;
    this.controller.changeIndex(target, r.p.move && target !== 0);
    if (!r.p.move || !target) this.settled(target);
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Swiper(this.controller) {
        ForEach(this.books, (book: Book) => {
          HarborBanner({ book: book, metrics: this.metrics, lines: this.lines, fontScale: this.fontScale, resume: this.resume })
        }, (book: Book) => book.item_id + '/' + book.media_version_id + '/' + book.title + '/' + (book.card?.progress_ms ?? 0))
      }.width('100%').height(this.metrics.height).index(Math.min(this.index, Math.max(0, this.books.length - 1)))
        .loop(false).indicator(false).disableSwipe(this.books.length < 2).itemSpace(12).cachedCount(1)
        .duration(r.p.move ? 310 : 0).onChange((index: number) => {
          this.index = index;
          if (!r.p.move) this.settled(index);
        }).onAnimationEnd((index: number) => {
          if (index >= 0 && index < this.books.length) this.settled(index);
        })
      if (this.metrics.showBadge) {
        Stack() {
          Row({ space: 3 }) {
            Text((Math.min(this.index + 1, this.books.length)) + ' / ' + this.books.length)
              .fontSize(12).lineHeight(16).fontColor('#FFFFFF')
            glyph({ icon: $r('app.media.ic_chevron_right'), color: '#FFFFFF', size: 15 })
          }.padding({ left: 11, right: 6, top: 6, bottom: 6 }).borderRadius(20).backgroundColor('#B609283B')
            .border({ color: '#52FFFFFF', width: 0.8, radius: 20 })
        }.constraintSize({ minHeight: 48, minWidth: 56 }).margin({ right: 10, bottom: 5 })
          .accessibilityText('第 ' + (this.index + 1) + ' 本，共 ' + this.books.length + ' 本，查看下一本续听')
          .accessibilityGroup(true).onClick(() => this.next())
      }
    }.width('100%').height(this.metrics.height)
      .onAreaChange((_: Area, area: Area) => { this.measured = Number(area.width); })
  }
}

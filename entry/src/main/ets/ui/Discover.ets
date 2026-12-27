import { SectionScroll } from './TabBody';
import { Book, people } from '../core/Models';
import { offlineTitles } from '../core/Orders';
import { daySeed, selection } from '../core/Discovery';
import { discover } from '../core/Library';
import { clock } from '../core/Timeline';
import { Books } from '../model/Books';
import { r } from '../model/Reader';
import { action, alpha, caption, Glass, glyph, mix } from './Theme';
import { Cover, coverTint } from './Cover';
import { active, BookRow, failure, hint, link, loading, reach, section, strip } from './Common';

@Builder
export function libraryChoice(data: Books) {
  Row() {
    Text(data.libraryName).constraintSize({ maxWidth: Math.min(150, r.contentWidth * 0.34) })
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(r.p.primary)
      .fontSize(14).fontWeight(FontWeight.Medium)
    glyph({ icon: $r('app.media.ic_expand_more'), color: r.p.primary, size: 18 })
  }.height(46).padding({ left: 6, right: 6 }).accessibilityGroup(true)
    .onClick(() => { r.panel = 'library'; })
}

@ComponentV2
struct Spotlight {
  @Param @Require book: Book;
  @Event another: () => void = () => {};
  @Param many: boolean = false;
  @Param offline: boolean = false;
  @Local ink: string = '';
  private rings = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private paint(): void {
    const ctx = this.rings;
    if (!ctx.width || !ctx.height) return;
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.lineWidth = 0.8;
    ctx.strokeStyle = '#15FFFFFF';
    for (let i = 0; i < 8; i++) {
      ctx.beginPath();
      ctx.arc(ctx.width - this.side / 2 - 20, ctx.height / 2 + 37, this.side / 2 + i * 23.5, 0, 2 * Math.PI);
      ctx.stroke();
    }
  }

  private get side(): number {
    return Math.max(76, Math.min(174, (r.contentWidth - 38) * (r.contentWidth < 368 ? 0.29 : 0.34)));
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      Canvas(this.rings).width('100%').height('100%').onReady(() => this.paint()).onAreaChange(() => this.paint())
        .accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
      Row({ space: 12 }) {
        Column() {
          Row({ space: 6 }) {
            glyph({ icon: $r('app.media.ic_auto_awesome'), color: '#FED59B', size: 17 })
            Text('随心听').fontSize(14).fontColor('#FED59B').fontWeight(FontWeight.Medium)
          }
          Text(this.book.title).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontSize(23).lineHeight(30).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
            .margin({ top: 12, bottom: 4 })
          Text([people(this.book), this.book.duration_ms ? clock(this.book.duration_ms) : '']
            .filter((s: string) => !!s).join(' · ') || people(this.book, true))
            .fontColor('#D8FFFFFF').fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 9 }) {
            Button({ type: ButtonType.Capsule }) {
              Row({ space: 2 }) {
                if (r.contentWidth > 342) {
                  glyph({ icon: active(this.book) ? $r('app.media.ic_pause') : $r('app.media.ic_play_arrow'), color: '#144E41', size: 19 })
                }
                Text(active(this.book) ? '暂停' : '开听').fontSize(14).fontColor('#144E41').fontWeight(600)
              }
            }.height(40).padding({ left: 12, right: 12 }).backgroundColor('#FAFFFC')
              .onClick(() => {
                if (active(this.book)) r.player?.pause();
                else if (this.offline) r.listenLocal(this.book.item_id);
                else r.play(this.book);
              })
            if (this.many) {
              Row({ space: 3 }) {
                glyph({ icon: $r('app.media.ic_shuffle'), color: '#FFFFFF', size: 16 })
                Text('换一本').fontColor('#FFFFFF').fontSize(13).maxLines(1)
              }.height(41).accessibilityGroup(true).onClick(() => this.another())
            }
          }.margin({ top: 16 })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Cover({ book: this.book, radius: 13, onInk: (ink: string) => { this.ink = ink; } })
          .width(this.side).height(this.side).rotate({ angle: 6 })
          .shadow({ radius: 10, offsetY: 5, color: '#710B1515' })
      }.width('100%').padding({ left: 19, right: 21, top: 12, bottom: 14 })
    }.width('100%').height('100%').borderRadius(26).clip(true)
      .linearGradient({ angle: 115, colors: [
        [mix(this.ink || coverTint(this.book.title), '#16151F', 0.63), 0],
        [mix(this.ink || coverTint(this.book.title), '#26212C', 0.48), 0.74],
        [mix(this.ink || coverTint(this.book.title), '#D4DBDF', 0.22), 1]] })
      .animation({ duration: r.p.move && !r.prefs.solid && !r.prefs.bedtime ? 460 : 0, curve: Curve.EaseOut })
      .onClick(() => r.go('detail', this.book.item_id))
      .gesture(LongPressGesture().onAction(() => r.bookPanel(this.book)))
  }
}

class RecommendationCards implements IDataSource {
  items: Book[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number { return this.items.length; }
  getData(index: number): Book { return this.items[index]; }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) this.listeners.push(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((value: DataChangeListener) => value !== listener);
  }

  change(items: Book[]): void {
    const first = this.items.length;
    const append = first > 0 && items.length >= first &&
      this.items.every((book: Book, i: number) => items[i] === book);
    if (append && items.length === first) return;
    this.items = items;
    const operation: DataOperation = append ?
      { type: DataOperationType.ADD, index: first, count: items.length - first } : { type: DataOperationType.RELOAD };
    this.listeners.forEach((value: DataChangeListener) => value.onDatasetChange([operation]));
  }
}

@ComponentV2
export struct DiscoverPage {
  @Param @Require data: Books;
  @Local slot: number = 0;
  @Local count: number = 0;
  @Local slideAt: number = 0;
  @Local pulling: boolean = false;
  @Local suggested: Book[] = [];
  private source = new RecommendationCards();
  private controller: SwiperController = new SwiperController();

  aboutToAppear(): void {
    this.load();
    this.changed();
  }

  @Computed
  get connected(): boolean { return r.connected; }

  @Computed
  get online(): boolean { return this.connected && (!this.data.discoverError || !!this.data.picks.length); }

  @Monitor('connected')
  load(): void {
    if (this.connected && this.data === r.books && !this.data.picks.length && !this.data.loadingPicks) this.data.discover();
  }

  @Computed
  get picks(): Book[] {
    if (this.online) return this.data.picks;
    const books = offlineTitles(r.copies, this.data.history).filter((b: Book) =>
      !this.data.library || b.library_id === this.data.library);
    return discover(books, daySeed(r.client?.owner ?? '', this.data.library));
  }

  @Monitor('picks')
  changed(): void {
    const next = selection(this.picks);
    const current = this.source.items[this.slot]?.item_id ?? this.data.featured?.item_id;
    const index = current ? next.carousel.findIndex((book: Book) => book.item_id === current) : 0;
    this.source.change(next.carousel);
    this.count = next.carousel.length;
    if (next.strip.length !== this.suggested.length ||
      next.strip.some((book: Book, i: number) => book !== this.suggested[i])) this.suggested = next.strip;
    this.selected(Math.max(index, 0));
  }

  private warm(index: number, target: number): void {
    if (!this.online || this.data !== r.books || target === index || r.tab !== 1) return;
    const next = target + Math.sign(target - index);
    const path = this.source.items[next]?.cover?.url;
    if (path) this.data.warm?.(path, false, true);
  }

  private selected(index: number): void {
    this.slot = Math.min(Math.max(0, this.count - 1), Math.max(0, index));
    this.slideAt = this.slot;
    this.data.featured = this.source.items[this.slot];
    if (this.online && this.count && this.slot >= this.count - 3 && this.data.nextPicks && !this.data.moreError) {
      this.data.morePicks();
    }
  }

  private next(): void {
    if (this.count < 2) return;
    const to = (this.slot + 1) % this.count;
    this.controller.changeIndex(to, r.p.move && (to > 0 || this.count <= 4));
  }

  private proximity(index: number): number {
    return r.p.move ? Math.min(1, Math.abs(index - this.slideAt)) : 0;
  }

  private middle(): number {
    if (this.count <= 7) return (this.count - 1) / 2;
    return Math.min(this.count - 4, Math.max(3, this.slideAt));
  }

  @Builder
  dots() {
    Stack() {
      ForEach([0, 1, 2, 3, 4, 5, 6, 7], (slot: number) => {
        if (slot < this.count) {
          Circle().height(5).width(5).fill(alpha(r.p.ink, 0.2))
            .translate({ x: (Math.max(0, Math.floor(this.middle()) - 3) + slot - this.middle()) * 13 })
            .opacity(Math.min(1, Math.max(0, 4 - Math.abs(Math.max(0, Math.floor(this.middle()) - 3) + slot - this.middle()))))
        }
      }, (slot: number) => String(slot))
      Row().width(5 + Math.abs(this.slideAt - Math.round(this.slideAt)) * 13).height(5).borderRadius(4)
        .backgroundColor(r.p.primary).translate({ x: (this.slideAt - this.middle()) * 13 })
    }.width(106).height(19).padding({ top: 5 }).clip(true).accessibilityLevel('no')
  }

  @Builder
  browse(label: string, icon: Resource, tint: string, scope: string) {
    Row({ space: 7 }) {
      glyph({ icon: icon, color: tint, size: 22 })
      Text(label).fontColor(r.p.ink).fontSize(14).fontWeight(FontWeight.Medium)
    }.layoutWeight(1).height(55).justifyContent(FlexAlign.Center)
      .attributeModifier(new Glass(r.p, 18)).accessibilityGroup(true).onClick(() => r.go('find', scope))
  }

  build() {
    Column() {
      Row() {
        Text('发现').fontSize(24).fontWeight(FontWeight.Bold).fontColor(r.p.ink).layoutWeight(1)
        action({ icon: $r('app.media.ic_search'), label: '找书', color: r.p.ink, tap: () => r.go('find') })
        if (this.online) { libraryChoice(this.data) }
        else if (r.copies.length) { link({ label: '本机下载', tap: () => r.go('downloads') }) }
      }.height(61).width('100%').padding({ left: 19, right: 10 })
      Refresh({ refreshing: this.pulling }) {
        SectionScroll({ index: 1 }) {
          Column() {
            if (!this.online) {
              Row() {
                Text(this.picks.length ? '从本机下载中挑一本听' : '网络未连接').fontSize(14).fontColor(r.p.muted).layoutWeight(1)
                link({ label: '重新连接', tap: () => {
                  if (r.profile && r.localPaused) r.askLocal(r.profile.origin, () => this.data.discover());
                  else if (r.connected) this.data.discover();
                  else r.message('请检查网络连接');
                } })
              }.width('100%').margin({ bottom: 6 })
            }
            if (this.count) {
              Swiper(this.controller) {
                LazyForEach(this.source, (book: Book, index: number) => {
                  Spotlight({ book: book, many: this.count > 1, offline: !this.online, another: () => this.next() })
                    .scale({ x: 1 - this.proximity(index) * 0.075, y: 1 - this.proximity(index) * 0.075 })
                    .opacity(1 - this.proximity(index) * 0.24)
                }, (book: Book) => book.item_id + '/' + (book.media_version_id ?? ''))
              }.width('100%').height(r.contentWidth > 600 ? 226 : 192).loop(false).index(this.slot)
                .indicator(false).itemSpace(8).duration(r.p.move ? 320 : 0).cachedCount(1)
                .onAnimationStart((i: number, target: number) => this.warm(i, target))
                .onChange((i: number) => this.selected(i))
                .onContentDidScroll((selected: number, i: number, position: number) => {
                  if (r.p.move && selected === i && Number.isFinite(position)) {
                    this.slideAt = Math.min(this.count - 1, Math.max(0, i - position));
                  }
                }).onAnimationEnd((i: number) => { this.slideAt = i; })
              if (this.count > 1) { this.dots() }
              if (this.online && this.data.moreError) {
                failure({ message: this.data.moreError, retry: () => this.data.morePicks() })
              }
            } else if (this.data.discoverError && this.connected) {
              failure({ message: this.data.discoverError, retry: () => this.data.discover() })
            } else if (!this.online) {
              hint({ title: '本机没有可离线播放的书', message: '联网后可在书籍详情页下载获授权的书籍。' })
            } else if (this.data.loadingPicks) {
              Column() {
                loading({ label: '正在挑选书籍' })
              }.justifyContent(FlexAlign.Center).width('100%').height(185).backgroundColor(r.p.card).borderRadius(24)
            } else {
              hint({ title: '暂无可播放的书目', message: '可以切换书库再看看。' })
            }
            if (this.online) {
              Row({ space: 10 }) {
                this.browse('作者', $r('app.media.ic_edit_note'), r.p.primary, 'authors')
                this.browse('演播者', $r('app.media.ic_mic'), r.p.orange, 'narrators')
              }.width('100%').padding({ top: 17, bottom: 14 })
            }
            if (this.suggested.length) {
              section({ title: !this.online ? '更多离线书籍' : this.data.unheard ? '还没听过' : '换个故事', label: '查看全部',
                more: () => { if (!this.online) r.go('downloads'); else r.go('find', this.data.unheard ? 'not_started' : ''); } })
              strip({ books: this.suggested })
            }
            if (this.online && this.data.roaming.length) {
              section({ title: '书库漫游', label: '全部书目', more: () => r.go('find') })
              ForEach(this.data.roaming, (book: Book) => {
                BookRow({ book: book })
              }, (book: Book) => book.item_id + '/' + (book.media_version_id ?? ''))
            } else if (this.online && this.count) {
              Row({ space: 13 }) {
                glyph({ icon: $r('app.media.ic_auto_stories'), color: r.p.primary, size: 23 })
                Column({ space: 3 }) {
                  Text('浏览全部书目').fontSize(16).fontColor(r.p.ink)
                  Text(this.data.libraryName).fontSize(13).fontColor(r.p.muted)
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 18 })
              }.width('100%').padding(11).margin({ top: 12 }).onClick(() => r.go('find'))
            }
          }.width('100%').padding({ top: 6, left: 19, right: 19, bottom: reach() })
        }
      }.layoutWeight(1).onRefreshing(() => {
        if (!this.connected) {
          this.pulling = false;
          return;
        }
        this.pulling = true;
        this.data.discover().finally(() => { this.pulling = false; });
      })
    }.width('100%').height('100%')
  }
}

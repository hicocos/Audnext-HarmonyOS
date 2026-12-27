import { Book, people } from '../core/Models';
import { offlineTitles } from '../core/Orders';
import { discover } from '../core/Library';
import { clock } from '../core/Timeline';
import { Books } from '../model/Books';
import { r } from '../model/Reader';
import { action, alpha, caption, Glass, glyph, mix } from './Theme';
import { Cover, coverTint } from './Cover';
import { active, failure, hint, link, loading, reach, section, strip } from './Common';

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
  @Local ink: string = '';
  private get side(): number {
    return Math.max(76, Math.min(174, (r.contentWidth - 38) * (r.contentWidth < 368 ? 0.29 : 0.34)));
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      ForEach([0, 1, 2, 3, 4, 5, 6, 7], (i: number) => {
        Circle().width(this.side + i * 47).height(this.side + i * 47)
          .fill(Color.Transparent).stroke('#15FFFFFF').strokeWidth(0.8)
          .translate({ x: i * 23.5 - 20, y: 37 })
      }, (i: number) => String(i))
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
      .onClick(() => r.go('detail', this.book.item_id))
  }
}

@ComponentV2
export struct DiscoverPage {
  @Param @Require data: Books;
  @Local slot: number = 0;
  @Local pulling: boolean = false;
  private controller: SwiperController = new SwiperController();

  aboutToAppear(): void {
    this.load();
  }

  @Computed
  get online(): boolean { return r.connected; }

  @Monitor('online')
  load(): void {
    this.slot = 0;
    if (r.connected && this.data === r.books && !this.data.picks.length && !this.data.loadingPicks) this.data.discover();
  }

  @Computed
  get picks(): Book[] {
    if (r.connected) return this.data.picks;
    const books = offlineTitles(r.copies, this.data.history).filter((b: Book) =>
      !this.data.library || b.library_id === this.data.library);
    return discover(books, new Date().toDateString()).slice(0, 30);
  }

  private get stripSize(): number {
    return Math.min(Math.max(3, Math.floor(this.picks.length / 2)), 12);
  }

  private carousel(): Book[] {
    const list = this.picks;
    return list.length <= this.stripSize + 1 ? list : list.slice(0, 1).concat(list.slice(1 + this.stripSize));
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
        Scroll() {
          Column() {
            if (!this.online) {
              caption({ text: this.picks.length ? '从本机下载中挑一本听' : '网络未连接', color: r.p.primary })
              Row().height(12)
            }
            if (this.picks.length) {
              Swiper(this.controller) {
                ForEach(this.carousel(), (book: Book) => {
                  Spotlight({ book: book, many: this.carousel().length > 1, another: (): void => { this.controller.showNext(); } })
                }, (book: Book) => book.item_id)
              }.width('100%').height(r.contentWidth > 600 ? 226 : 192).loop(this.carousel().length > 1)
                .indicator(false).itemSpace(10).duration(r.p.move ? 320 : 0).onChange((i: number) => { this.slot = i; })
              Row({ space: 7 }) {
                ForEach(this.carousel().slice(0, 6), (book: Book, i: number) => {
                  Row().width(i === this.slot % 6 ? 10 : 5).height(5).borderRadius(4)
                    .backgroundColor(i === this.slot % 6 ? r.p.primary : alpha(r.p.muted, 0.25))
                }, (b: Book) => b.item_id)
              }.height(20)
            } else if (!this.online) {
              hint({ title: '本机没有可离线播放的书', message: '联网后可在书籍详情页下载获授权的书籍。' })
            } else if (this.data.loadingPicks) {
              loading({})
            } else if (this.data.discoverError) {
              failure({ message: this.data.discoverError, retry: () => this.data.discover() })
            } else {
              hint({ title: '暂无可播放的书目', message: '可以切换书库再看看。' })
            }
            if (this.online) {
              Row({ space: 10 }) {
                this.browse('作者', $r('app.media.ic_edit_note'), r.p.primary, 'authors')
                this.browse('演播者', $r('app.media.ic_mic'), r.p.orange, 'narrators')
              }.width('100%').padding({ top: 17, bottom: 14 })
            }
            if (this.picks.length > 1) {
              section({ title: !this.online ? '更多离线书籍' : this.data.unheard ? '还没听过' : '换个故事', label: '查看全部',
                more: () => { if (!r.connected) r.go('downloads'); else r.go('find', this.data.unheard ? 'not_started' : ''); } })
              strip({ books: this.picks.slice(1, this.stripSize + 1) })
            }
            if (this.online) {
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
        }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
      }.layoutWeight(1).onRefreshing(() => {
        if (!this.online) {
          this.pulling = false;
          return;
        }
        this.pulling = true;
        this.data.discover().finally(() => { this.pulling = false; });
      })
    }.width('100%').height('100%')
  }
}

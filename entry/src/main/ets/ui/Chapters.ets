import { Book, Bookmark, Chapter } from '../core/Models';
import { BookClock, clock } from '../core/Timeline';
import { r } from '../model/Reader';
import { action, alpha, Glass, glyph } from './Theme';
import { hint, link, navRow, ReadingEdges } from './Common';

export class IndexSource implements IDataSource {
  indices: number[] = [];
  private listeners: DataChangeListener[] = [];
  totalCount(): number { return this.indices.length; }
  getData(index: number): number { return this.indices[index]; }
  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) this.listeners.push(listener);
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((v: DataChangeListener) => v !== listener);
  }
  reset(items: number[]): void {
    this.indices = items;
    this.listeners.forEach((v: DataChangeListener) => v.onDataReloaded());
  }
}

@ComponentV2
export struct Chapters {
  @Param @Require book: Book;
  @Param @Require time: BookClock;
  @Param at: number = 0;
  @Param marks: Bookmark[] = [];
  @Param inPlayer: boolean = false;
  @Event reveal: () => void = () => {};
  @Local query: string = '';
  @Local searching: boolean = false;
  @Local reverse: boolean = false;
  @Local onlyMarked: boolean = false;
  @Local count: number = 0;
  @Local firstVisible: number = 0;
  @Local lastVisible: number = -1;
  @Local grouped: boolean = false;
  @Local jumpText: string = '';
  @Local markers: Map<number, string> = new Map();
  private source: IndexSource = new IndexSource();
  private scroller: Scroller = new Scroller();
  private timer: number = -1;

  aboutToAppear(): void {
    this.refresh();
    if (this.inPlayer) this.locate(Math.max(0, this.time.index(this.at) - 1));
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  @Monitor('marks', 'time')
  refresh(): void {
    this.markers.clear();
    for (const m of this.marks) {
      if (m.position.media_version_id !== this.time.data.media_version_id) continue;
      const index = this.time.index(m.position.book_ms);
      if (index >= 0) this.markers.set(index, (this.markers.get(index) ?? '') + ' ' + m.note);
    }
    this.filterRows();
  }

  private filterRows(): void {
    const text = this.query.trim().toLowerCase();
    const rows: number[] = [];
    this.time.sections.forEach((c: Chapter, index: number) => {
      if (this.onlyMarked && this.markers.size > 0 && !this.markers.has(index)) return;
      if (!text || c.title?.toLowerCase().includes(text) || String(index + 1).includes(text) ||
        this.markers.get(index)?.toLowerCase().includes(text)) rows.push(index);
    });
    this.source.reset(this.reverse ? rows.reverse() : rows);
    this.count = rows.length;
  }

  private locate(i: number): void {
    if (!Number.isInteger(i) || i < 0 || i >= this.time.sections.length) return;
    this.jumpText = '';
    this.query = '';
    this.searching = false;
    this.onlyMarked = false;
    this.grouped = false;
    this.filterRows();
    this.reveal();
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.scroller.scrollToIndex(this.reverse ? this.count - 1 - i : i, false, ScrollAlign.START);
    }, 50);
  }

  private groups(): number[] {
    const items: number[] = [];
    for (let i = 0; i < this.time.sections.length; i += 40) items.push(i);
    return items;
  }

  private jump(): void {
    const index = Number(this.jumpText) - 1;
    if (!Number.isInteger(index) || index < 0 || index >= this.time.sections.length) {
      r.message('请输入 1 至 ' + this.time.sections.length + ' 之间的章号');
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    this.locate(index);
  }

  private current(i: number): boolean {
    return r.audio.book?.item_id === this.book.item_id && r.audio.playing && this.time.index(this.at) === i;
  }

  @Builder
  toolbar() {
    Column() {
      Row() {
        Text(this.count + ' 章').fontWeight(600).fontSize(14).fontColor(r.p.ink).maxLines(1).layoutWeight(1)
          .padding({ left: 7 })
        action({ icon: $r('app.media.ic_search'), label: '搜索章节', color: r.p.ink, tap: () => {
          this.searching = !this.searching;
          this.grouped = false;
          if (this.searching) this.reveal();
          else { this.query = ''; this.filterRows(); }
        } })
        action({ icon: this.reverse ? $r('app.media.ic_north') : $r('app.media.ic_south'), label: '切换章节顺序', color: r.p.ink,
          tap: () => {
            this.reverse = !this.reverse;
            this.filterRows();
            if (!this.grouped && this.count) this.scroller.scrollToIndex(0);
          } })
        if (this.markers.size) {
          action({ icon: this.onlyMarked ? $r('app.media.ic_bookmark_filled') : $r('app.media.ic_bookmark'),
            label: '只看有书签的章节', color: this.onlyMarked ? r.p.primary : r.p.ink, tap: () => {
              this.onlyMarked = !this.onlyMarked;
              this.filterRows();
            }, size: 20 })
        }
        if (this.time.sections.length > 40) {
          action({ icon: $r('app.media.ic_grid_view'), label: '快速跳章', color: r.p.ink, tap: () => {
            this.grouped = !this.grouped;
            this.searching = false;
            this.jumpText = '';
            if (this.grouped) this.reveal();
          } })
        }
        Row({ space: 4 }) {
          glyph({ icon: $r('app.media.ic_my_location'), color: r.p.primary, size: 17 })
          if (r.width >= 355 && !this.markers.size) {
            Text('定位').fontColor(r.p.primary).fontSize(14)
          }
        }.padding({ left: 6, right: 6 }).height(44).opacity(this.at > 0 ? 1 : 0.45)
          .accessibilityText('定位到当前章节').onClick(() => this.locate(Math.max(0, this.time.index(this.at))))
      }.width('100%').height(47)
      if (this.searching) {
        TextInput({ text: this.query, placeholder: '搜索章节、序号或书签' }).fontSize(15).height(46)
          .fontColor(r.p.ink).placeholderColor(r.p.muted).backgroundColor(r.p.light)
          .margin({ bottom: 5 }).onChange((text: string) => {
            this.query = text;
            this.filterRows();
            if (this.count) this.scroller.scrollToIndex(0);
          })
      }
    }.width('100%').padding({ left: 7, right: 7, top: 2, bottom: 2 }).attributeModifier(new Glass(r.p, 24,
      r.p.clear ? alpha(r.p.surface, 0.43) : r.p.light))
  }

  @Builder
  line(chapter: Chapter, index: number) {
    Column() {
      Row({ space: 5 }) {
        if (this.current(index)) {
          Stack() {
            glyph({ icon: $r('app.media.ic_graphic_eq'), color: r.p.primary, size: 20 })
          }.width(36)
        } else {
          Text(String(index + 1)).fontColor(r.p.muted).fontSize(13).width(36).maxLines(1)
        }
        Text(chapter.title || '第 ' + (index + 1) + ' 章')
          .fontColor(this.current(index) ? r.p.primary : r.p.ink).fontSize(15)
          .fontWeight(this.current(index) ? FontWeight.Bold : FontWeight.Normal)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.markers.has(index)) {
          glyph({ icon: $r('app.media.ic_bookmark_filled'), color: r.p.primary, size: 16 })
        }
        Text(clock(chapter.end_ms - chapter.start_ms)).fontSize(13).fontColor(r.p.muted)
      }.width('100%').constraintSize({ minHeight: 56 }).padding({ top: 8, bottom: 8 })
      if (this.time.index(this.at) === index && this.at > chapter.start_ms) {
        Row().height(2).width(Math.min(100, (this.at - chapter.start_ms) * 100 /
          (chapter.end_ms - chapter.start_ms)) + '%').backgroundColor(r.p.primary)
      } else {
        Divider().strokeWidth(0.5).color(alpha(r.p.hairline, 0.76))
      }
    }.alignItems(HorizontalAlign.Start).width('100%').accessibilityGroup(true)
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture().onAction(() => r.mark(this.book, this.time.point(chapter.start_ms))),
        TapGesture().onAction(() => r.play(this.book, chapter.start_ms, true))
      ))
  }

  build() {
    Column() {
      this.toolbar()
      if (this.grouped) {
        Row({ space: 8 }) {
          TextInput({ text: this.jumpText, placeholder: '输入章号，1–' + this.time.sections.length })
            .type(InputType.Number).maxLength(8).height(46).fontSize(15).fontColor(r.p.ink).placeholderColor(r.p.muted)
            .backgroundColor(r.p.light).layoutWeight(1).enterKeyType(EnterKeyType.Go)
            .onChange((value: string) => { this.jumpText = value; }).onSubmit(() => this.jump())
          link({ label: '跳转', tap: () => this.jump() })
        }.width('100%').margin({ top: 9, bottom: 4 })
        List() {
          ForEach(this.groups(), (index: number) => {
            ListItem() {
              navRow({ icon: $r('app.media.ic_format_list_numbered'),
                name: '第 ' + (index + 1) + ' 至 ' + Math.min(index + 40, this.time.sections.length) + ' 章',
                tap: () => this.locate(this.reverse ? Math.min(index + 39, this.time.sections.length - 1) : index) })
            }
          }, (i: number) => String(i))
        }.width('100%').layoutWeight(1).divider({ strokeWidth: 0.6, color: r.p.hairline })
      } else if (this.count > 0) {
        Stack() {
          List({ scroller: this.scroller }) {
            LazyForEach(this.source, (index: number) => {
              ListItem() {
                this.line(this.time.sections[index], index)
              }
            }, (index: number) => 'chapter-' + index)
          }.width('100%').height('100%').cachedCount(6).scrollBar(BarState.Auto)
            .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
            .onScrollIndex((first: number, last: number) => {
              this.firstVisible = first;
              this.lastVisible = last;
            })
          if (r.p.move && !r.prefs.solid) {
            ReadingEdges({ above: this.firstVisible > 0, below: this.lastVisible >= 0 && this.lastVisible + 1 < this.count })
          }
        }.width('100%').layoutWeight(1)
      } else {
        hint({ title: '没有匹配的章节' })
      }
    }.width('100%').height('100%')
  }
}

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
  @Local picked?: Chapter;
  @Local query: string = '';
  @Local searching: boolean = false;
  @Local reverse: boolean = false;
  @Local onlyMarked: boolean = false;
  @Local count: number = 0;
  @Local toolbarWidth: number = 320;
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
    if (!this.markers.size) this.onlyMarked = false;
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
    return r.audio.playing && !r.audio.loading && !r.audio.error && r.audio.book?.item_id === this.book.item_id &&
      r.audio.book?.media_version_id === this.time.data.media_version_id && this.time.index(this.at) === i;
  }

  private get compact(): boolean {
    const scale = r.prefs.font > 0 ? r.prefs.font / 100 : r.context?.config.fontSizeScale ?? 1;
    return this.toolbarWidth < 322 || scale > 1.15 || this.markers.size > 0;
  }

  private get canLocate(): boolean {
    return (this.at > 0 || this.inPlayer || (this.book.item_id === r.audio.book?.item_id &&
      this.time.data.media_version_id === r.audio.book?.media_version_id)) && this.time.index(this.at) >= 0;
  }

  private firstMatch(): void {
    this.grouped = false;
    this.filterRows();
    if (this.query.trim() || this.onlyMarked) this.reveal();
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      if (!this.grouped && this.count) this.scroller.scrollToIndex(0);
    }, 32);
  }

  @Builder
  toolbar() {
    Column() {
      Row() {
        Text(this.count + ' 章').fontWeight(600).fontSize(14).fontColor(r.p.ink).maxLines(1).layoutWeight(1)
          .padding({ left: 7 })
        if (this.markers.size) {
          action({ icon: this.onlyMarked ? $r('app.media.ic_bookmark_filled') : $r('app.media.ic_bookmark'),
            label: this.onlyMarked ? '显示全部章节' : '仅看有书签的章节', color: this.onlyMarked ? r.p.primary : r.p.muted,
            tap: () => {
              this.onlyMarked = !this.onlyMarked;
              this.firstMatch();
            }, size: 21 })
        }
        action({ icon: this.searching ? $r('app.media.ic_close') : $r('app.media.ic_search'),
          label: this.searching ? '退出章节搜索' : '搜索章节', color: this.searching ? r.p.primary : r.p.muted, tap: () => {
            this.searching = !this.searching;
            this.grouped = false;
            if (this.searching) this.reveal();
            else { this.query = ''; this.filterRows(); }
          } })
        action({ icon: this.reverse ? $r('app.media.ic_north') : $r('app.media.ic_south'),
          label: this.reverse ? '改为正序' : '改为倒序', color: this.reverse ? r.p.primary : r.p.muted,
          tap: () => {
            this.reverse = !this.reverse;
            this.filterRows();
            if (!this.grouped && this.count) this.scroller.scrollToIndex(0);
          } })
        if (this.time.sections.length > 40) {
          action({ icon: this.grouped ? $r('app.media.ic_close') : $r('app.media.ic_grid_view'),
            label: this.grouped ? '退出目录分组' : '选择目录分组', color: this.grouped ? r.p.primary : r.p.muted,
            tap: () => {
              this.grouped = !this.grouped;
              this.jumpText = '';
              if (this.grouped) this.reveal();
            } })
        }
        Row({ space: 4 }) {
          glyph({ icon: $r('app.media.ic_my_location'), color: r.p.primary, size: this.compact ? 22 : 17 })
          if (!this.compact) { Text('定位').fontColor(r.p.primary).fontSize(14) }
        }.padding({ left: 6, right: 6 }).height(46).constraintSize({ minWidth: 46 }).justifyContent(FlexAlign.Center)
          .enabled(this.canLocate).opacity(this.canLocate ? 1 : 0.45)
          .accessibilityText('定位当前章').onClick(() => this.locate(this.time.index(this.at)))
      }.width('100%').height(47).onAreaChange((_old: Area, area: Area) => { this.toolbarWidth = Number(area.width); })
      if (this.searching && !this.grouped) {
        TextInput({ text: this.query, placeholder: this.markers.size ? '章名、序号或笔记' : '章节标题或序号' })
          .fontSize(15).height(46).maxLength(120)
          .fontColor(r.p.ink).placeholderColor(r.p.muted).backgroundColor(r.p.light)
          .margin({ bottom: 5 }).onChange((text: string) => {
            this.query = text;
            this.firstMatch();
          })
      }
    }.width('100%').padding({ left: 7, right: 7, top: 2, bottom: 2 }).attributeModifier(new Glass(r.p, 24,
      r.p.clear ? alpha(r.p.surface, 0.43) : r.p.light))
  }

  @Monitor('time')
  closeOptions(): void { this.picked = undefined; }

  @Computed
  get points(): Bookmark[] {
    const chapter = this.picked;
    if (!chapter) return [];
    return this.marks.filter((mark: Bookmark) => mark.position.media_version_id === this.time.data.media_version_id &&
      mark.position.book_ms >= chapter.start_ms && mark.position.book_ms < chapter.end_ms);
  }

  private addNote(edit: boolean): void {
    const chapter = this.picked;
    if (!chapter) return;
    this.picked = undefined;
    r.mark(this.book, this.time.point(chapter.start_ms));
    if (!edit) r.run(() => r.saveMark(''));
  }

  private loop(): void {
    const chapter = this.picked;
    const player = r.player;
    if (!player || !chapter || !this.inPlayer || r.audio.loading || r.audio.error || r.audio.message === '已听完' ||
      r.audio.book?.item_id !== this.book.item_id || r.audio.book?.media_version_id !== this.time.data.media_version_id) {
      r.message('当前音频不可用，请重试');
      return;
    }
    player.repeat(chapter.start_ms, chapter.end_ms);
    this.picked = undefined;
    r.panel = '';
    player.seek(chapter.start_ms);
    player.play();
  }

  private playPoint(mark: Bookmark): void {
    this.picked = undefined;
    if (!this.inPlayer) {
      r.play(this.book, mark.position.book_ms);
      return;
    }
    if (r.audio.book?.item_id !== this.book.item_id || r.audio.book?.media_version_id !== mark.position.media_version_id) {
      r.message('音频版本已变化，请重新打开目录');
      return;
    }
    r.panel = '';
    r.player?.seek(mark.position.book_ms);
  }

  @Builder
  chapterActions() {
    if (this.picked) {
      Scroll() {
        Column() {
          Text(this.picked.title || '章节操作').fontSize(20).fontColor(r.p.ink).fontWeight(600)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(clock(this.picked.start_ms) + ' – ' + clock(this.picked.end_ms)).fontColor(r.p.muted).fontSize(14)
            .width('100%').margin({ top: 6, bottom: 12 })
          navRow({ icon: $r('app.media.ic_bookmark_add'), name: '在章首加书签', tap: () => this.addNote(false) })
          navRow({ icon: $r('app.media.ic_edit_note'), name: '写本章笔记', tap: () => this.addNote(true) })
          if (this.inPlayer && this.picked.end_ms - this.picked.start_ms >= 2000) {
            navRow({ icon: $r('app.media.ic_repeat'), name: '循环本章', tap: () => this.loop() })
            Text('将从章首开始，取消按章节定时').fontSize(13).fontColor(r.p.muted).margin({ left: 14, bottom: 6 })
          }
          if (this.points.length) {
            Text('本章书签').fontSize(16).fontColor(r.p.ink).fontWeight(600).margin({ top: 14, bottom: 4 })
            ForEach(this.points, (mark: Bookmark) => {
              Row({ space: 10 }) {
                glyph({ icon: $r('app.media.ic_play_arrow'), color: r.p.primary, size: 22 })
                Text(mark.note).fontColor(r.p.ink).fontSize(15).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Text(clock(mark.position.book_ms)).fontSize(13).fontColor(r.p.muted)
              }.width('100%').constraintSize({ minHeight: 54 }).padding(10).accessibilityGroup(true)
                .onClick(() => this.playPoint(mark))
            }, (mark: Bookmark) => mark.bookmark_id + '/' + mark.revision)
          }
        }.width('100%').padding({ left: 21, right: 21, top: 16, bottom: r.bottom + 20 }).alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: Math.max(140, r.height * 0.7) })
    }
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
        Text(clock(chapter.end_ms - chapter.start_ms)).fontSize(13).fontColor(this.current(index) ? r.p.primary : r.p.muted)
      }.width('100%').constraintSize({ minHeight: 56 }).padding({ top: 8, bottom: 8, right: 9 })
      if (this.time.index(this.at) === index && this.at > chapter.start_ms) {
        Row().height(2).width(Math.min(100, (this.at - chapter.start_ms) * 100 /
          (chapter.end_ms - chapter.start_ms)) + '%').backgroundColor(r.p.primary)
      } else {
        Divider().strokeWidth(0.5).color(alpha(r.p.hairline, 0.76))
      }
    }.alignItems(HorizontalAlign.Start).width('100%').accessibilityGroup(true)
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture().onAction(() => { this.picked = chapter; }),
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
      .bindSheet(!!this.picked, this.chapterActions(), {
        height: SheetSize.FIT_CONTENT, dragBar: true, showClose: true, backgroundColor: r.p.surface,
        onDisappear: () => { this.picked = undefined; }
      })
  }
}

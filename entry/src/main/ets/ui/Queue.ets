import { QueueItem } from '../core/Player';
import { clock } from '../core/Timeline';
import { r } from '../model/Reader';
import { caption, glyph } from './Theme';
import { link } from './Common';
import { IndexSource } from './Chapters';

@ComponentV2
export struct QueueDirectory {
  @Param current: number = 0;
  @Param order: number = 0;
  @Local rows: QueueItem[] = [];
  private controller: Scroller = new Scroller();
  private source: IndexSource = new IndexSource();
  private timer = -1;

  aboutToAppear(): void { this.refresh(); }

  @Monitor('order')
  refresh(): void {
    this.rows = r.player?.lineup ?? [];
    this.source.reset(this.rows.map((_item: QueueItem, index: number) => index));
    this.locate();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  @Monitor('current')
  locate(): void {
    clearTimeout(this.timer);
    this.timer = setTimeout((): void => { this.controller.scrollToIndex(Math.max(0, this.current - 1)); }, 60);
  }

  private quit(): void {
    r.panel = '';
    if (r.expanded) r.back();
    r.player?.stop();
  }

  @Builder
  row(index: number) {
    Row({ space: 12 }) {
      glyph({ icon: index === this.current && r.audio.playing && !r.audio.loading ?
        $r('app.media.ic_graphic_eq') : $r('app.media.ic_play_arrow'),
        color: index === this.current ? r.p.primary : r.p.muted, size: 22 })
      Column({ space: 5 }) {
        Text(this.rows[index].title || '第 ' + (index + 1) + ' 条').fontSize(16)
          .maxLines(2).fontColor(index === this.current ? r.p.primary : r.p.ink)
          .fontWeight(index === this.current ? 600 : 500).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.rows[index].album) { caption({ text: this.rows[index].album!, color: r.p.muted, size: 13 }) }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.rows[index].duration) {
        caption({ text: clock(this.rows[index].duration!), color: r.p.muted, size: 13 })
      }
    }.width('100%').constraintSize({ minHeight: 64 }).padding(10).borderRadius(15)
      .backgroundColor(index === this.current ? r.p.selected : Color.Transparent)
      .accessibilityGroup(true).onClick(() => {
        r.panel = '';
        r.player?.selectQueue(index, true);
      })
  }

  build() {
    Column() {
      Row() {
        caption({ text: '第 ' + (this.current + 1) + ' 条 · 共 ' + this.rows.length + ' 条', color: r.p.muted })
        Blank()
        link({ label: '结束连播', tap: () => this.quit() })
      }.width('100%').padding({ left: 5 })
      List({ scroller: this.controller, space: 5 }) {
        LazyForEach(this.source, (index: number) => {
          ListItem() { this.row(index) }
        }, (index: number) => 'queue-' + this.order + '-' + index)
      }.width('100%').layoutWeight(1).cachedCount(5).scrollBar(BarState.Auto)
    }.width('100%').height('100%')
  }
}

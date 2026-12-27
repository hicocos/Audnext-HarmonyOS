import { Cancellation } from '../core/Cancel';
import { albumIds, downloadChoices } from '../core/Downloads';
import { permitted } from '../core/Library';
import { Book, Collection } from '../core/Models';
import { explain } from '../core/Site';
import { clock } from '../core/Timeline';
import { r } from '../model/Reader';
import { failure, hint, link, loading } from './Common';
import { Cover } from './Cover';
import { ReaderSheet } from './Drawer';
import { caption, glyph } from './Theme';

@ComponentV2
export struct DownloadPicker {
  @Param @Require list: Collection;
  @Param @Require generation: number;
  @Local books: Book[] = [];
  @Local selected: Set<string> = new Set();
  @Local busy: boolean = true;
  @Local total: number = 0;
  @Local checked: number = 0;
  @Local issue: string = '';
  @Local shown: number = 36;
  private signal: Cancellation = new Cancellation();

  aboutToAppear(): void { this.load(); }

  aboutToDisappear(): void { this.signal.cancel(); }

  @Monitor('generation', 'list')
  changed(): void { this.load(); }

  private async load(): Promise<void> {
    this.signal.cancel();
    const signal = new Cancellation();
    this.signal = signal;
    this.issue = '';
    this.busy = true;
    this.checked = 0;
    this.shown = 36;
    this.books = [];
    const client = r.client;
    try {
      if (!client || !r.connected || !r.profile) throw new Error('请联网检查书籍下载权限');
      const ids = albumIds(this.list.items ?? [], r.copies);
      this.total = ids.length;
      const items = await downloadChoices(ids, r.profile.site, signal,
        (item: string, cancel: Cancellation) => r.detail(item, cancel), (n: number) => { this.checked = n; });
      if (client !== r.client || signal.stopped) return;
      this.books = items;
      this.selected = new Set(items.map((book: Book) => book.item_id));
    } catch (e) {
      if (!signal.stopped && client === r.client) this.issue = explain(e as Error);
    } finally {
      if (this.signal === signal && !signal.stopped) this.busy = false;
    }
  }

  @Computed
  get possible(): Book[] {
    if (!r.mayDownload) return [];
    return this.books.filter((b: Book) => !r.local(b.item_id) && permitted(r.grants, b));
  }

  @Computed
  get chosen(): Book[] {
    return this.possible.filter((book: Book) => this.selected.has(book.item_id));
  }

  private enqueue(): void {
    if (!r.profile || !r.downloads || !this.chosen.length) return;
    try {
      const count = r.downloads.enqueueList(r.profile.site, this.chosen, r.grants);
      r.message(count ? '已将 ' + count + ' 本书加入下载队列' : '没有可新增的任务');
      if (count) r.go('downloads');
    } catch (e) {
      r.message(explain(e as Error));
    }
  }

  @Builder
  row(book: Book) {
    Row({ space: 11 }) {
      Cover({ book: book, radius: 9 }).width(44).height(44)
      Column({ space: 4 }) {
        Text(book.title).fontSize(16).fontColor(r.p.ink).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (book.duration_ms) { caption({ text: clock(book.duration_ms), color: r.p.muted }) }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      glyph({ icon: this.selected.has(book.item_id) ? $r('app.media.ic_check_circle_filled') :
        $r('app.media.ic_radio_button_unchecked'), color: this.selected.has(book.item_id) ? r.p.primary : r.p.muted, size: 23 })
    }.width('100%').padding({ top: 8, bottom: 8, right: 5 }).accessibilityGroup(true)
      .accessibilityText(book.title + (this.selected.has(book.item_id) ? '，已选' : '，未选'))
      .onClick(() => {
        if (this.selected.has(book.item_id)) this.selected.delete(book.item_id);
        else this.selected.add(book.item_id);
      })
  }

  build() {
    ReaderSheet({ title: '批量下载', scroll: false }) {
      Column({ space: 8 }) {
        if (this.issue) {
          failure({ message: this.issue, retry: () => this.load() })
        } else if (this.busy) {
          loading({ label: '正在检查下载权限  ' + this.checked + ' / ' + this.total })
        } else if (!this.possible.length) {
          hint({ title: r.connected ? '没有可新增的任务' : '当前离线',
            message: r.connected ? '已跳过单集、已有副本和无法下载的书籍。' : '请联网后重新检查。' })
          if (r.copies.length) { link({ label: '查看下载', tap: () => r.go('downloads') }) }
        } else {
          Row() {
            Text('已选 ' + this.chosen.length + ' / ' + this.possible.length + ' 本')
              .fontSize(16).fontWeight(500).fontColor(r.p.ink).layoutWeight(1)
            link({ label: this.chosen.length === this.possible.length ? '取消全选' : '全选', tap: () => {
              this.selected = this.chosen.length === this.possible.length ? new Set<string>() :
                new Set(this.possible.map((book: Book) => book.item_id));
            } })
          }.width('100%')
          caption({ text: (r.prefs.wifiOnly ? '仅在 Wi-Fi 下下载。' : '允许使用移动流量下载。') +
            '下载前会逐本检查授权和可用空间。', color: r.p.muted })
          List() {
            ForEach(this.possible.slice(0, this.shown), (book: Book) => {
              ListItem() { this.row(book) }
            }, (book: Book) => book.item_id + '/' + book.media_version_id)
          }.width('100%').height(Math.min(this.possible.length * 64, Math.max(76, r.height - r.top - r.bottom - 286)))
            .onReachEnd(() => { this.shown += 36; })
          Button('下载所选书籍').width('100%').height(49).fontSize(16).enabled(this.chosen.length > 0)
            .fontColor(r.p.onPrimary).backgroundColor(r.p.primary).onClick(() => this.enqueue())
        }
      }.width('100%').padding({ left: 19, right: 19, bottom: r.bottom + 16 })
    }
  }
}

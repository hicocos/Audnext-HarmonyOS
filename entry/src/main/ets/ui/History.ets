import { TabBody } from './TabBody';
import { Book, Device, Page } from '../core/Models';
import { Checkpoint, Period, periods, stamp } from '../core/History';
import { allPages, catalog, params } from '../core/Library';
import { explain, safeId } from '../core/Site';
import { Resume } from '../core/Sync';
import { BookClock, clock } from '../core/Timeline';
import { r, Route } from '../model/Reader';
import { Books } from '../model/Books';
import { action, caption, glyph } from './Theme';
import { backTitle, BookRow, failure, header, hint, link, loading, navRow, reach, Segments } from './Common';
import { ConfirmSheet, ReaderSheet } from './Drawer';

@ComponentV2
export struct HistoryPage {
  @Param @Require data: Books;
  @Local tab: number = 0;
  @Local books: Book[] = [];
  @Local records: Resume[] = [];
  @Local moreLocal: boolean = false;
  @Local busy: boolean = false;
  @Local error: string = '';
  @Local next: string = '';
  private ticket = 0;
  private scroller = new Scroller();

  aboutToAppear(): void {
    this.switchTo(r.connected ? 0 : 2);
  }

  private choose(index: number): void {
    if (this.tab === index) return;
    this.scroller.scrollToIndex(0);
    this.switchTo(index);
  }

  private switchTo(tab: number): void {
    this.ticket++;
    this.busy = false;
    this.tab = tab;
    this.next = '';
    this.error = '';
    this.books = [];
    if (tab < 2) this.load();
    else {
      this.records = [];
      this.local();
    }
  }

  @Monitor('data.history')
  updated(): void {
    if (this.tab === 2 && this.data === r.books) this.local();
  }

  private local(more: boolean = false): void {
    const offset = more ? this.records.length : 0;
    const page = more ? 48 : Math.max(48, this.records.length);
    const values = r.journal?.history(page + 1, offset) ?? [];
    this.moreLocal = values.length > page;
    this.records = (more ? this.records : []).concat(values.slice(0, page));
  }

  private async load(): Promise<void> {
    if (this.busy || this.tab === 2) return;
    this.busy = true;
    const id = ++this.ticket;
    this.error = '';
    try {
      const page = await r.client!.get<Page<Book>>(catalog({ progress: this.tab ? 'in_progress' : 'completed',
        limit: 48, numbered: false, cursor: this.next }));
      if (id !== this.ticket) return;
      const old = new Set(this.books.map((b: Book) => b.item_id));
      this.books = this.books.concat(page.items.filter((b: Book) => !old.has(b.item_id)));
      this.next = page.next_cursor && page.next_cursor !== this.next ? page.next_cursor : '';
    } catch (e) {
      if (id === this.ticket) this.error = explain(e as Error);
    } finally {
      if (id === this.ticket) this.busy = false;
    }
  }

  build() {
    Column() {
      header({ title: '收听历史' })
      Column() {
        Segments({ labels: ['已听完', '在听', '本机记录'], index: this.tab, choose: (i: number) => this.choose(i) })
        Column() {
          TabBody({ index: this.tab, count: 3, choose: (i: number) => this.choose(i) }) {
            List({ scroller: this.scroller }) {
              if (this.tab === 2) {
                if (!this.records.length) {
                  ListItem() { hint({ title: '此设备没有收听记录' }) }
                }
                ForEach(this.records, (v: Resume) => {
                  ListItem() {
                    BookRow({ book: v.book, subtitle: stamp(v.at) + ' · ' + clock(v.position.book_ms) + (v.pending ? ' · 本机进度' : ''),
                      open: () => r.go('activity', v.book.item_id, v.book.title) })
                  }
                }, (v: Resume) => v.book.item_id + '/' + v.at + '/' + v.pending)
                if (this.moreLocal) {
                  ListItem() { link({ label: '加载更多', tap: () => this.local(true) }) }
                }
              } else {
                ForEach(this.books, (book: Book) => {
                  ListItem() { BookRow({ book: book, open: () => r.go('activity', book.item_id, book.title) }) }
                }, (book: Book) => book.item_id + '/' + book.card?.progress_ms)
                if (this.error) {
                  ListItem() { failure({ message: this.error, retry: () => this.load() }) }
                } else if (this.busy) {
                  ListItem() { loading({}) }
                } else if (!this.books.length) {
                  ListItem() { hint({ title: '暂无记录' }) }
                } else if (this.next) {
                  ListItem() { link({ label: '加载更多', tap: () => this.load() }) }
                }
              }
              ListItem() { Column().height(reach()) }
            }.width('100%').layoutWeight(1).margin({ top: 14 }).scrollBar(BarState.Off)
              .onReachEnd(() => { if (this.next && !this.error) this.load(); })
          }
        }.layoutWeight(1)
      }.width('100%').layoutWeight(1).padding({ left: 19, right: 19, top: 5 })
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct ActivityPage {
  @Param @Require route: Route;
  @Local book?: Book;
  @Local timeline?: BookClock;
  @Local devices: Device[] = [];
  @Local events: Checkpoint[] = [];
  @Local next: string = '';
  @Local busy: boolean = false;
  @Local error: string = '';
  @Local expanded?: Period;
  @Local removing?: Checkpoint;
  @Local saving: boolean = false;
  @Local pending: boolean = false;

  aboutToAppear(): void {
    this.load();
    const client = r.client!;
    client.get<Book>('items/' + safeId(this.route.arg)).then((b: Book) => {
      if (b.item_id !== this.route.arg) return;
      this.book = b;
      if (b.timeline) this.timeline = new BookClock(b.timeline);
    }).catch(() => {});
    allPages<Device>(client, 'devices').then((list: Device[]) => { this.devices = list; }).catch(() => {});
  }

  @Computed
  get groups(): Period[] {
    return periods(this.events);
  }

  private device(id: string): string {
    if (id === r.profile?.deviceId) return '本机';
    return this.devices.find((v: Device) => v.device_id === id)?.name ?? '其他设备';
  }

  private path(): string {
    return 'items/' + safeId(this.route.arg) + '/history';
  }

  private async load(more: boolean = false): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    this.pending = !!r.journal?.recent(this.route.arg)?.pending;
    try {
      const page = await r.client!.get<Page<Checkpoint>>(this.path() + params({ limit: '80', cursor: more ? this.next : undefined }));
      this.events = more ? this.events.concat(page.items) : page.items;
      this.next = page.next_cursor && (!more || this.next !== page.next_cursor) ? page.next_cursor : '';
    } catch (e) {
      this.error = explain(e as Error);
    } finally {
      this.busy = false;
    }
  }

  private async hide(): Promise<void> {
    if (this.saving || !this.removing) return;
    this.saving = true;
    const client = r.client;
    const key = this.removing.event_id;
    try {
      await client!.json<Object>('DELETE', this.path() + '/' + safeId(key));
      if (r.client !== client) return;
      this.events = this.events.filter((e: Checkpoint) => e.event_id !== key);
      if (r.panel === 'hideEvent') r.panel = '';
      r.message('已隐藏收听记录');
    } finally {
      this.saving = false;
    }
  }

  @Builder
  interval(v: Period) {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 6 }) {
          caption({ text: stamp(v.latest.client_at ?? v.latest.committed_at) + ' · ' + this.device(v.latest.device_id),
            color: r.p.muted, size: 13 })
          Text(this.timeline?.data.media_version_id === v.start.media_version_id ?
            this.timeline!.chapter(v.start.book_ms).title : this.timeline ? '其他音频版本' : '历史片段')
            .fontColor(r.p.ink).fontSize(16).fontWeight(600).maxLines(2)
          caption({ text: clock(v.start.book_ms) + ' 至 ' + clock(v.latest.position.book_ms), color: r.p.muted })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.timeline?.data.media_version_id === v.start.media_version_id && this.book) {
          Button({ type: ButtonType.Circle }) {
            glyph({ icon: $r('app.media.ic_play_arrow'), color: r.p.primary })
          }.backgroundColor(r.p.selected).width(48).height(48).padding(0).accessibilityText('从这段开头播放')
            .onClick(() => r.play(this.book!, v.start.book_ms))
        }
      }.width('100%')
      Row() {
        caption({ text: '实际收听 ' + clock(v.heard), color: r.p.primary })
        Blank()
        link({ label: v.events.length + ' 条记录', tap: () => {
          this.expanded = v;
          r.panel = 'events';
        } })
      }.width('100%')
    }.width('100%').padding({ top: 15, left: 16, right: 16, bottom: 4 }).borderRadius(18).backgroundColor(r.p.card)
  }

  @Builder
  details() {
    ReaderSheet({ title: '收听片段', scroll: false }) {
      List() {
        ForEach(this.expanded?.events ?? [], (e: Checkpoint) => {
          ListItem() {
            Row({ space: 10 }) {
              Column({ space: 4 }) {
                Text(clock(e.interval_start.book_ms) + ' 至 ' + clock(e.position.book_ms)).fontColor(r.p.ink).fontSize(16)
                caption({ text: stamp(e.client_at ?? e.committed_at) + ' · 实际收听 ' + clock(e.listened_ms), color: r.p.muted })
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              action({ icon: $r('app.media.ic_visibility_off'), label: '隐藏记录', color: r.p.muted, tap: () => {
                this.removing = e;
                r.panel = 'hideEvent';
              } })
            }.width('100%').padding({ top: 8, bottom: 8 })
          }
        }, (e: Checkpoint) => e.event_id)
      }.width('100%').height(Math.min(r.height * 0.63, (this.expanded?.events.length ?? 1) * 74 + r.bottom + 20))
        .padding({ bottom: r.bottom + 15, left: 19, right: 19 })
    }
  }

  build() {
    Stack() {
      Column() {
        Row() {
          backTitle({ title: '收听明细' })
          action({ icon: $r('app.media.ic_refresh'), label: '刷新明细', color: r.p.ink, tap: () => this.load() })
        }.width('100%').padding({ left: 6, right: 6 })
        List({ space: 10 }) {
          ListItem() {
            Column({ space: 6 }) {
              Text(this.book?.title ?? this.route.label).fontColor(r.p.ink).fontWeight(600).fontSize(20)
                .onClick(() => r.go('detail', this.route.arg))
              if (this.pending) {
                navRow({ icon: $r('app.media.ic_cloud_upload'), name: '本机还有未同步的记录', tap: () => r.go('sync') })
              }
              caption({ text: '按最近提交时间排列，已合并同一设备的连续片段。', color: r.p.muted })
            }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 7, bottom: 8 })
          }
          ForEach(this.groups, (v: Period) => {
            ListItem() { this.interval(v) }
          }, (v: Period) => v.latest.event_id + '/' + v.events.length)
          if (this.busy) { ListItem() { loading({}) } }
          else if (this.error) { ListItem() { failure({ message: this.error, retry: () => this.load(!!this.next) }) } }
          else if (this.next) { ListItem() { link({ label: '加载更多', tap: () => this.load(true) }) } }
          else if (!this.groups.length) {
            ListItem() { hint({ title: '本书还没有收听明细', message: '已确认的收听片段会出现在这里。' }) }
          }
          ListItem() { Row().height(reach()) }
        }.width('100%').layoutWeight(1).padding({ left: 19, right: 19 }).scrollBar(BarState.Off)
      }.width('100%').height('100%')
      if (this.route.key === r.routes[r.routes.length - 1]?.key) {
        if (r.panel === 'events' && this.expanded) { this.details() }
        else if (r.panel === 'hideEvent') {
          ConfirmSheet({ title: '隐藏这条收听记录？', label: '隐藏', description: '这条记录将从账号的收听明细中隐藏。续听位置不会改变。',
            confirm: () => r.run(() => this.hide()), busy: this.saving, dismiss: () => { r.panel = 'events'; } })
        }
      }
    }.width('100%').height('100%')
  }
}

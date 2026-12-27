import { Book, Bookmark, Point } from '../core/Models';
import { asMark, Comparison, dirty, Note } from '../core/Notes';
import { bookmarkText, clock } from '../core/Timeline';
import { ApiError, NetworkError, safeId } from '../core/Site';
import { Books } from '../model/Books';
import { r, Route } from '../model/Reader';
import { MarkGroup, noteGroups, noteOrder } from '../core/Excerpts';
import { NoteExport } from './NoteExport';
import { action, caption, glyph } from './Theme';
import { backTitle, hint, link, navRow, reach, switchRow } from './Common';
import { ConfirmSheet, option, ReaderSheet } from './Drawer';

@ComponentV2
export struct NoteEditor {
  @Param @Require book: Book;
  @Param @Require point: Point;
  @Param @Require original: Bookmark | undefined;
  @Local draft: string = '';
  @Local deleting: boolean = false;
  @Local discard: boolean = false;

  aboutToAppear(): void {
    this.draft = this.original?.note ?? '';
  }

  private close(): void {
    if (this.draft !== (this.original?.note ?? '')) this.discard = true;
    else r.panel = '';
  }

  build() {
    if (this.discard) {
      ConfirmSheet({ title: '放弃当前修改？', label: '放弃', description: '尚未保存的笔记内容会丢失。',
        dismiss: () => { this.discard = false; }, confirm: () => { r.panel = ''; } })
    } else if (this.deleting) {
      ConfirmSheet({ title: '删除书签', description: '删除《' + this.book.title + '》在 ' + clock(this.point.book_ms) + ' 的书签和笔记？',
        label: '删除', dismiss: () => { this.deleting = false; }, confirm: () => r.run(() => r.saveMark('', true)) })
    } else {
      ReaderSheet({ title: this.original ? '编辑书签' : '写听书笔记', dismiss: () => this.close() }) {
        Text(this.book.title).width('100%').fontColor(r.p.ink).fontSize(16).fontWeight(600).maxLines(2)
        Text(bookmarkText('', this.point, this.book.title, this.book.timeline)).width('100%').fontColor(r.p.muted)
          .fontSize(14).margin({ top: 6, bottom: 12 }).maxLines(2)
        TextArea({ text: this.draft, placeholder: '记下此刻的想法…' }).height(140).maxLength(2048)
          .fontColor(r.p.ink).placeholderColor(r.p.muted).backgroundColor(r.p.light).fontSize(16)
          .caretColor(r.p.primary).borderRadius(17).onChange((v: string) => { this.draft = v; })
        Text('将作为书签备注同步到当前账号。').fontColor(r.p.muted).fontSize(13).width('100%').margin({ top: 8 })
        Row() {
          if (this.original) { link({ label: '删除书签', color: r.p.danger, tap: () => { this.deleting = true; } }) }
          Blank()
          caption({ text: this.draft.length + '/2048', color: r.p.muted, size: 13 })
          Button('保存').width(92).height(46).fontColor(r.p.onPrimary).backgroundColor(r.p.primary)
            .margin({ left: 12 }).enabled(!this.original || !!this.draft.trim())
            .onClick(() => r.run(() => r.saveMark(this.draft)))
        }.width('100%').margin({ top: 16 })
      }
    }
  }
}

@ComponentV2
export struct BookmarksPage {
  @Param @Require data: Books;
  @Param @Require route: Route;
  @Local all: Note[] = [];
  @Local query: string = '';
  @Local byBook: boolean = false;
  @Local filter: string = '';
  @Local pending: boolean = false;
  @Local shown: number = 40;
  @Local compare?: Comparison;
  @Local open: Set<string> = new Set();
  @Local busy: boolean = false;

  aboutToAppear(): void {
    this.reload();
  }

  @Monitor('data.marksSignal')
  reload(): void {
    this.all = this.data.notes.list();
  }

  @Computed
  get filtered(): Note[] {
    const text = this.query.toLowerCase().trim();
    const filter = this.filter;
    const pending = this.pending;
    const list = this.all.filter((n: Note) => {
      if (pending && !dirty(n) && !n.issue) return false;
      if (filter && n.item.item_id !== filter) return false;
      return !text || [n.item.title, n.chapter ?? '', n.desired ?? ''].join(' ').toLowerCase().includes(text);
    });
    if (this.byBook) list.sort(noteOrder);
    return list;
  }

  @Computed
  get titles(): MarkGroup[] {
    return noteGroups(this.all, r.audio.book?.item_id ?? '');
  }

  @Computed
  get printable(): Note[] { return this.filtered.filter((note: Note) => note.desired !== null); }

  private clearScope(clearText: boolean): void {
    this.pending = false;
    this.filter = '';
    this.shown = 40;
    if (clearText) this.query = '';
  }

  private async play(note: Note): Promise<void> {
    const client = r.client!;
    let value: Book;
    try {
      if (!r.connected) throw new NetworkError();
      value = await client.get<Book>('items/' + safeId(note.item.item_id));
    } catch (e) {
      if (r.client !== client) return;
      if (!(e instanceof NetworkError || e instanceof ApiError && e.status >= 500)) throw e as Error;
      const cached = r.downloads?.cached(note.item.item_id);
      if (!cached) throw e as Error;
      value = cached;
    }
    if (this.data !== r.books || r.routes[r.routes.length - 1]?.key !== this.route.key) return;
    if (value.item_id !== note.item.item_id || value.media_version_id !== note.position.media_version_id) {
      throw new Error('这枚书签属于旧版音频，请打开书籍确认');
    }
    r.play(value, note.position.book_ms);
  }

  private async process(note: Note): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      if (note.issue) {
        this.compare = await this.data.notes.compare(note.local);
        if (r.books === this.data && this.route.key === r.routes[r.routes.length - 1]?.key) r.panel = 'compareMark';
      } else await this.data.notes.flush();
    } finally {
      this.busy = false;
    }
  }

  private async resolve(choice: 'local' | 'server' | 'both'): Promise<void> {
    if (!this.compare || this.busy) return;
    this.busy = true;
    try {
      await this.data.notes.resolve(this.compare, choice);
      if (r.books === this.data && r.panel === 'compareMark') {
        r.panel = '';
        r.message('已处理书签差异');
      }
      await this.data.notes.flush();
    } finally {
      this.busy = false;
    }
  }

  private choose(key: string): void {
    this.filter = key;
    this.shown = 40;
    r.panel = '';
  }

  @Builder
  filters() {
    ReaderSheet({ title: '筛选书签' }) {
      switchRow({ title: '只看待处理', checked: this.pending, note: '包含待同步和需要确认的书签',
        toggle: (value: boolean) => { this.pending = value; this.shown = 40; } })
      option({ text: '全部书籍', detail: this.all.length + ' 条', selected: !this.filter, choose: () => this.choose('') })
      ForEach(this.titles, (b: MarkGroup) => {
        option({ text: b.title, selected: this.filter === b.id, choose: () => this.choose(b.id),
          detail: (r.audio.book?.item_id === b.id ? '当前播放器中的书 · ' : '') + b.count + ' 条' })
      }, (b: MarkGroup) => b.id)
    }
  }

  @Builder
  difference() {
    ReaderSheet({ title: '对照书签' }) {
      if (this.compare) {
        Text(this.compare.local.item.title + ' · ' + clock(this.compare.local.position.book_ms))
          .fontSize(16).fontColor(r.p.ink).fontWeight(600)
        caption({ text: this.compare.local.issue ?? '', color: r.p.orange })
        navRow({ icon: $r('app.media.ic_cloud_upload'), name: '保留本机', tap: () => r.run(() => this.resolve('local')) })
        Text(this.compare.local.desired ?? '已删除').fontSize(15).fontColor(r.p.ink).padding(13).width('100%')
          .backgroundColor(r.p.light).borderRadius(12)
        navRow({ icon: $r('app.media.ic_cloud_download'), name: '采用站点记录', tap: () => r.run(() => this.resolve('server')) })
        Text(this.compare.remote?.note ?? '站点没有这枚书签').fontSize(15).fontColor(r.p.ink).padding(13).width('100%')
          .backgroundColor(r.p.light).borderRadius(12)
        if (this.compare.local.desired && this.compare.remote) {
          navRow({ icon: $r('app.media.ic_copy'), name: '两份都保留', tap: () => r.run(() => this.resolve('both')) })
        }
      }
    }
  }

  @Builder
  card(note: Note) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        glyph({ icon: $r('app.media.ic_bookmark_filled'), color: r.p.primary, size: 19 })
        Text(note.item.title).fontColor(r.p.ink).fontWeight(600).fontSize(16).layoutWeight(1).maxLines(2)
          .onClick(() => r.go('detail', note.item.item_id))
        if (!note.issue && note.desired !== null) {
          action({ icon: $r('app.media.ic_edit'), label: '编辑书签', color: r.p.muted,
            tap: () => r.mark(note.item, note.position, asMark(note)), size: 19 })
        }
      }.width('100%')
      if (note.chapter) { caption({ text: note.chapter, color: r.p.muted, size: 13 }) }
      Text(note.desired ?? '本机已删除').fontSize(15).lineHeight(23).fontColor(r.p.ink)
        .maxLines(this.open.has(note.local) ? 2048 : 5).textOverflow({ overflow: TextOverflow.Ellipsis })
        .copyOption(CopyOptions.InApp)
      Row() {
        if ((note.desired?.length ?? 0) > 84 || (note.desired?.split('\n').length ?? 0) > 5) {
          link({ label: this.open.has(note.local) ? '收起' : '展开全文', tap: () => {
            if (this.open.has(note.local)) this.open.delete(note.local);
            else this.open.add(note.local);
          } })
        }
        if (dirty(note)) {
          link({ label: note.issue ? '待处理' : '待同步', color: r.p.orange, tap: () => r.run(() => this.process(note)) })
        }
        Blank()
        link({ label: '从 ' + clock(note.position.book_ms) + ' 听', tap: () => r.run(() => this.play(note)) })
      }.width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 15, right: 9, top: 5, bottom: 4 })
      .borderRadius(19).backgroundColor(r.p.card)
  }

  build() {
    Stack() {
      Column() {
        Row() {
          backTitle({ title: '书签汇总' })
          action({ icon: this.byBook ? $r('app.media.ic_schedule') : $r('app.media.ic_library_books'),
            label: this.byBook ? '按最近修改排序' : '按书籍和时间排序', color: r.p.ink, tap: () => { this.byBook = !this.byBook; } })
          action({ icon: $r('app.media.ic_download'), label: '导出笔记', color: r.p.ink, tap: () => {
            if (this.printable.length) r.panel = 'exportNotes';
            else r.message('没有可导出的笔记');
          } })
        }.width('100%').padding({ left: 6, right: 6 })
        Column() {
          Search({ value: this.query, placeholder: '搜索书名、章节或备注' }).height(47)
            .backgroundColor(r.p.card).fontColor(r.p.ink).placeholderColor(r.p.muted)
            .onChange((v: string) => { this.query = v.slice(0, 120); this.shown = 40; })
          Text('打开书籍可同步书签。').fontColor(r.p.muted).fontSize(14).margin({ top: 10 })
          Row({ space: 5 }) {
            Row({ space: 6 }) {
              glyph({ icon: $r('app.media.ic_filter_list'), color: r.p.primary, size: 19 })
              Text(this.titles.find((b: MarkGroup) => b.id === this.filter)?.title ?? (this.filter ? '已选书籍' : '全部书籍'))
                .fontSize(14).fontColor(r.p.primary).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: '70%' })
              glyph({ icon: $r('app.media.ic_expand_more'), color: r.p.primary, size: 18 })
            }.layoutWeight(1).height(46).accessibilityGroup(true).onClick(() => { r.panel = 'markFilter'; })
            if (this.pending) { caption({ text: '待处理', color: r.p.orange, size: 13 }) }
            if (this.filter || this.pending) {
              action({ icon: $r('app.media.ic_close'), color: r.p.muted, label: '清除筛选', tap: () => this.clearScope(false) })
            }
            caption({ text: this.filtered.length + ' 条', color: r.p.muted })
          }.width('100%').height(46)
          List({ space: 9 }) {
            if (this.filtered.length) {
              ListItem() { caption({ text: this.byBook ? '按书籍和位置' : '最近修改在前', color: r.p.muted, size: 13 }) }
            } else {
              ListItem() {
                Column() {
                  if (this.filter || this.query || this.pending) {
                    hint({ title: '没有匹配的书签', icon: $r('app.media.ic_bookmarks') })
                    link({ label: '清除筛选和关键词', tap: () => this.clearScope(true) })
                  } else {
                    hint({ title: '还没有书签', message: '在播放器里点书签，记下想重听的位置。', icon: $r('app.media.ic_bookmarks') })
                  }
                }.width('100%')
              }
            }
            ForEach(this.filtered.slice(0, this.shown), (n: Note) => {
              ListItem() { this.card(n) }
            }, (n: Note) => n.local + '/' + n.updated + '/' + (n.remote?.revision ?? 0) + '/' + (n.issue ?? ''))
            ListItem() { Row().height(reach()) }
          }.width('100%').layoutWeight(1).onReachEnd(() => {
            if (this.shown < this.filtered.length) this.shown += 40;
          })
        }.width('100%').layoutWeight(1).padding({ left: 19, right: 19 }).alignItems(HorizontalAlign.Start)
      }.width('100%').height('100%')
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'markFilter') { this.filters() }
        else if (r.panel === 'compareMark') { this.difference() }
        else if (r.panel === 'exportNotes') { NoteExport({ data: this.data, notes: this.printable }) }
      }
    }.width('100%').height('100%')
  }
}

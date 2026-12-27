import { Book, Collection, Entry, Page, Track, entryBook } from '../core/Models';
import { catalog, episodeMatch, listCount, memberKey, missingEntries, playableEntry } from '../core/Library';
import { QueueItem } from '../core/Player';
import { explain, safeId } from '../core/Site';
import { clock } from '../core/Timeline';
import { Books } from '../model/Books';
import { r, Route } from '../model/Reader';
import { randomId } from '../platform/Network';
import { Cover } from './Cover';
import { IndexSource } from './Chapters';
import { action, caption, glyph, Glass, pill } from './Theme';
import { backTitle, BookRow, failure, header, hint, link, loading, navRow, reach } from './Common';
import { ConfirmSheet, ReaderSheet } from './Drawer';
import { AudioFavorites } from './Shelf';
import { DownloadPicker } from './DownloadPicker';
import { albumIds } from '../core/Downloads';
import { albumEdge, albumOrder, moveAlbum, placeAlbum } from '../core/Orders';

function asEntry(book: Book, track?: Track): Entry {
  return { item_id: book.item_id, title: book.title, track: track, media_version_id: book.media_version_id };
}

function audioTitle(track: Track, index: number): string {
  return track.label?.trim() || '第 ' + (track.ordinal ?? index + 1) + ' 集';
}

@ComponentV2
struct Episodes {
  @Param @Require book: Book;
  @Param initial: Entry[] = [];
  @Param existing: Entry[] = [];
  @Event cancel: () => void = () => { r.panel = ''; };
  @Local saved: Set<string> = new Set();
  @Local all: boolean = false;
  @Event pick: (items: Entry[]) => void = () => {};
  @Local tracks: Track[] = [];
  @Local query: string = '';
  @Local selected: Set<string> = new Set();
  @Local count: number = 0;
  @Local issue: string = '';
  private source: IndexSource = new IndexSource();
  private selectedBook?: Book;
  private back = (): boolean => {
    if (r.panel !== 'listPicker' && r.panel !== 'addItems') return false;
    this.cancel();
    return true;
  };

  aboutToAppear(): void {
    r.sheetBack = this.back;
    this.load();
  }

  aboutToDisappear(): void {
    if (r.sheetBack === this.back) r.sheetBack = undefined;
  }

  private async load(): Promise<void> {
    this.issue = '';
    try {
      const value = this.book.timeline ? this.book : await r.client!.get<Book>('items/' + safeId(this.book.item_id));
      if (value.item_id !== this.book.item_id || !value.timeline?.tracks?.length ||
        value.media_version_id !== value.timeline.media_version_id) throw new Error('没有可选择的单集');
      this.selectedBook = value;
      this.tracks = value.timeline.tracks;
      for (const row of this.initial) {
        if (row.track && row.item_id === value.item_id && row.media_version_id === value.media_version_id) {
          this.selected.add(row.track.track_id);
        }
      }
      for (const row of this.existing) {
        if (row.item_id === value.item_id) this.saved.add(row.track?.track_id ?? row.source_track_id ?? '');
      }
      this.filter('');
    } catch (e) { this.issue = explain(e as Error); }
  }

  private filter(text: string): void {
    this.query = text;
    const indices: number[] = [];
    this.tracks.forEach((t: Track, i: number) => {
      if (episodeMatch(t.ordinal ?? i + 1, t.label ?? '', text)) indices.push(i);
    });
    this.count = indices.length;
    this.source.reset(indices);
    this.syncAll();
  }

  private syncAll(): void {
    let any = false;
    for (const i of this.source.indices) {
      const tid = this.tracks[i].track_id;
      if (this.saved.has(tid)) continue;
      if (!this.selected.has(tid)) {
        this.all = false;
        return;
      }
      any = true;
    }
    this.all = any;
  }

  private choose(): void {
    const book = this.selectedBook;
    if (!book) return;
    const items = this.tracks.filter((t: Track) => this.selected.has(t.track_id)).map((t: Track) => asEntry(book, t));
    this.pick(items);
  }

  @Builder
  row(t: Track, i: number) {
    Row({ space: 12 }) {
      glyph({ icon: this.saved.has(t.track_id) || this.selected.has(t.track_id) ? $r('app.media.ic_check_circle_filled') :
        $r('app.media.ic_radio_button_unchecked'), color: this.selected.has(t.track_id) ? r.p.primary : r.p.muted })
      caption({ text: String(t.ordinal ?? i + 1), color: r.p.muted, size: 13 })
      Text(audioTitle(t, i)).fontSize(15).fontColor(r.p.ink).layoutWeight(1).maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      caption({ text: this.saved.has(t.track_id) ? '已加入' : clock(t.duration_ms), color: r.p.muted, size: 13 })
    }.width('100%').constraintSize({ minHeight: 54 }).accessibilityGroup(true).onClick(() => {
      if (this.saved.has(t.track_id)) return;
      if (this.selected.has(t.track_id)) this.selected.delete(t.track_id);
      else this.selected.add(t.track_id);
      this.syncAll();
    })
  }

  build() {
    Column({ space: 6 }) {
      Row() {
        action({ icon: $r('app.media.ic_arrow_back'), label: '返回', color: r.p.ink, tap: () => this.cancel() })
        Text('选择单集').fontSize(19).fontWeight(700).fontColor(r.p.ink).layoutWeight(1)
        link({ label: '清空', tap: () => { this.selected.clear(); this.syncAll(); } })
      }.width('100%').height(56)
      Text(this.book.title).fontSize(16).fontWeight(500).fontColor(r.p.ink).width('100%').maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ bottom: 6 })
      if (this.issue) { failure({ message: this.issue, retry: () => this.load() }) }
      else if (!this.tracks.length) { loading({}) }
      else {
        Search({ value: this.query, placeholder: '集数、标题或范围，如 5-12' })
          .height(46).backgroundColor(r.p.light).fontColor(r.p.ink).placeholderColor(r.p.muted)
          .onChange((s: string) => this.filter(s.slice(0, 120)))
        Row() {
          caption({ text: (this.query ? '找到 ' : '共 ') + this.count + ' 集', color: r.p.muted })
          Blank()
          link({ label: this.all ? '取消全选' : this.query ? '全选结果' : '全选', tap: () => {
            const next = new Set(this.selected);
            for (const i of this.source.indices) {
              const tid = this.tracks[i].track_id;
              if (this.saved.has(tid)) continue;
              if (this.all) next.delete(tid);
              else next.add(tid);
            }
            this.selected = next;
            this.syncAll();
          } })
        }.width('100%')
        List() {
          if (!this.count) { ListItem() { hint({ title: '没有匹配的单集' }) } }
          LazyForEach(this.source, (index: number) => {
            ListItem() { this.row(this.tracks[index], index) }
          }, (index: number) => String(index))
        }.width('100%').layoutWeight(1).cachedCount(4)
        Row({ space: 12 }) {
          Button(this.saved.has('') ? '已加整本' : '选整本').height(49).fontColor(r.p.primary)
            .backgroundColor(Color.Transparent).border({ width: 1, color: r.p.muted, radius: 26 })
            .enabled(!this.saved.has('')).onClick(() => this.pick([asEntry(this.book)]))
          Button(this.selected.size ? '确定 · ' + this.selected.size + ' 集' : '请勾选单集')
            .backgroundColor(r.p.primary).fontColor(r.p.onPrimary).layoutWeight(1)
            .height(49).enabled(this.selected.size > 0).onClick(() => this.choose())
        }.width('100%')
      }
    }.width('100%').height('100%').padding({ left: Math.max(19, (r.width - 720) / 2), top: r.top,
      right: Math.max(19, (r.width - 720) / 2), bottom: r.bottom + 12 }).backgroundColor(r.p.surface)
      .hitTestBehavior(HitTestMode.Default)
  }
}

@ComponentV2
export struct ListPicker {
  @Param @Require data: Books;
  @Param @Require book: Book | undefined;
  @Local creating: boolean = false;
  @Local selecting: boolean = false;
  private confirmed = false;
  @Local title: string = '';
  @Local entries: Entry[] = [];
  @Local issue: string = '';
  @Local busy: boolean = false;
  @Local saving: boolean = false;
  private listId: string = '';

  aboutToAppear(): void {
    this.creating = r.panel === 'createList';
    if (this.book) {
      this.selecting = !r.selectedTrack && !!r.profile?.site.collection_tracks && this.book.card?.has_audio !== false;
      const current = this.book.timeline?.tracks.find((v: Track) => v.track_id === r.selectedTrack);
      if (r.selectedTrack && !current) this.issue = '音频版本已变化，请重新选择单集';
      else this.entries = [asEntry(this.book, current)];
    }
    if (!this.creating) this.load();
  }

  private async load(): Promise<void> {
    this.busy = true;
    try {
      await this.data.lists();
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.busy = false;
    }
  }

  private async add(list?: Collection): Promise<void> {
    if (this.saving || (this.book && !this.entries.length)) return;
    if (!list && !this.title.trim()) {
      this.issue = '请填写书单名称';
      return;
    }
    this.saving = true;
    try {
      if (!this.listId) this.listId = randomId();
      const target: Collection = list ?? { collection_id: this.listId, name: this.title.trim(), revision: 0 };
      const count = await this.data.append(target, this.entries);
      if (this.data !== r.books) return;
      if (r.panel === 'createList' || r.panel === 'listPicker') r.panel = '';
      r.message(count > 0 ? '已向「' + target.name + '」添加 ' + count + ' 项' : list ? '已在书单中' : '已新建书单');
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.saving = false;
    }
  }

  build() {
    if (this.selecting && this.book) {
      Episodes({ book: this.book, initial: this.entries, pick: (rows: Entry[]) => {
        this.entries = rows;
        this.selecting = false;
        this.confirmed = true;
      }, cancel: () => {
        if (this.confirmed) this.selecting = false;
        else r.panel = '';
      } })
    } else {
      ReaderSheet({ title: this.creating ? '新建书单' : '加入书单' }) {
        if (this.book) {
          Row({ space: 10 }) {
            Cover({ book: this.book }).width(54).height(54)
            Column({ space: 5 }) {
              Text(this.book.title).fontSize(16).fontWeight(600).fontColor(r.p.ink).maxLines(2)
              caption({ text: this.entries[0]?.track ? '已选 ' + this.entries.length + ' 集' : '整本专辑', color: r.p.muted })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (!r.selectedTrack && r.profile?.site.collection_tracks) {
              link({ label: '修改选集', tap: () => { this.selecting = true; } })
            }
          }.width('100%').margin({ bottom: 10 })
        }
        if (this.issue) { caption({ text: this.issue, color: r.p.danger }) }
        if (this.creating) {
          TextInput({ text: this.title, placeholder: '书单名称' }).fontColor(r.p.ink).placeholderColor(r.p.muted)
            .backgroundColor(r.p.light).height(52).maxLength(100).margin({ top: 8, bottom: 12 })
            .onChange((v: string) => { this.title = v; this.issue = ''; }).onSubmit(() => this.add())
          Button(this.saving ? '保存中' : this.book ? '创建并加入' : '新建书单').height(48).width('100%')
            .backgroundColor(r.p.primary).fontColor(r.p.onPrimary).enabled(!!this.title.trim() && !this.saving)
            .onClick(() => this.add())
        } else {
          navRow({ icon: $r('app.media.ic_add_circle'), name: '新建书单并加入', tap: () => { this.creating = true; this.issue = ''; } })
          if (this.busy || this.saving) { loading({ label: this.saving ? '正在添加' : '正在加载' }) }
          else {
            ForEach(this.data.collections, (v: Collection) => {
              navRow({ icon: $r('app.media.ic_queue_music'), name: v.name ?? '', detail: listCount(v), tap: () => this.add(v) })
            }, (v: Collection) => v.collection_id + '/' + v.revision)
            if (!this.data.collections.length && !this.issue) {
              hint({ title: '还没有书单', message: '新建书单后，可以添加整本专辑或单集。' })
            }
            if (this.issue) { link({ label: '刷新书单', tap: () => { this.issue = ''; this.load(); } }) }
          }
        }
      }
    }
  }
}

@ComponentV2
struct AddItems {
  @Param @Require data: Books;
  @Param @Require list: Collection;
  @Event done: () => void = () => {};
  @Local selected: Map<string, Entry[]> = new Map();
  @Local query: string = '';
  @Local rows: Book[] = [];
  @Local book?: Book;
  @Local busy: boolean = false;
  @Local issue: string = '';
  @Local saving: boolean = false;
  @Local cursor: string = '';
  @Local discard: boolean = false;
  private requestId: number = 0;
  private timer = -1;

  aboutToAppear(): void {
    this.find();
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
    this.requestId++;
  }

  private async find(more: boolean = false): Promise<void> {
    const client = r.client;
    if (!client) return;
    clearTimeout(this.timer);
    const id = ++this.requestId;
    this.busy = true;
    this.issue = '';
    const cursor = more ? this.cursor : '';
    try {
      const result = await client.get<Page<Book>>(catalog({ text: this.query, library: this.data.library, cursor: cursor, audio: true }));
      if (id !== this.requestId) return;
      this.cursor = result.next_cursor && result.next_cursor !== cursor ? result.next_cursor : '';
      const old = more ? this.rows : [];
      const ids = new Set(old.map((b: Book) => b.item_id));
      this.rows = old.concat(result.items.filter((b: Book) => !ids.has(b.item_id)));
    } catch (e) {
      if (id === this.requestId) this.issue = explain(e as Error);
    } finally {
      if (id === this.requestId) this.busy = false;
    }
  }

  @Computed
  get entries(): Entry[] {
    const next: Entry[] = [];
    for (const items of Array.from(this.selected.values())) {
      for (const item of items) next.push(item);
    }
    return missingEntries(this.list.items ?? [], next);
  }

  private async add(): Promise<void> {
    if (this.saving || !this.entries.length) return;
    this.saving = true;
    try {
      const n = await this.data.append(this.list, this.entries);
      if (this.data !== r.books) return;
      r.message(n ? '已加入 ' + n + ' 项' : '已在书单中');
      this.done();
    } catch (e) {
      this.issue = explain(e as Error);
    } finally {
      this.saving = false;
    }
  }

  @Builder
  item(b: Book) {
    Row({ space: 6 }) {
      Row({ space: 11 }) {
        glyph({ icon: this.selected.has(b.item_id) ? $r('app.media.ic_check_circle_filled') :
          $r('app.media.ic_radio_button_unchecked'), color: this.selected.has(b.item_id) ? r.p.primary : r.p.muted })
        Cover({ book: b }).width(47).height(47)
        Column({ space: 4 }) {
          Text(b.title).fontColor(r.p.ink).fontSize(15).fontWeight(600).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          caption({ text: this.selected.get(b.item_id)?.[0].track ? '已选 ' + this.selected.get(b.item_id)!.length + ' 集' :
            this.list.items?.some((e: Entry) => e.item_id === b.item_id && !e.track) ? '已加入整本' : '整本专辑',
            color: r.p.muted, size: 13 })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.layoutWeight(1).accessibilityGroup(true).onClick(() => {
        if (this.selected.has(b.item_id)) this.selected.delete(b.item_id);
        else this.selected.set(b.item_id, [asEntry(b)]);
      })
      if (r.profile?.site.collection_tracks) { link({ label: '选集', tap: () => { this.book = b; } }) }
    }.width('100%').padding({ top: 8, bottom: 8 })
  }

  build() {
    if (this.discard) {
      ConfirmSheet({ title: '放弃已选内容？', label: '放弃', description: '已选的 ' + this.entries.length + ' 项还未添加到书单。',
        dismiss: () => { this.discard = false; }, confirm: () => { r.panel = ''; } })
    } else if (this.book) {
      Episodes({ book: this.book, initial: this.selected.get(this.book.item_id) ?? [],
        existing: this.list.items ?? [], cancel: () => { this.book = undefined; },
        pick: (rows: Entry[]) => {
          this.selected.set(rows[0].item_id, rows);
          this.book = undefined;
        } })
    } else {
      ReaderSheet({ title: '添加书籍', scroll: false, dismiss: () => {
        if (this.saving) return;
        if (this.entries.length) this.discard = true;
        else r.panel = '';
      } }) {
        Column({ space: 8 }) {
          Search({ value: this.query, placeholder: '在书库中搜索' }).fontColor(r.p.ink).backgroundColor(r.p.light)
            .height(46).placeholderColor(r.p.muted).onChange((value: string) => {
              this.query = value;
              clearTimeout(this.timer);
              this.requestId++;
              this.timer = setTimeout(() => this.find(), 350);
            }).onSubmit(() => this.find())
          Row() {
            Text('添加到「' + this.list.name + '」').fontColor(r.p.muted).fontSize(14).layoutWeight(1).maxLines(1)
            link({ label: '清空', tap: () => this.selected.clear() })
            link({ label: '选择已载入', tap: () => {
              for (const b of this.rows) if (!this.selected.has(b.item_id)) this.selected.set(b.item_id, [asEntry(b)]);
            } })
          }.width('100%')
          List() {
            ForEach(this.rows, (book: Book) => {
              ListItem() { this.item(book) }
            }, (book: Book) => book.item_id)
            if (this.busy) { ListItem() { loading({}) } }
            else if (this.cursor) { ListItem() { link({ label: '加载更多', tap: () => this.find(true) }) } }
            else if (!this.rows.length) { ListItem() { hint({ title: '未找到书籍' }) } }
          }.width('100%').layoutWeight(1)
          if (this.issue) { caption({ text: this.issue, color: r.p.danger }) }
          Button(this.saving ? '正在添加' : '添加 ' + this.entries.length + ' 项').width('100%').height(47)
            .backgroundColor(r.p.primary).fontColor(r.p.onPrimary).enabled(!this.saving && !!this.entries.length)
            .onClick(() => this.add())
        }.width('100%').height(r.height * 0.76).padding({ left: 19, right: 19, bottom: r.bottom + 16 })
      }
    }
  }
}

@ComponentV2
struct ListEditor {
  @Param @Require data: Books;
  @Param @Require list: Collection;
  @Event done: () => void = () => {};
  @Local rows: Entry[] = [];
  @Local title: string = '';
  @Local issue: string = '';
  @Local saving: boolean = false;
  @Local deleting: boolean = false;
  @Local discard: boolean = false;
  private initial: string = '';
  @Local drag: number = -1;
  @Local drop: number = -1;
  @Local delta: number = 0;
  private startOffset = 0;
  private shift = 0;
  private listHeight = 0;
  private scrollTimer = -1;
  private rowHeight = 76;
  @Local shown: number = 60;
  private scroller = new Scroller();

  aboutToAppear(): void {
    this.restore();
    this.initial = this.order;
  }

  aboutToDisappear(): void { clearInterval(this.scrollTimer); }

  private restore(): void {
    this.title = this.list.name ?? '';
    this.rows = albumOrder(this.list.items ?? []);
    this.issue = '';
  }

  private get order(): string {
    return this.rows.map((e: Entry) => memberKey(e)).join(',');
  }

  private get dirty(): boolean {
    return this.title !== this.list.name || this.order !== this.initial;
  }

  private close(): void {
    if (this.saving) return;
    if (this.dirty) {
      this.discard = true;
    } else r.panel = '';
  }

  private move(index: number, target: number): void {
    if (this.saving) return;
    this.rows = target < 0 ? moveAlbum(this.rows, index, 0) : placeAlbum(this.rows, index, target);
  }

  private options(index: number): MenuElement[] {
    const first = albumEdge(this.rows, index, -1);
    const last = albumEdge(this.rows, index, 1);
    return [
      { value: '移到最前', enabled: first > 0, action: () => this.move(index, 0) },
      { value: '上移', enabled: first > 0, action: () => this.move(index, first - 1) },
      { value: '下移', enabled: last < this.rows.length - 1, action: () => this.move(index, last + 1) },
      { value: '移到最后', enabled: last < this.rows.length - 1, action: () => this.move(index, this.rows.length - 1) },
      { value: '移出书单', action: () => this.move(index, -1) }
    ];
  }

  private startDrag(index: number, y: number): void {
    if (this.saving) return;
    clearInterval(this.scrollTimer);
    this.drag = index;
    this.startOffset = this.scroller.currentOffset().yOffset;
    this.trackDrag(y);
    this.scrollTimer = setInterval(() => {
      if (this.drag < 0) return;
      const center = (this.drag + 0.5) * this.rowHeight + this.shift - this.startOffset;
      const step = center < 32 ? -15 : center > this.listHeight - 32 ? 15 : 0;
      if (step) {
        if (step > 0 && this.drop >= this.shown - 3 && this.shown < this.rows.length) this.shown += 60;
        this.scroller.scrollBy(0, step);
        this.trackDrag(this.shift);
      }
    }, 40);
  }

  private trackDrag(y: number): void {
    if (this.drag < 0) return;
    this.shift = y;
    this.delta = y + this.scroller.currentOffset().yOffset - this.startOffset;
    this.drop = Math.max(0, Math.min(this.rows.length - 1, this.shown - 1, this.drag + Math.round(this.delta / this.rowHeight)));
  }

  private finishDrag(commit: boolean): void {
    clearInterval(this.scrollTimer);
    const from = this.drag;
    const to = this.drop;
    this.drag = -1;
    this.drop = -1;
    this.delta = 0;
    if (commit && from >= 0 && to >= 0 && from !== to) this.move(from, to);
  }

  private async commit(remove: boolean): Promise<void> {
    if (this.saving) return;
    this.saving = true;
    try {
      if (remove) await this.data.deleteList(this.list);
      else await this.data.saveList(this.list, this.title, this.rows);
      if (r.books !== this.data) return;
      r.message(remove ? '已删除书单' : '书单已保存');
      if (r.panel !== 'editList' || r.routes[r.routes.length - 1]?.arg !== this.list.collection_id) return;
      if (remove) {
        r.panel = '';
        r.back();
      } else this.done();
    } catch (e) {
      this.issue = explain(e as Error);
      this.deleting = false;
    } finally {
      this.saving = false;
    }
  }

  build() {
    if (this.discard) {
      ConfirmSheet({ title: '放弃这次调整？', label: '放弃', description: '本次修改的书单名称和顺序尚未保存。',
        dismiss: () => { this.discard = false; }, confirm: () => { r.panel = ''; } })
    } else if (this.deleting) {
      ConfirmSheet({ title: '删除书单', label: '删除', description: '删除「' + this.list.name + '」后无法恢复。书籍和收听记录仍会保留。',
        busy: this.saving, confirm: () => this.commit(true), dismiss: () => { this.deleting = false; } })
    } else {
      ReaderSheet({ title: '编辑书单', scroll: false, dismiss: () => this.close() }) {
        Column({ space: 10 }) {
          TextInput({ text: this.title, placeholder: '书单名称' }).height(50).fontSize(16).maxLength(100)
            .backgroundColor(r.p.light).fontColor(r.p.ink).placeholderColor(r.p.muted)
            .onChange((v: string) => { this.title = v; })
          Row({ space: 8 }) {
            Text(this.rows.length < (this.list.items?.length ?? 0) ?
              '保存后会从书单移除 ' + ((this.list.items?.length ?? 0) - this.rows.length) + ' 项' :
              this.rows.some((row: Entry) => !!row.track) ? '同专辑按集序排列，拖动可移动整组选集。' :
                '拖动左侧手柄，或点右侧菜单调整')
              .fontSize(14).maxLines(2).fontColor(r.p.muted).layoutWeight(1)
            link({ label: '还原', color: this.dirty ? r.p.primary : r.p.muted, tap: () => {
              if (!this.saving && this.drag < 0) this.restore();
            } })
          }.width('100%')
          List({ scroller: this.scroller }) {
            ForEach(this.rows.slice(0, this.shown), (e: Entry, i: number) => {
              ListItem() {
                Row() {
                  Stack() {
                    glyph({ icon: $r('app.media.ic_drag_handle'), color: r.p.muted, size: 23 })
                  }.width(44).height(68).accessibilityText('拖动' + (e.track ? audioTitle(e.track, i) : e.title))
                    .priorityGesture(PanGesture({ direction: PanDirection.Vertical, distance: 4 })
                      .onActionStart((event: GestureEvent) => this.startDrag(i, event.offsetY))
                      .onActionUpdate((event: GestureEvent) => this.trackDrag(event.offsetY))
                      .onActionCancel(() => this.finishDrag(false))
                      .onActionEnd(() => this.finishDrag(true)))
                  Cover({ book: entryBook(e), radius: 9 }).width(50).height(50)
                  Column({ space: 4 }) {
                    Text(e.track ? audioTitle(e.track, i) : e.title).maxLines(2).fontWeight(600).fontSize(15)
                      .fontColor(r.p.ink).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(e.track ? e.title + ' · 第 ' + (e.track.ordinal ?? i + 1) + ' 集' : '第 ' + (i + 1) + ' 项')
                      .fontColor(r.p.muted).fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 12 })
                  Button({ type: ButtonType.Circle }) {
                    glyph({ icon: $r('app.media.ic_more_vert'), color: r.p.muted })
                  }.width(46).height(46).padding(0).backgroundColor(Color.Transparent)
                    .accessibilityText('调整' + (e.track ? audioTitle(e.track, i) : e.title))
                    .enabled(!this.saving && this.drag < 0).bindMenu(this.options(i))
                }.width('100%').height(this.rowHeight).borderRadius(16)
                  .backgroundColor(this.drag === i ? r.p.selected : this.drop === i ? r.p.light : r.p.surface)
                  .shadow({ radius: this.drag === i ? 8 : 0, offsetY: 2,
                    color: this.drag === i ? '#32000000' : '#00000000' })
              }.translate({ y: this.drag === i ? this.delta : 0 }).zIndex(this.drag === i ? 2 : 0)
            }, (e: Entry, i: number) => memberKey(e) + '/' + i + '/' + this.rows.length)
            if (this.shown < this.rows.length) {
              ListItem() { link({ label: '加载更多', tap: () => { this.shown += 60; } }) }
            }
            if (!this.rows.length) { ListItem() { hint({ title: '书单已清空', message: '点「还原」可以找回原书单。' }) } }
          }.layoutWeight(1).width('100%').cachedCount(6)
            .onAreaChange((_old: Area, area: Area) => { this.listHeight = Number(area.height); })
          if (this.issue) { caption({ text: this.issue, color: r.p.danger }) }
          Row() {
            link({ label: '删除书单', color: r.p.danger, tap: () => { this.deleting = true; } })
            Blank()
            Button(this.saving ? '保存中' : '保存').height(46).width(105).backgroundColor(r.p.primary)
              .fontColor(r.p.onPrimary).enabled(!this.saving && this.dirty && this.drag < 0 && !!this.title.trim()).onClick(() => this.commit(false))
          }.width('100%')
        }.height(r.height * 0.7).width('100%').padding({ left: 19, right: 19, bottom: r.bottom + 14 })
      }
    }
  }
}

@ComponentV2
export struct CollectionPage {
  @Param @Require route: Route;
  @Param @Require data: Books;
  @Param generation: number = 0;
  @Local list?: Collection;
  @Local items: Entry[] = [];
  @Local busy: boolean = false;
  @Local issue: string = '';
  private source = new IndexSource();
  private ticket = 0;

  aboutToAppear(): void {
    if (this.route.name === 'collection') this.load();
  }

  aboutToDisappear(): void { this.ticket++; }

  @Computed
  get candidates(): string[] { return albumIds(this.items, r.copies); }

  @Computed
  get canBatch(): boolean {
    return r.mayDownload && this.candidates.some((id: string) => r.grants.has(id));
  }

  @Computed
  get connected(): boolean { return r.connected; }

  @Monitor('generation', 'connected')
  reconnect(): void {
    if (this.route.name === 'collection' && r.books === this.data) {
      if (!r.panel) this.load();
      else if (r.panel !== 'batchDownload') this.probe();
    }
  }

  probe(): void {
    if (this.list?.local) return;
    const item = albumIds(this.items, r.copies)[0];
    if (item && r.books === this.data && r.connected && r.visible && r.profile?.site.web_download !== false &&
      !r.profile?.site.maintenance && r.panel !== 'batchDownload') {
      r.detail(item).catch(() => {});
    }
  }

  @Monitor('data.collections')
  refreshed(): void {
    const summary = this.data.collections.find((v: Collection) => v.collection_id === this.route.arg);
    if (this.list && summary && summary.revision > this.list.revision && !r.panel) this.load();
  }

  private async load(): Promise<void> {
    const id = ++this.ticket;
    this.busy = true;
    this.issue = '';
    try {
      const list = await this.data.list(this.route.arg, true);
      if (id !== this.ticket) return;
      this.list = list;
      this.items = albumOrder(list.items ?? []);
      this.source.reset(this.items.map((_e: Entry, i: number) => i));
      this.probe();
    } catch (e) {
      if (id === this.ticket) this.issue = explain(e as Error);
    } finally {
      if (id === this.ticket) this.busy = false;
    }
  }

  private play(from: number): void {
    const queue: QueueItem[] = [];
    let index = 0;
    this.items.forEach((e: Entry, i: number) => {
      if (!playableEntry(e)) return;
      queue.push({ itemId: e.item_id, track: e.track?.track_id, version: e.media_version_id,
        source: this.list?.local ? 'offline' : undefined,
        title: e.track ? audioTitle(e.track, i) : e.title, album: e.track ? e.title : '整本专辑',
        duration: e.track?.duration_ms ?? e.preview?.duration_ms });
      if (i < from) index++;
    });
    if (index < queue.length) r.playQueue(queue, index, this.list?.name || '书单连播');
    else r.message('没有可播放的内容');
  }

  private done(): void {
    if (r.routes[r.routes.length - 1]?.key !== this.route.key) return;
    r.panel = '';
    this.load();
  }

  @Builder
  row(e: Entry, i: number) {
    BookRow({ book: entryBook(e), title: e.track ? audioTitle(e.track, i) : e.title,
      subtitle: !playableEntry(e) ? '暂不可播放' : e.track ? e.title + ' · ' + clock(e.track.duration_ms) : '',
      trackId: e.track?.track_id ?? '', play: playableEntry(e),
      open: () => {
        if (e.track && playableEntry(e)) this.play(i);
        else r.go('detail', e.item_id);
      }, listen: () => this.play(i) })
  }

  @Builder
  content() {
    Column() {
      Row() {
        backTitle({ title: this.list?.name ?? this.route.label })
        if (this.list && !this.list.local && !this.issue && r.connected) {
          if (this.canBatch) {
            action({ icon: $r('app.media.ic_download'), label: '批量下载', color: r.p.ink,
              tap: () => { r.panel = 'batchDownload'; } })
          }
          action({ icon: $r('app.media.ic_add'), label: '批量添加书籍', color: r.p.ink, tap: () => { r.panel = 'addItems'; } })
          action({ icon: $r('app.media.ic_edit'), label: '编辑书单', color: r.p.ink, tap: () => { r.panel = 'editList'; } })
        }
      }.width('100%').padding({ left: 6, right: 7 })
      if (this.busy) { loading({}) }
      else if (this.issue) { failure({ message: this.issue, retry: () => this.load() }) }
      else if (this.list && this.items.length) {
        Row() {
          Column({ space: 4 }) {
            caption({ text: listCount(this.list), color: r.p.muted })
            Text('按书单顺序收听').fontSize(16).fontWeight(600).fontColor(r.p.ink)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          pill({ text: '全部播放', icon: $r('app.media.ic_play_arrow'), p: r.p, tap: () => this.play(0) })
        }.width('100%').padding(17).attributeModifier(new Glass(r.p, 21)).margin({ bottom: 8 })
        Row() {
          caption({ text: this.list.local ? '仅显示已下载的书籍' : '书单内容', color: r.p.muted })
          Blank()
          if (!this.list.local && r.connected) {
            link({ label: '调整顺序', tap: () => { r.panel = 'editList'; } })
          }
        }.width('100%').height(44)
        List() {
          LazyForEach(this.source, (i: number) => {
            ListItem() { this.row(this.items[i], i) }
          }, (i: number) => String(i) + '/' + this.list?.revision)
          ListItem() { Row().height(reach()) }
        }.width('100%').layoutWeight(1).cachedCount(4)
      } else {
        hint({ title: '书单还是空的', message: r.profile?.site.collection_tracks ? '先选择专辑，再选单集或整本。' : '可批量添加。',
          icon: $r('app.media.ic_queue_music') })
        pill({ text: '添加书籍', icon: $r('app.media.ic_add'), p: r.p, tap: () => { r.panel = 'addItems'; } })
      }
    }.width('100%').height('100%').padding({ left: 19, right: 19, top: r.top })
  }

  build() {
    if (this.route.name === 'audioFavorites') {
      Column() {
        header({ title: this.route.label })
        Scroll() {
          Column() {
            AudioFavorites({ item: this.route.arg })
          }.width('100%').padding({ left: 19, right: 19, bottom: reach() })
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }.width('100%').height('100%').padding({ top: r.top })
    } else {
      Stack() {
        this.content()
        if (r.routes[r.routes.length - 1]?.key === this.route.key && this.list) {
          if (r.panel === 'addItems') {
            AddItems({ data: this.data, list: this.list, done: () => this.done() })
          } else if (r.panel === 'editList') {
            ListEditor({ data: this.data, list: this.list, done: () => this.done() })
          } else if (r.panel === 'batchDownload') {
            DownloadPicker({ list: this.list, generation: r.foregroundId })
          }
        }
      }.width('100%').height('100%')
    }
  }
}

import { Book, Entity } from '../core/Models';
import { personImage, selectedOrder, volumeLabel, Works } from '../core/Works';
import { Artwork } from '../platform/Artwork';
import { Query, readPage } from '../core/Library';
import { matchesBook, offlineTitles } from '../core/Orders';
import { explain } from '../core/Site';
import { parseBookLink } from '../core/Sharing';
import { Books } from '../model/Books';
import { r, Route } from '../model/Reader';
import { Glass, action, caption, glyph } from './Theme';
import { backTitle, BookRow, failure, hint, link, loading, section, Segments, tiles } from './Common';
import { libraryChoice } from './Discover';
import { option, ReaderSheet } from './Drawer';

interface SortItemArgs {
  name: string;
  key: string;
}

const labels: string[] = ['全部', '未开始', '在听', '已听完'];
const progress: string[] = ['', 'not_started', 'in_progress', 'completed'];
const scopes: string[] = ['书目', '作者', '演播者'];
const fields: string[] = ['', 'authors', 'narrators'];

@ComponentV2
struct Contributor {
  @Param @Require entity: Entity;
  @Local portrait?: Artwork;
  private request = 0;

  aboutToAppear(): void { this.load(); }
  aboutToDisappear(): void { this.request++; }

  @Monitor('entity')
  load(): void {
    const request = ++this.request;
    const path = personImage(this.entity.avatar);
    const art = r.art;
    this.portrait = undefined;
    if (path && art) art.load(path, false, !r.connected).then((data?: Artwork) => {
      if (this.request === request && r.art === art) this.portrait = data;
    });
  }

  build() {
    Stack() {
      if (this.portrait) {
        Image(this.portrait.pixels).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
      } else {
        Text(this.entity.name.slice(0, 1)).fontSize(17).fontColor(r.p.primary).fontWeight(FontWeight.Bold)
      }
    }.width(48).height(48).backgroundColor(r.p.selected).borderRadius(24).clip(true)
  }
}

@ComponentV2
export struct FindPage {
  @Param @Require data: Books;
  @Param @Require route: Route;
  @Local scope: number = 0;
  @Local query: string = '';
  @Local sort: string = 'title';
  @Local filter: number = 0;
  @Local busy: boolean = false;
  @Local error: string = '';
  @Local books: Book[] = [];
  @Local people: Entity[] = [];
  @Local page: number = 1;
  @Local total: number = 0;
  @Local next: string = '';
  @Local trail: string[] = [];
  @Local focused: boolean = false;
  @Local words: string[] = [];
  @Local revision: number = 0;
  @Local shown: number = 48;
  @Local moreWorks: boolean = false;
  private works?: Works;
  private browse = 'title';
  private relevance = false;
  private request: number = 0;
  private delayed: number = -1;
  private numbered: boolean = true;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    const arg = this.route.arg;
    this.filter = Math.max(0, progress.indexOf(arg));
    this.scope = this.entity() ? 0 : Math.max(0, fields.indexOf(arg));
    if (!this.entity() && arg === 'tag') this.query = this.route.label;
    this.browse = r.db?.read<string>(r.client!.owner, 'prefs', 'order') ?? 'title';
    this.relevance = r.db?.read<boolean>(r.client!.owner, 'prefs', 'relevance') ?? false;
    this.order();
    this.history();
    this.load([]);
  }

  aboutToDisappear(): void {
    ++this.request;
    clearTimeout(this.delayed);
  }

  private entity(): boolean {
    return this.route.name === 'entity';
  }

  private order(): void {
    this.sort = selectedOrder(this.browse, this.relevance, this.query, !!r.profile?.site.recent_item_sort);
  }

  private changeSort(key: string): void {
    if (key === this.sort) return;
    this.relevance = key === 'relevance';
    if (!this.relevance) this.browse = key;
    r.db?.transaction(() => {
      r.db?.write(r.client!.owner, 'prefs', 'order', this.browse);
      r.db?.write(r.client!.owner, 'prefs', 'relevance', this.relevance);
    });
    this.order();
    this.load([]);
  }

  @Computed
  get ready(): Book[] {
    return offlineTitles(r.copies, this.data.history).filter((b: Book) =>
      !this.data.library || b.library_id === this.data.library);
  }

  @Computed
  get localOnly(): boolean { return !r.connected || this.scope === 3; }

  @Computed
  get offlineState(): string {
    return (r.connected ? 'on' : 'off') + '/' +
      this.ready.map((v: Book) => v.item_id + '/' + v.media_version_id).join(',');
  }

  @Monitor('offlineState')
  networkChanged(): void {
    if (r.books !== this.data) return;
    if (!this.ready.length && this.scope === 3) this.scope = 0;
    if (!r.connected || this.scope === 3 || !this.books.length || this.localResults) this.load([]);
  }

  private localResults = false;

  @Monitor('data.library')
  changed(): void {
    if (r.books === this.data) {
      this.history();
      this.load([]);
    }
  }

  private history(): void {
    this.words = r.db?.read<string[]>(r.client!.owner, 'search', this.data.library) ?? [];
  }

  private remember(clear: boolean = false): void {
    const text = this.query.trim();
    if (!clear && (text.includes('://') || text.length > 120)) return;
    if (!text && !clear) return;
    this.words = clear ? [] : [text].concat(this.words.filter((w: string) => w !== text)).slice(0, 12);
    r.db?.write(r.client!.owner, 'search', this.data.library, this.words);
  }

  private search(text: string, immediate: boolean = false): void {
    this.query = text;
    this.order();
    clearTimeout(this.delayed);
    ++this.request;
    this.books = [];
    this.people = [];
    if (text.includes('://')) {
      this.busy = false;
      this.next = '';
      this.total = 0;
      this.trail = [];
      const link = parseBookLink(text);
      this.error = link ? '' : '请粘贴完整的 Audnext 书籍详情链接';
      if (link && immediate) {
        this.query = '';
        r.receive(link);
      }
      return;
    }
    this.busy = true;
    if (immediate) this.load([]);
    else this.delayed = setTimeout(() => this.load([]), 330);
  }

  private async load(trail: string[], more: boolean = false): Promise<void> {
    if (more && (this.busy || !this.works?.more)) return;
    clearTimeout(this.delayed);
    const request = ++this.request;
    const api = r.client;
    if (!api) return;
    if (this.query.includes('://')) {
      this.busy = false;
      return;
    }
    if (this.query.trim().length > 120) {
      this.busy = false;
      this.error = '搜索词不能超过 120 个字符';
      return;
    }
    this.busy = true;
    this.error = '';
    if (!more) {
      this.works = undefined;
      this.moreWorks = false;
      this.shown = 48;
    }
    this.localResults = !r.connected || this.scope === 3;
    if (this.localResults) {
      const name = this.entity() ? this.route.label : this.query;
      this.books = this.ready.filter((b: Book) => matchesBook(b, name));
      this.people = [];
      this.apply([], 1, 0, undefined, this.numbered);
      this.busy = false;
      return;
    }
    const category = this.entity() ? this.route.arg.split('/')[0] : fields[this.scope];
    const query: Query = {
      library: this.data.library, text: this.query, sort: this.sort, category,
      entity: this.entity() ? this.route.arg.split('/')[1] : undefined,
      progress: progress[this.filter], numbered: this.numbered
    };
    try {
      if (this.entity()) {
        const works = this.works ?? new Works(api, { library: this.data.library, category, entity: query.entity, sort: 'title' });
        this.works = works;
        await works.load();
        if (request !== this.request) return;
        this.books = works.items;
        this.shown = this.books.length;
        this.moreWorks = works.more;
        if (!more) this.apply([], 1, undefined, undefined, false);
      } else if (!this.scope) {
        const result = await readPage<Book>(api, query, trail, (b: Book): string => b.item_id);
        if (request !== this.request) return;
        this.books = result.items;
        this.people = [];
        this.apply(result.trail, result.page, result.total, result.next, result.numbered);
      } else {
        const result = await readPage<Entity>(api, query, trail, (e: Entity): string => e.entity_id);
        if (request !== this.request) return;
        this.people = result.items;
        this.books = [];
        this.apply(result.trail, result.page, result.total, result.next, result.numbered);
      }
    } catch (e) {
      if (request === this.request) {
        this.error = explain(e as Error);
        if (!more) {
          this.books = [];
          this.people = [];
        }
      }
    } finally {
      if (request === this.request) this.busy = false;
    }
  }

  private apply(trail: string[], page: number, total: number | undefined, next: string | undefined, numbered: boolean): void {
    this.trail = trail;
    this.page = page;
    this.total = total ?? 0;
    this.next = next ?? '';
    this.numbered = numbered;
    this.revision++;
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
  }

  @Builder
  searchBox() {
    Row({ space: 8 }) {
      glyph({ icon: $r('app.media.ic_search'), color: r.p.muted, size: 21 })
      TextInput({ text: this.query, placeholder: this.localOnly ? '搜索已下载的书名、作者或演播者' :
        this.scope ? '搜索' + scopes[this.scope] : '搜索书名、作者或演播者' })
        .fontSize(15).fontColor(r.p.ink).placeholderFont({ size: 15 }).placeholderColor(r.p.muted)
        .caretColor(r.p.primary).backgroundColor(Color.Transparent).layoutWeight(1).padding(0).maxLength(3000)
        .enterKeyType(EnterKeyType.Search).height(46)
        .onFocus(() => { this.focused = true; })
        .onBlur(() => { setTimeout(() => { this.focused = false; }, 150); })
        .onChange((text: string) => this.search(text))
        .onSubmit(() => { this.remember(); this.search(this.query, true); })
      if (this.query) {
        action({ icon: $r('app.media.ic_close'), label: '清空搜索词', color: r.p.muted, tap: () => this.search('', true), size: 19 })
      }
    }.width('100%').constraintSize({ minHeight: 50 }).padding({ left: 14, right: 4 })
      .attributeModifier(new Glass(r.p, 27, r.p.clear ? (r.p.dark ? '#78334441' : '#70FFFFFF') : r.p.surface))
    if (parseBookLink(this.query)) {
      Button('打开分享的书籍').width('100%').height(46).margin({ top: 10 })
        .backgroundColor(r.p.selected).fontColor(r.p.primary).onClick(() => this.search(this.query, true))
    }
    if (this.focused && !this.query && this.words.length) {
      section({ title: '最近搜索', label: '清空', more: () => this.remember(true) })
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.words, (w: string) => {
            Button(w).fontSize(14).backgroundColor(r.p.selected).fontColor(r.p.primary).onClick(() => {
              this.getUIContext().getFocusController().clearFocus();
              this.search(w, true);
              this.remember();
            })
          }, (w: string) => w)
        }
      }.width('100%').align(Alignment.Start).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    }
  }

  @Builder
  sortItem($$: SortItemArgs) {
    Row({ space: 3 }) {
      if (this.sort === $$.key && r.contentWidth > 350 && !this.query) {
        glyph({ icon: $r('app.media.ic_sort'), color: r.p.primary, size: 16 })
      }
      Text($$.name).fontColor(this.sort === $$.key ? r.p.primary : r.p.ink)
        .fontWeight(this.sort === $$.key ? FontWeight.Bold : FontWeight.Medium).fontSize(14)
    }.height(34).padding({ left: this.query ? 5 : 10, right: this.query ? 5 : 10 }).borderRadius(20)
      .backgroundColor(this.sort === $$.key ? r.p.selected : '#00000000').onClick(() => this.changeSort($$.key))
  }

  @Builder
  tools() {
    Row() {
      Scroll() {
        Row({ space: 2 }) {
          if (this.query.trim()) { this.sortItem({ name: '相关度', key: 'relevance' }) }
          this.sortItem({ name: '书名', key: 'title' })
          if (r.profile?.site.recent_item_sort) { this.sortItem({ name: '最近入库', key: 'recent' }) }
        }
      }.layoutWeight(1).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
      Row({ space: 4 }) {
        glyph({ icon: $r('app.media.ic_tune'), color: this.filter ? r.p.primary : r.p.muted, size: 18 })
        Text(this.filter ? labels[this.filter] : '筛选').fontSize(14).fontColor(this.filter ? r.p.primary : r.p.muted)
      }.height(44).padding({ left: 6, right: 4 }).onClick(() => { r.panel = 'filters'; })
      action({ icon: r.prefs.grid ? $r('app.media.ic_view_list') : $r('app.media.ic_grid_view'),
        label: r.prefs.grid ? '列表视图' : '网格视图', color: r.p.muted, tap: () => r.settings(p => { p.grid = !p.grid; }) })
    }.width('100%').height(51).padding({ left: 19, right: 6 })
  }

  @Builder
  person(entity: Entity) {
    Row({ space: 13 }) {
      Contributor({ entity: entity })
      Text(entity.name).layoutWeight(1).fontSize(16).fontColor(r.p.ink)
      caption({ text: entity.item_count + ' 本', color: r.p.muted })
      glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 18 })
    }.width('100%').constraintSize({ minHeight: 63 }).onClick(() => {
      this.remember();
      r.go('entity', fields[this.scope] + '/' + entity.entity_id, entity.name);
    })
  }

  @Builder
  results() {
    Scroll(this.scroller) {
      Column() {
        if (this.query.includes('://')) {
          hint({ title: this.error || '已识别 Audnext 书籍链接', message: this.error ? '链接只应包含站点、书目和可选的分享位置。' : '打开后可以查看详情和分享位置。' })
        } else if (this.error && !this.books.length) {
          failure({ message: this.error, retry: () => this.load(this.trail) })
          if (this.ready.length && !this.localOnly) {
            link({ label: '在本机下载中查找', tap: () => { this.scope = 3; this.load([]); } })
          }
        }
        else if (this.busy && !this.books.length && !this.people.length) { loading({}) }
        else if (this.localOnly && !this.books.length) {
          hint({ title: this.ready.length ? '本机没有匹配的书目' : '还没有可离线收听的书', icon: $r('app.media.ic_search_off') })
        }
        else if (!this.books.length && !this.people.length) {
          hint({ title: '没有找到匹配的' + scopes[this.scope], message: '试试其他关键词或书库。', icon: $r('app.media.ic_search_off') })
        } else if (!this.localOnly && this.scope > 0) {
          ForEach(this.people, (entity: Entity) => {
            this.person(entity)
          }, (e: Entity) => e.entity_id + '/' + this.revision)
        } else if (r.prefs.grid) {
          tiles({ books: this.books.slice(0, this.shown), open: (b: Book) => { this.remember(); r.go('detail', b.item_id); } })
        } else {
          ForEach(this.books.slice(0, this.shown), (book: Book) => {
            BookRow({ book: book, subtitle: volumeLabel(book), open: () => { this.remember(); r.go('detail', book.item_id); }, listen: () => {
              this.remember();
              if (this.localOnly) r.listenLocal(book.item_id);
              else r.play(book);
            } })
          }, (b: Book) => b.item_id + '/' + this.revision)
        }
        if (this.entity() && this.books.length && this.moreWorks) {
          if (this.busy) { loading({}) }
          else if (this.error) { failure({ message: this.error, retry: () => this.load([], true) }) }
          else { link({ label: '加载更多', tap: () => this.load([], true) }) }
        }
      }.width('100%').padding({ left: 19, right: 19, bottom: 10 })
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      .onReachEnd(() => {
        if (this.shown < this.books.length) this.shown += 48;
        else if (this.moreWorks && !this.error) this.load([], true);
      })
      .onScrollStart(() => { if (this.focused) this.getUIContext().getFocusController().clearFocus(); })
  }

  @Builder
  pagination() {
    Row() {
      Row({ space: 4 }) {
        glyph({ icon: $r('app.media.ic_chevron_left'), color: r.p.primary, size: 18 })
        Text('上一页').fontColor(r.p.primary).fontSize(14)
      }.height(46).opacity(this.trail.length && !this.busy ? 1 : 0.4)
        .enabled(!!this.trail.length && !this.busy).onClick(() => this.load(this.trail.slice(0, -1)))
      Blank()
      if (this.busy) { LoadingProgress().width(21).height(21).color(r.p.primary) }
      else { Text(this.page + (this.total >= this.page ? ' / ' + this.total : '')).fontSize(14).fontColor(r.p.ink) }
      Blank()
      Row({ space: 4 }) {
        Text('下一页').fontColor(r.p.primary).fontSize(14)
        glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.primary, size: 18 })
      }.height(46).opacity(this.next && !this.busy ? 1 : 0.4).enabled(!!this.next && !this.busy)
        .onClick(() => this.load(this.trail.concat([this.next])))
    }.width('100%').padding({ left: 26, right: 26 })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        Row() {
          backTitle({ title: this.entity() ? this.route.label : '找书' })
          if (this.entity() && r.connected) {
            action({ icon: r.prefs.grid ? $r('app.media.ic_view_list') : $r('app.media.ic_grid_view'),
              label: r.prefs.grid ? '列表视图' : '网格视图', color: r.p.muted, tap: () => r.settings(p => { p.grid = !p.grid; }) })
          } else if (this.localOnly && r.copies.length) { link({ label: '下载中心', tap: () => r.go('downloads') }) }
          else if (r.connected) { libraryChoice(this.data) }
        }.width('100%').padding({ left: 6, right: 12 })
        if (!this.entity()) {
          Column() {
            this.searchBox()
            Row().height(12)
            if (!r.connected) {
              caption({ text: this.ready.length ? '网络已断开，正在搜索本机下载' : '网络已断开', color: r.p.primary })
            } else {
              Segments({ labels: this.ready.length ? scopes.concat(['本机']) : scopes, index: this.scope, choose: (i: number) => {
                this.scope = i;
                this.search(this.query, true);
              } })
            }
            Row().height(3)
          }.padding({ left: 19, right: 19 }).width('100%')
        }
        if (this.localOnly) {
          Row() {
            caption({ text: '本机可听 · ' + this.books.length + ' 本', color: r.p.muted })
            Blank()
            action({ icon: r.prefs.grid ? $r('app.media.ic_view_list') : $r('app.media.ic_grid_view'),
              label: r.prefs.grid ? '切换为列表' : '切换为网格', color: r.p.muted, tap: () => r.settings(p => { p.grid = !p.grid; }) })
          }.height(51).width('100%').padding({ left: 19, right: 6 })
        } else if (!this.scope && !this.entity()) { this.tools() }
        this.results()
        if (this.next || this.trail.length || this.total > 1) { this.pagination() }
      }.width('100%').height('100%').padding({ bottom: r.bottom + 83 })
      if (r.panel === 'filters' && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ReaderSheet({ title: '收听进度' }) {
          ForEach(labels, (label: string, i: number) => {
            option({ text: label, selected: this.filter === i, choose: () => {
              this.filter = i;
              r.panel = '';
              this.load([]);
            } })
          }, (label: string) => label)
        }
      }
    }.width('100%').height('100%')
  }
}

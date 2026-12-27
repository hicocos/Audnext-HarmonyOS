import { JacketLight } from '../core/Jacket';
import { catalog } from '../core/Library';
import { Artwork } from '../platform/Artwork';
import { JacketWash } from './JacketWash';
import { TabBody } from './TabBody';
import { Book, Bookmark, Entity, Page, Person, Progress as ServerProgress, statusText } from '../core/Models';
import { Works, albumDescription, personImage, relatedQuery, seriesLabel, volumeLabel } from '../core/Works';
import { BookClock, clock, percent } from '../core/Timeline';
import { ApiError, NetworkError, explain, safeId } from '../core/Site';
import { Books } from '../model/Books';
import { r } from '../model/Reader';
import { action, alpha, caption, Glass, glyph, mix } from './Theme';
import { active, albumPaneWidth, BookRow, failure, hint, link, loading, progressLine, reach, Segments } from './Common';
import { Cover, coverTint } from './Cover';
import { Chapters } from './Chapters';
import { PanelName } from '../core/Navigation';
import { BookLink, sharedPosition } from '../core/Sharing';

interface BarArgs {
  book: Book;
}

interface ArtArgs {
  book: Book;
}

interface StatsArgs {
  book: Book;
  time: BookClock;
}

interface SummaryArgs {
  text: string;
}

interface BookmarksArgs {
  book: Book;
  time: BookClock;
}

interface AlbumArgs {
  book: Book;
}

@ComponentV2
export struct DetailPage {
  @Param @Require item: string;
  @Param @Require data: Books;
  @Param generation: number = 0;
  @Param @Require shared: BookLink | undefined;
  @Local hideLink: boolean = false;
  @Local book?: Book;
  @Local time?: BookClock;
  @Local error: string = '';
  @Local ink: string = '';
  @Local tones?: JacketLight;
  @Local portrait?: Artwork;
  @Local at: number = 0;
  @Local marks: Bookmark[] = [];
  @Local marksError: string = '';
  @Local related: Book[] = [];
  @Local relatedMore: boolean = false;
  @Local description: string = '';
  private works?: Works;
  private relatedKey = '';
  @Local loadingRelated: boolean = false;
  @Local relatedError: string = '';
  @Local tab: number = 0;
  @Local expanded: boolean = true;
  @Local longText: boolean = false;
  @Local shortened: boolean = false;
  @Local paragraphHeight: number = 0;
  private fullHeight: number = 0;
  private previewHeight: number = 0;
  private paragraph = new TextController();
  private introAnimation = 0;
  @Local collapsed: boolean = false;

  private overview: Scroller = new Scroller();
  private dead = false;
  private serial = 0;

  private prior = 0;
  private introY = 0;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.dead = true;
  }

  @Monitor('generation')
  resumed(): void {
    if (!this.dead && this.data === r.books) this.load();
  }

  private async load(): Promise<void> {
    const api = r.client!;
    const id = ++this.serial;
    this.error = '';
    try {
      const path = 'items/' + safeId(this.item);
      let result: Book;
      let offline = false;
      try {
        if (!r.connected && r.local(this.item)) throw new NetworkError();
        result = await r.detail(this.item);
      } catch (e) {
        if (r.client !== api || this.dead || id !== this.serial) return;
        if (!(e instanceof NetworkError || e instanceof ApiError && e.status >= 500)) throw e as Error;
        const cached = r.downloads?.cached(this.item);
        if (!cached) throw e as Error;
        result = cached;
        offline = true;
      }
      if (this.dead || r.client !== api || id !== this.serial) return;
      if (result.item_id !== this.item || !result.title) throw new Error('书目信息不匹配');
      this.ink = coverTint(result.title);
      this.time = result.timeline ? new BookClock(result.timeline) : undefined;
      this.at = 0;
      const local = r.journal?.recent(this.item);
      if (local?.position.media_version_id === result.media_version_id && local) this.at = local.position.book_ms;
      const text = albumDescription(result.description ?? '');
      if (this.description !== text) {
        this.introAnimation++;
        this.expanded = true;
        this.longText = false;
        this.shortened = false;
        this.paragraphHeight = 0;
        this.description = text;
      }
      const key = JSON.stringify(relatedQuery(result)) + '/' + result.media_version_id + '/' + offline;
      if (key !== this.relatedKey) {
        this.relatedKey = key;
        this.works = undefined;
        this.loadingRelated = false;
        this.related = [];
        this.relatedMore = false;
        this.relatedError = '';
      }
      this.book = result;
      if (this.tab === 2 && !offline) this.loadRelated();
      if (offline) {
        this.marks = this.data.notes.marks(this.item);
        return;
      }
      this.loadMarks();
      this.loadPortrait(result, id);
      this.data.loadCompletion(this.item).catch(() => {});
      api.get<ServerProgress>(path + '/progress').then((value: ServerProgress) => {
        if (this.dead || id !== this.serial || local?.pending || r.client !== api) return;
        if (value.position?.media_version_id === result.media_version_id) this.at = value.position?.book_ms ?? 0;
        else this.at = 0;
      }).catch(() => {});
    } catch (e) {
      if (this.dead || r.client !== api || id !== this.serial) return;
      if (e instanceof ApiError && [401, 403, 404, 410].includes(e.status)) {
        this.book = undefined;
        this.time = undefined;
        this.works = undefined;
        this.related = [];
        this.relatedKey = '';
      }
      this.error = explain(e as Error);
    }
  }

  private async loadPortrait(book: Book, id: number): Promise<void> {
    const person = book.narrators?.[0] ?? book.authors?.[0];
    const client = r.client;
    if (!person || !client || !r.connected) return;
    try {
      const group = book.narrators?.length ? 'narrators' : 'authors';
      const page = await client.get<Page<Entity>>(catalog({ library: book.library_id, text: person.name,
        category: group, limit: 12, numbered: false }));
      if (this.dead || r.client !== client || this.serial !== id) return;
      const path = personImage(page.items.find((row: Entity) => row.entity_id === person.id)?.avatar);
      const art = path ? await r.art?.load(path, false) : undefined;
      if (!this.dead && this.serial === id && r.client === client) this.portrait = art;
    } catch {}
  }

  @Monitor('data.marksSignal')
  updatedMarks(): void {
    if (this.book) this.marks = this.data.notes.marks(this.book.item_id);
    this.marksError = '';
  }

  async loadMarks(): Promise<void> {
    if (!this.book || this.dead) return;
    try {
      this.marks = await this.data.marks(this.book);
      this.marksError = '';
    } catch (e) {
      this.marksError = explain(e as Error);
    }
  }

  private choose(index: number): void {
    this.tab = index;
    if (index === 2) this.loadRelated();
  }

  private async loadRelated(more: boolean = false): Promise<void> {
    const client = r.client;
    if (!client || !this.book || !r.connected || this.loadingRelated || (this.works && !more)) return;
    const query = relatedQuery(this.book);
    if (!query) return;
    const list = this.works ?? new Works(client, query, this.item);
    this.works = list;
    this.loadingRelated = true;
    this.relatedError = '';
    try {
      await list.load();
      if (this.works !== list || this.dead || r.client !== client) return;
      this.related = list.items;
      this.relatedMore = list.more;
    } catch (e) {
      if (this.works === list && r.client === client && !this.dead) this.relatedError = explain(e as Error);
    } finally {
      if (this.works === list && !this.dead) this.loadingRelated = false;
    }
  }

  private current(): number {
    return r.audio.book?.item_id === this.item && r.audio.book?.media_version_id === this.book?.media_version_id ?
      r.audio.position : this.at;
  }

  private get pane(): number { return albumPaneWidth(this.book); }

  private get split(): boolean { return this.pane < r.contentWidth; }

  private get hero(): number {
    const scale = Math.min(3, Math.max(1, r.prefs.font ? r.prefs.font / 100 : r.context?.config.fontSizeScale ?? 1));
    if (r.p.clear) {
      const people = this.book?.narrators?.length || this.book?.authors?.length;
      return Math.min(224, Math.max(122, this.pane * 0.42)) + (people ? 94 : 58) * scale;
    }
    return Math.max(84 + 96 * scale, Math.min(270, this.pane * 0.57));
  }

  private get headingInk(): string {
    return r.p.clear ? r.p.ink : '#FFFFFF';
  }

  private get headerHeight(): number {
    return r.top + 56;
  }

  private get subHeight(): number {
    return Math.max(245, r.height - reach() - this.headerHeight - 64);
  }

  private more(book: Book, panel: PanelName): void {
    r.bookPanel(book, panel, '', panel === 'albumMenu' ? this.current() : undefined);
  }

  @Builder
  bar($$: BarArgs) {
    Row({ space: 9 }) {
      Stack() {
        action({ icon: $r('app.media.ic_arrow_back'), label: '返回', color: this.headingInk, tap: () => r.back() })
      }.width(47).height(44).attributeModifier(new Glass(r.p, 23, r.p.clear ? '' : '#391B2028'))
      Text($$.book.title).layoutWeight(1).fontSize(16).fontWeight(600).fontColor(this.headingInk)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).opacity(this.collapsed ? 1 : 0)
        .animation({ duration: r.p.move ? 145 : 0 })
      Row() {
        action({ icon: this.data.favorite($$.book) ? $r('app.media.ic_favorite_filled') : $r('app.media.ic_favorite'),
          liked: this.data.favorite($$.book), label: this.data.favorite($$.book) ? '取消收藏专辑' : '收藏专辑', color: this.data.favorite($$.book) ? r.p.clear && !r.p.dark ? '#BC274F' : '#FF8CA7' : this.headingInk, tap: () => r.favorite($$.book) })
        action({ icon: $r('app.media.ic_playlist_add'), label: '加入书单', color: this.headingInk, tap: () => this.more($$.book, 'listPicker') })
        action({ icon: $r('app.media.ic_more_horiz'), label: '更多书籍操作', color: this.headingInk, tap: () => this.more($$.book, 'albumMenu') })
      }.height(44).padding({ left: 3, right: 3 }).attributeModifier(new Glass(r.p, 23, r.p.clear ? '' : '#35191E25'))
    }.height(this.headerHeight).width('100%').padding({ top: r.top, left: 10, right: 12 })
      .backgroundColor(this.collapsed ? r.p.clear ? alpha(r.p.surface, 0.95) : mix(this.ink, '#171820', 0.64) : '#00000000')
      .animation({ duration: r.p.move ? 145 : 0 })
  }

  @Builder
  author(person: Person, kind: string, type: string, leading: boolean) {
    Row({ space: 6 }) {
      if (leading) {
        Stack() {
          if (this.portrait) {
            Image(this.portrait.pixels).width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
          } else { Text(person.name.slice(0, 1)).fontColor(this.headingInk).fontSize(11) }
        }.width(22).height(22).borderRadius(12).clip(true).backgroundColor(r.p.clear ? r.p.selected : '#38FFFFFF')
          .border({ width: 0.7, color: '#80FFFFFF', radius: 12 })
      }
      Text(person.name + ' ' + type).fontColor(leading ? this.headingInk : alpha(this.headingInk, 0.82)).fontSize(14)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: this.pane * 0.36 })
    }.height(39).onClick(() => {
      const people = kind === 'narrators' ? this.book?.narrators : this.book?.authors;
      if (this.book && ((people?.length ?? 0) > 1 || leading && (this.book.authors?.length ?? 0) + (this.book.narrators?.length ?? 0) > 2)) this.more(this.book, 'art');
      else r.go('entity', kind + '/' + person.id, person.name);
    })
  }

  @Builder
  art($$: ArtArgs) {
    Stack({ alignContent: Alignment.Bottom }) {
      if (!r.p.clear) {
        Cover({ book: $$.book, large: true, radius: 0, lettering: false, onInk: (c: string) => { this.ink = c; } })
          .width('100%').height(Math.max(this.pane, this.hero + this.headerHeight)).offset({ y: Math.max(0,
            (this.pane - this.hero - this.headerHeight) * 0.5) })
        Column().width('100%').height('100%').linearGradient({ angle: 180, colors: [
          ['#40111B26', 0], ['#180A0B13', 0.25], [alpha(mix(this.ink, '#191725', 0.76), 0.9), 0.95],
          [mix(this.ink, '#191725', 0.76), 1]] })
      }
      Column({ space: 6 }) {
        if (r.p.clear) {
          Cover({ book: $$.book, large: true, fitted: true,
            onLight: (value: JacketLight) => { this.tones = value; } })
            .width('100%').layoutWeight(1).margin({ top: this.headerHeight + 7 })
        }
        Text($$.book.title).fontSize(23).fontWeight(FontWeight.Bold).fontColor(this.headingInk).lineHeight(30)
          .textAlign(TextAlign.Center).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .textShadow({ radius: r.p.clear ? 0 : 6, color: r.p.clear ? '#00000000' : '#6A000000', offsetY: 2 })
        if ($$.book.narrators?.length || $$.book.authors?.length) {
          Row({ space: 9 }) {
            if ($$.book.narrators?.length) { this.author($$.book.narrators![0], 'narrators', '演播', true) }
            if ($$.book.narrators?.length && $$.book.authors?.length) { Text('·').fontSize(14).fontColor(alpha(this.headingInk, 0.65)) }
            if ($$.book.authors?.length) { this.author($$.book.authors![0], 'authors', '著', !$$.book.narrators?.length) }
          }
        }
      }.width('100%').height(r.p.clear ? '100%' : undefined).padding({ left: 16, right: 16, bottom: 12 })
    }.width('100%').height(this.hero + this.headerHeight).clip(true)
      .onClick(() => this.more($$.book, 'art'))
  }

  private get finished(): boolean {
    return this.data.completions.get(this.item)?.completed ?? this.book?.card?.completed ?? false;
  }

  private stacked(book: Book): boolean {
    const copy = !!r.local(this.item) || r.allowed(book);
    const font = r.prefs.font > 0 ? r.prefs.font / 100 : r.context?.config.fontSizeScale ?? 1;
    return this.pane - 62 < 212 * font + (copy ? 95 : 46);
  }

  private playLabel(book: Book, time: BookClock): string {
    if (active(book)) return '播放器';
    if (!this.current()) return '开始收听';
    return this.current() >= time.data.duration_ms ? '从头播放' : '继续收听';
  }

  private playAlbum(book: Book, time: BookClock): void {
    if (active(book)) r.expand(false);
    else if (this.current() >= time.data.duration_ms) r.play(book, 0, true);
    else r.play(book);
  }

  @Builder
  statsText(time: BookClock) {
    Column({ space: 4 }) {
      Text('全 ' + time.sections.length + ' 章  ·  ' + clock(time.data.duration_ms))
        .fontColor(r.p.ink).fontSize(14).fontWeight(600).lineHeight(19)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.current() > 0 || this.finished) {
        Text((this.finished ? '已听完' : time.index(this.current()) >= 0 && time.sections.length > 1 ?
          '听至第 ' + (time.index(this.current()) + 1) + ' 章' : '已听 ' + percent(this.current(), time.data.duration_ms))
          + '  ·  ' + clock(this.current())).fontSize(13).fontColor(r.p.muted).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        progressLine({ at: this.current(), total: time.data.duration_ms, p: r.p })
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  copyButton(book: Book) {
    if (r.local(this.item) || r.allowed(book)) {
      action({ icon: r.local(this.item) ? $r('app.media.ic_offline_pin') : $r('app.media.ic_download'),
        label: r.local(this.item) ? '本机副本' : '下载整书', color: r.p.primary, tap: () => r.download(book) })
    }
  }

  @Builder
  playButton(book: Book, time: BookClock) {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 3 }) {
        glyph({ icon: active(book) ? $r('app.media.ic_headphones_filled') : $r('app.media.ic_play_arrow'),
          color: r.p.onPrimary, size: 21 })
        Text(this.playLabel(book, time)).fontColor(r.p.onPrimary).fontWeight(600).fontSize(14).maxLines(1)
      }.padding({ left: 13, right: 13, top: 10, bottom: 10 })
    }.padding(0).constraintSize({ minHeight: 48 }).width(this.stacked(book) ? '100%' : undefined)
      .backgroundColor(r.p.primary).accessibilityText(this.playLabel(book, time))
      .enabled(active(book) || r.playableCopy(book) ||
        (!!book.permissions?.play && !statusText(book) && r.profile?.site.web_playback !== false && r.connected))
      .onClick(() => this.playAlbum(book, time))
  }

  @Builder
  stats($$: StatsArgs) {
    Column({ space: 11 }) {
      if (this.stacked($$.book)) {
        this.statsText($$.time)
        Row({ space: 8 }) {
          this.copyButton($$.book)
          Column() {
            this.playButton($$.book, $$.time)
          }.layoutWeight(1)
        }.width('100%')
      } else {
        Row({ space: 7 }) {
          Column() { this.statsText($$.time) }.layoutWeight(1)
          this.copyButton($$.book)
          this.playButton($$.book, $$.time)
        }.width('100%')
      }
    }.width('100%').padding({ left: 12, right: 12, top: 11, bottom: 11 })
      .attributeModifier(new Glass(r.p, 23, r.p.clear ? alpha(r.p.surface, 0.96) : r.p.surface))
  }

  private measureSummary(height: number): void {
    if (this.shortened || this.paragraphHeight || !height) return;
    let lines = 0;
    try { lines = this.paragraph.getLayoutManager().getLineCount(); } catch {}
    this.fullHeight = height;
    this.previewHeight = lines > 0 ? Math.ceil(height / lines * 4) : 96;
    this.longText = lines > 0 ? lines > 4 : height > 98;
  }

  private toggleSummary(): void {
    if (!this.longText) return;
    if (this.expanded && this.prior > this.introY - this.headerHeight) {
      this.overview.scrollTo({ xOffset: 0, yOffset: Math.max(0, this.introY - this.headerHeight) });
    }
    const id = ++this.introAnimation;
    const opening = !this.expanded;
    this.expanded = opening;
    if (!r.p.move || this.fullHeight <= this.previewHeight) {
      this.shortened = !opening;
      this.paragraphHeight = 0;
      return;
    }
    if (!this.paragraphHeight) this.paragraphHeight = opening ? this.previewHeight : this.fullHeight;
    this.shortened = false;
    // Clip a full-size paragraph until the fourth line is reached. Changing
    // maxLines at the start of the transition makes the album header jump.
    this.getUIContext().animateTo({
      duration: opening ? 310 : 215, curve: Curve.FastOutSlowIn,
      onFinish: () => {
        if (id !== this.introAnimation || this.dead) return;
        this.shortened = !opening;
        this.paragraphHeight = 0;
      }
    }, () => { this.paragraphHeight = opening ? this.fullHeight : this.previewHeight; });
  }

  @Builder
  summary($$: SummaryArgs) {
    Column() {
      Row() {
        Text('简介').fontSize(16).fontWeight(600).fontColor(r.p.ink).layoutWeight(1)
        if (this.longText) {
          Text(this.expanded ? '收起简介' : '展开简介').fontSize(13).fontColor(r.p.primary)
          glyph({ icon: this.expanded ? $r('app.media.ic_expand_less') : $r('app.media.ic_expand_more'), color: r.p.primary, size: 17 })
        }
      }.width('100%').height(48)
      Stack({ alignContent: Alignment.TopStart }) {
        Text($$.text, { controller: this.paragraph }).width('100%').fontColor(r.p.muted).fontSize(14).lineHeight(24)
          .height(this.paragraphHeight ? this.fullHeight : undefined)
          .maxLines(this.shortened ? 4 : 10000).textOverflow({ overflow: TextOverflow.Ellipsis })
          .onAreaChange((_old: Area, area: Area) => this.measureSummary(Number(area.height)))
      }.width('100%').height(this.paragraphHeight || undefined).clip(true)
    }.width('100%').padding({ top: 8, bottom: 9 })
      .onAreaChange((_old: Area, area: Area) => { this.introY = Number(area.globalPosition.y) + this.prior; })
      .onClick(() => this.toggleSummary())
  }

  @Builder
  bookmarks($$: BookmarksArgs) {
    List({ space: 4 }) {
      ListItem() {
        Row({ space: 10 }) {
          Button('加书签 · ' + clock(this.current())).fontSize(14).layoutWeight(1).height(46)
            .backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
            .onClick(() => {
              r.mark($$.book, $$.time.point(this.current()));
              r.run(() => r.saveMark(''));
            })
          Button('写笔记').fontSize(14).fontColor(r.p.primary).backgroundColor(r.p.selected).height(46)
            .onClick(() => r.mark($$.book, $$.time.point(this.current())))
        }.width('100%').padding({ top: 10, bottom: 10 })
      }
      if (this.marksError) {
        ListItem() { failure({ message: this.marksError, retry: () => this.loadMarks() }) }
      } else if (!this.marks.length) {
        ListItem() { hint({ title: '还没有书签', message: '听到想留的段落，在播放器中添加书签。' }) }
      }
      ForEach(this.marks, (mark: Bookmark) => {
        ListItem() {
          Row({ space: 10 }) {
            glyph({ icon: $r('app.media.ic_bookmark_filled'), color: r.p.primary, size: 19 })
            Column({ space: 4 }) {
              Text(mark.note || $$.time.chapter(mark.position.book_ms).title).maxLines(3)
                .fontSize(15).fontColor(r.p.ink).textOverflow({ overflow: TextOverflow.Ellipsis })
              caption({ text: clock(mark.position.book_ms), color: r.p.muted })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start).onClick(() => {
              if (mark.position.media_version_id === $$.book.media_version_id) r.play($$.book, mark.position.book_ms);
              else r.message('这枚书签属于旧版音频');
            })
            action({ icon: $r('app.media.ic_edit'), label: '编辑书签', color: r.p.primary, tap: () => r.mark($$.book, mark.position, mark), size: 20 })
          }.width('100%').padding({ top: 8, bottom: 8 })
        }
      }, (mark: Bookmark) => mark.bookmark_id + '/' + mark.revision)
    }.width('100%').height('100%')
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      .visibility(this.tab === 1 ? Visibility.Visible : Visibility.Hidden)
  }

  @Builder
  relatedBooks() {
    List() {
      ForEach(this.related, (book: Book) => {
        ListItem() { BookRow({ book: book, subtitle: volumeLabel(book) }) }
      }, (b: Book) => b.item_id)
      if (this.loadingRelated) {
        ListItem() { loading({}) }
      } else if (this.relatedError) {
        ListItem() { failure({ message: this.relatedError, retry: () => this.loadRelated(true) }) }
      } else if (!r.connected) {
        ListItem() { hint({ title: '联网后查看相关作品', icon: $r('app.media.ic_cloud_off') }) }
      } else if (this.relatedMore) {
        ListItem() { link({ label: '加载更多', tap: () => this.loadRelated(true) }) }
      } else if (!this.related.length) {
        ListItem() { hint({ title: '暂无相关作品' }) }
      }
    }.width('100%').height('100%')
      .onReachEnd(() => {
        if (this.tab === 2 && this.relatedMore && !this.relatedError) this.loadRelated(true);
      })
      .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
      .visibility(this.tab === 2 ? Visibility.Visible : Visibility.Hidden)
  }

  @Builder
  sharedTime($$: AlbumArgs) {
    Row({ space: 8 }) {
      if (this.shared && sharedPosition(this.shared, $$.book.timeline) !== undefined) {
        Text('分享位置 · ' + clock(this.shared.at!)).fontSize(14).fontColor(r.p.ink).layoutWeight(1)
        if (r.playableCopy($$.book) || ($$.book.permissions?.play && !statusText($$.book) && r.profile?.site.web_playback !== false)) {
          Button('从这里听').fontColor(r.p.primary).fontSize(14).backgroundColor(Color.Transparent)
            .onClick(() => r.play($$.book, this.shared!.at))
        }
      } else {
        Text('音频版本已变化，分享位置已失效').fontSize(14).fontColor(r.p.muted).layoutWeight(1)
      }
      action({ icon: $r('app.media.ic_close'), label: '关闭分享位置', color: r.p.ink, tap: () => { this.hideLink = true; } })
    }.width('100%').backgroundColor(r.p.selected).borderRadius(19).padding({ left: 13 }).margin({ top: 8 })
  }

  @Builder
  sections($$: BookmarksArgs) {
    Column() {
      Segments({ labels: ['目录', '书签', '相关作品'], index: this.tab, choose: (i: number) => this.choose(i) })
    }.width('100%').padding({ top: 10, bottom: 10 })
    Column() {
      TabBody({ index: this.tab, count: 3, motion: false, choose: (i: number) => this.choose(i) }) {
        Stack() {
          Chapters({ book: $$.book, time: $$.time, at: this.current(), marks: this.marks,
            reveal: () => { if (!this.split) this.overview.scrollEdge(Edge.Bottom); } })
            .visibility(this.tab === 0 ? Visibility.Visible : Visibility.Hidden)
          this.bookmarks({ book: $$.book, time: $$.time })
          this.relatedBooks()
        }.width('100%').height('100%')
      }
    }.width('100%').height(this.split ? undefined : this.subHeight).layoutWeight(this.split ? 1 : 0)
  }

  @Builder
  overviewPane($$: AlbumArgs) {
    Scroll(this.overview) {
      Column() {
        this.art({ book: $$.book })
        Stack({ alignContent: Alignment.Top }) {
          if (!r.p.clear) {
            Row().width('100%').height(44).linearGradient({ angle: 180, colors: [
              [mix(this.ink, '#191725', 0.76), 0], [alpha(mix(this.ink, '#191725', 0.76), 0), 1]] })
          }
          Column() {
            if (this.time) { this.stats({ book: $$.book, time: this.time }) }
            if (!r.playableCopy($$.book) && (statusText($$.book) || !this.time || !$$.book.permissions?.play || r.profile?.site.web_playback === false)) {
              Text(statusText($$.book) || (!this.time ? '此书暂无可用的音轨' :
                r.profile?.site.web_playback === false ? '站点未开放同源播放' : '站点未确认播放权限'))
                .fontSize(14).fontColor(r.p.danger).width('100%').margin({ top: 13 })
              Row() {
                link({ label: '检查播放权限', tap: () => r.go('connection', this.item) })
              }.width('100%')
            }
            if ($$.book.tags?.length || $$.book.series?.length) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach($$.book.series ?? [], (series: Person) => {
                    Text(seriesLabel(series)).fontSize(13).fontColor(r.p.primary).fontWeight(600)
                      .padding({ top: 9, bottom: 9, left: 13, right: 13 }).backgroundColor(r.p.selected).borderRadius(24)
                      .accessibilityText('查看系列 ' + seriesLabel(series))
                      .onClick(() => r.go('entity', 'series/' + series.id, series.name))
                  }, (series: Person) => series.id + '/' + seriesLabel(series))
                  ForEach($$.book.tags ?? [], (tag: string) => {
                    Text(tag).fontSize(13).fontColor(r.p.primary).padding({ top: 7, bottom: 7, left: 12, right: 12 })
                      .backgroundColor(r.p.card).borderRadius(24).onClick(() => r.go('find', 'tag', tag))
                  }, (tag: string, i: number) => tag + '/' + i)
                }
              }.width('100%').align(Alignment.Start).scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off).margin({ top: 12 })
            }
            if (this.description) { this.summary({ text: this.description }) }
            if (!this.hideLink && this.shared?.at !== undefined) { this.sharedTime({ book: $$.book }) }
            if (this.time && !this.split) {
              this.sections({ book: $$.book, time: this.time })
            }
          }.width('100%').padding({ left: 19, right: 19 })
        }.width('100%')
      }.width('100%').padding({ bottom: this.split ? 24 : 0 })
    }.height('100%').width('100%').align(Alignment.Top).scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      .onDidScroll((_x: number, y: number) => {
        this.prior = this.overview.currentOffset().yOffset;
        this.collapsed = this.prior >= this.hero * 0.64;
      })
    this.bar({ book: $$.book })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.book) {
        if (r.p.clear && !r.p.night && this.tones) { JacketWash({ tones: this.tones, dark: r.p.dark }) }
        Row() {
          Stack({ alignContent: Alignment.Top }) {
            this.overviewPane({ book: this.book })
          }.width(this.pane).height('100%').clip(true)
          if (this.split && this.time) {
            if (r.verticalFold && !r.beside) {
              Row().width(r.fold!.gap + 18)
            } else {
              Stack() {
                Divider().vertical(true).strokeWidth(1).height('100%').color(r.p.hairline)
              }.width(14).height('100%')
            }
            Column() {
              this.sections({ book: this.book, time: this.time })
            }.height('100%').layoutWeight(1).padding({ top: r.top, left: 19, right: 19 })
          }
        }.width('100%').height('100%').alignItems(VerticalAlign.Top)
      } else {
        Column() {
          Row() {
            action({ icon: $r('app.media.ic_arrow_back'), label: '返回', color: r.p.ink, tap: () => r.back() })
          }.width('100%').padding({ left: 8, top: r.top })
          if (this.error) { failure({ message: this.error, retry: () => this.load() }) }
          else { loading({ label: '正在读取专辑' }) }
        }.width('100%')
      }
    }.width('100%').height('100%').padding({ bottom: reach() })
  }
}

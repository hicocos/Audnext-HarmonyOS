import { TabBody } from './TabBody';
import { DownloadCenter } from './DownloadCenter';
import { Book, Collection, TrackFavorite } from '../core/Models';
import { allPages, listCount } from '../core/Library';
import { offlineTitles } from '../core/Orders';
import { favoriteOrder, playableFavorite } from '../core/PlayOrder';
import { clock } from '../core/Timeline';
import { explain } from '../core/Site';
import { Books } from '../model/Books';
import { r } from '../model/Reader';
import { action, caption, glyph, pill } from './Theme';
import { BookRow, failure, hint, link, loading, reach, section, Segments, tiles } from './Common';

interface TrackGroup {
  item: Book;
  track_count: number;
}

@ComponentV2
export struct AudioFavorites {
  @Local groups: TrackGroup[] = [];
  @Local tracks: TrackFavorite[] = [];
  @Local all: boolean = false;
  @Local busy: boolean = false;
  @Local error: string = '';
  @Param item: string = '';
  private sequence = 0;

  aboutToAppear(): void {
    this.load();
  }

  @Computed
  get favoritesVersion(): string {
    return r.foregroundId + '/' + (r.books?.trackSignal ?? 0);
  }

  @Monitor('favoritesVersion')
  changed(): void { this.load(); }

  aboutToDisappear(): void { this.sequence++; }

  private async load(): Promise<void> {
    const id = ++this.sequence;
    this.busy = true;
    this.error = '';
    try {
      const api = r.client!;
      if (this.item || this.all) {
        const path = 'me/track-favorites?limit=60' + (this.item ? '&item_id=' + encodeURIComponent(this.item) : '');
        const tracks = await allPages<TrackFavorite>(api, path);
        if (id === this.sequence) this.tracks = tracks;
      } else {
        const groups = await allPages<TrackGroup>(api, 'me/track-favorites/albums?limit=60');
        if (id === this.sequence) this.groups = groups;
      }
    } catch (e) {
      if (id === this.sequence) this.error = explain(e as Error);
    } finally {
      if (id === this.sequence) this.busy = false;
    }
  }

  private playFrom(index: number, exact: boolean = true): void {
    const order = favoriteOrder(this.tracks, index, exact);
    if (order.index >= 0) r.playQueue(order.items, order.index, '收藏连播', exact);
    else r.message('已收藏的音频暂时无法播放');
  }

  build() {
    Column() {
      if (!this.item) {
        Row() {
          link({ label: '按专辑', tap: () => { this.all = false; this.load(); }, color: this.all ? r.p.muted : r.p.primary })
          Text('｜').fontSize(12).fontColor(r.p.muted)
          link({ label: '全部音频', tap: () => { this.all = true; this.load(); }, color: this.all ? r.p.primary : r.p.muted })
        }.width('100%').justifyContent(FlexAlign.End)
      }
      if (this.busy) {
        loading({})
      } else if (this.error) {
        failure({ message: this.error, retry: () => this.load() })
      } else if (this.item || this.all) {
        if (this.tracks.length) {
          Row() {
            caption({ text: this.tracks.length + ' 集', color: r.p.muted })
            Blank()
            pill({ text: '全部播放', icon: $r('app.media.ic_play_arrow'), p: r.p, tap: () => this.playFrom(0, false) })
          }.width('100%').margin({ bottom: 8 })
          ForEach(this.tracks, (t: TrackFavorite, i: number) => {
            BookRow({ book: t.item, trackId: t.track.track_id, title: t.track.label ?? '第 ' + t.track.ordinal + ' 集',
              subtitle: t.item.title + ' · ' + (playableFavorite(t) ? clock(t.track.duration_ms) : '暂不可用'),
              play: playableFavorite(t),
              listen: () => this.playFrom(i) })
          }, (t: TrackFavorite) => t.item.item_id + '/' + t.track.track_id)
        } else { hint({ title: '还没有收藏音频' }) }
      } else if (!this.groups.length) {
        hint({ title: '还没有收藏音频', message: '播放时点爱心，保存喜欢的单集。', icon: $r('app.media.ic_favorite') })
      } else {
        ForEach(this.groups, (group: TrackGroup) => {
          BookRow({ book: group.item, subtitle: group.track_count + ' 集', play: false,
            open: () => r.go('audioFavorites', group.item.item_id, group.item.title) })
        }, (group: TrackGroup) => group.item.item_id)
      }
    }.width('100%')
  }
}

@ComponentV2
export struct ShelfPage {
  @Param @Require data: Books;
  @Local category: number = 0;
  @Local pulling: boolean = false;
  @Local shown: number = 48;
  private scroller = new Scroller();

  aboutToAppear(): void {
    this.category = this.data.shelfCategory;
    this.shown = this.data.shelfShown;
    this.data.shelf(r.shelf);
  }

  @Computed
  get reset(): number { return r.reselected; }

  @Monitor('reset')
  top(): void {
    if (r.shelf !== 3 && r.tab === 3) this.scroller.scrollTo({ xOffset: 0, yOffset: 0, animation: r.p.move });
  }

  @Monitor('category', 'shown')
  store(): void {
    this.data.shelfCategory = this.category;
    this.data.shelfShown = this.shown;
  }

  @Computed
  get connected(): boolean { return r.connected; }

  @Computed
  get resumed(): Book[] {
    return offlineTitles(r.copies, this.data.history, true)
      .filter((book: Book) => !this.data.library || book.library_id === this.data.library);
  }

  @Computed
  get listening(): Book[] { return this.data.continued; }

  @Monitor('connected')
  networkChanged(): void {
    if (this.data === r.books) this.data.shelf(r.shelf);
  }

  private switchPage(i: number): void {
    if (r.shelf === i) return;
    if (r.shelf !== 3) this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    r.shelf = i;
    this.shown = 48;
    this.data.shelf(i);
  }

  @Builder
  collection(list: Collection) {
    Row({ space: 13 }) {
      Stack() {
        glyph({ icon: $r('app.media.ic_library_music'), color: r.p.primary, size: 26 })
      }.width(50).height(50).borderRadius(14).backgroundColor(r.p.selected)
      Column({ space: 3 }) {
        Text(list.name).fontSize(16).fontWeight(600).fontColor(r.p.ink)
        caption({ text: listCount(list), color: r.p.muted })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 19 })
    }.width('100%').height(70).onClick(() => r.go('collection', list.collection_id, list.name))
  }

  @Builder
  favorites() {
    if (r.profile?.site.track_favorites) {
      Row({ space: 7 }) {
        ForEach(['专辑', '音频'], (label: string, i: number) => {
          Button(label).fontColor(this.category === i ? r.p.primary : r.p.ink)
            .backgroundColor(this.category === i ? r.p.selected : Color.Transparent)
            .height(36).fontSize(14).onClick(() => { this.category = i; })
        }, (label: string) => label)
      }.width('100%').margin({ top: 4, bottom: 11 })
    }
    if (this.category === 1 && r.profile?.site.track_favorites) {
      AudioFavorites()
    } else if (this.data.favoriteBooks.length) {
      tiles({ books: this.data.favoriteBooks.slice(0, this.shown) })
    } else if (!this.data.loadingShelf) {
      hint({ title: '还没有收藏专辑', message: '点击专辑页的爱心即可添加。', icon: $r('app.media.ic_favorite') })
    }
  }

  @Builder
  content() {
    Column() {
      if ((!r.connected || this.data.usingCopies) && r.shelf === 0) {
        section({ title: '可离线续听', label: r.copies.length ? '全部下载' : '', more: () => this.switchPage(3) })
        ForEach(this.resumed.slice(0, this.shown), (book: Book) => {
          BookRow({ book: book, listen: () => r.listenLocal(book.item_id) })
        }, (book: Book) => book.item_id + '/' + (book.card?.progress_ms ?? 0))
        if (!this.resumed.length) {
          hint({ title: '暂无可离线续听的书', message: '重新连接后可查看其他设备的收听记录。' })
        }
      } else if (!r.connected && r.shelf === 1) {
        hint({ title: '网络未连接', message: '联网后可查看收藏的专辑和音频。', icon: $r('app.media.ic_cloud_off') })
      } else if (this.data.shelfError) {
        failure({ message: this.data.shelfError, retry: () => this.data.shelf(r.shelf) })
      } else if (r.shelf === 0) {
        section({ title: '最近在听', label: '已听完', more: () => r.go('history') })
        ForEach(this.listening.slice(0, this.shown), (book: Book) => {
          BookRow({ book: book })
        }, (book: Book) => book.item_id + '/' + (book.card?.progress_ms ?? 0))
        if (!this.listening.length && !this.data.loadingShelf) {
          hint({ title: '还没有在听的书', message: '到「发现」选一本喜欢的书。' })
        }
      } else if (r.shelf === 1) {
        this.favorites()
      } else if (r.shelf === 2) {
        if (this.data.localLists) {
          section({ title: '本机书单' })
          caption({ text: '仅显示之前打开过的书单及其中可离线播放的书。', color: r.p.muted })
        } else {
          section({ title: '我的书单', label: '新建书单', more: () => { r.editingBook = undefined; r.panel = 'createList'; } })
        }
        ForEach(this.data.collections, (list: Collection) => {
          this.collection(list)
        }, (list: Collection) => list.collection_id + '/' + list.revision)
        if (!this.data.collections.length && !this.data.loadingShelf) {
          hint({ title: this.data.localLists ? '暂无可离线收听的书单' : '还没有书单',
            message: this.data.localLists ? '联网打开书单并下载其中的书籍。' : '新建书单，按喜欢的顺序收听。',
            icon: $r('app.media.ic_library_music') })
        }
      }
      if (this.data.loadingShelf && !this.pulling) { loading({}) }
    }.width('100%').padding({ top: 10, bottom: reach() })
  }

  build() {
    Column() {
      Row() {
        Text('书架').fontSize(24).fontWeight(FontWeight.Bold).fontColor(r.p.ink).layoutWeight(1)
        action({ icon: $r('app.media.ic_search'), label: '找书', color: r.p.ink, tap: () => r.go('find') })
        action({ icon: $r('app.media.ic_history'), label: '收听历史', color: r.p.ink, tap: () => r.go('history') })
        if (r.mayDownload) {
          action({ icon: $r('app.media.ic_download'), label: '下载中心', color: r.p.ink, tap: () => r.go('downloads') })
        }
      }.height(61).width('100%').padding({ left: 19, right: 7 })
      Column() {
        Segments({ labels: r.showDownloads ? ['在听', '收藏', '书单', r.mayDownload ? '下载' : '本机'] :
          ['在听', '收藏', '书单'], index: r.shelf, choose: (i: number) => this.switchPage(i) })
        Column() {
          TabBody({ index: r.shelf, count: r.showDownloads ? 4 : 3, choose: (i: number) => this.switchPage(i) }) {
            if (r.shelf === 3 && r.showDownloads) {
              DownloadCenter({ embedded: true }).layoutWeight(1)
            } else {
              Refresh({ refreshing: this.pulling }) {
                Scroll(this.scroller) {
                  this.content()
                }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
                  .initialOffset({ yOffset: this.data.positions.get(10 + r.shelf) ?? 0 })
                  .onDidScroll((_x: number, y: number) => {
                    if (r.tab === 3 && r.shelf !== 3 && y) {
                      this.data.positions.set(10 + r.shelf, Math.max(0, this.scroller.currentOffset().yOffset));
                    }
                  })
                  .onReachEnd(() => { this.shown += 36; })
              }.layoutWeight(1).onRefreshing(() => {
                this.pulling = true;
                this.data.shelf(r.shelf).finally(() => { this.pulling = false; });
              })
            }
          }
        }.layoutWeight(1)
      }.padding({ left: 19, right: 19 }).layoutWeight(1)
    }.width('100%').height('100%')
  }
}

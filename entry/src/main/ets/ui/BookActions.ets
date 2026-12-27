import { pasteboard } from '@kit.BasicServicesKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { Book, Person, statusText } from '../core/Models';
import { clock } from '../core/Timeline';
import { safeId } from '../core/Site';
import { bookAddress } from '../core/Sharing';
import { localHttp } from '../core/Lan';
import { r } from '../model/Reader';
import { active, bookPosition, navRow, section, switchRow } from './Common';
import { Cover } from './Cover';
import { ConfirmSheet, ReaderSheet } from './Drawer';
import { action, caption, pill } from './Theme';

@ComponentV2
struct ShareBook {
  @Param @Require book: Book;
  @Local include: boolean = false;
  @Local at: number = 0;

  aboutToAppear(): void {
    this.at = Math.floor(bookPosition(this.book));
  }

  private address(): string {
    return bookAddress({ origin: r.profile!.origin, item: this.book.item_id, version: this.book.media_version_id,
      at: this.include && this.at > 0 ? this.at : undefined });
  }

  private async copy(): Promise<void> {
    const value = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.address());
    await pasteboard.getSystemPasteboard().setData(value);
    r.message('书籍链接已复制');
  }

  private async share(): Promise<void> {
    if (!r.context) return;
    const data = new systemShare.SharedData({ utd: uniformTypeDescriptor.UniformDataType.HYPERLINK,
      title: this.book.title, content: this.address() });
    await new systemShare.ShareController(data).show(r.context, {});
  }

  build() {
    ReaderSheet({ title: '分享书籍' }) {
      Text(this.book.title).fontSize(17).fontWeight(600).fontColor(r.p.ink)
      Text(this.address()).fontColor(r.p.muted).fontSize(14).lineHeight(21).copyOption(CopyOptions.InApp)
        .margin({ top: 12, bottom: 12 })
      if (r.profile && localHttp(r.profile.origin)) {
        caption({ text: '链接含局域网地址，仅向可信的同网读者分享。HTTP 站点需手动确认连接。', color: r.p.orange })
      } else {
        caption({ text: '收件人仍需有本站的书籍访问权限。', color: r.p.muted })
      }
      if (this.at > 0 && this.book.media_version_id) {
        switchRow({ title: '带上收听位置 · ' + clock(this.at), checked: this.include,
          toggle: (v: boolean) => { this.include = v; } })
      }
      Row({ space: 12 }) {
        pill({ text: '复制链接', icon: $r('app.media.ic_copy'), p: r.p, tap: () => r.run(() => this.copy()) })
        if (canIUse('SystemCapability.Collaboration.SystemShare')) {
          pill({ text: '分享', icon: $r('app.media.ic_share'), p: r.p, tap: () => r.run(() => this.share()) })
        }
      }.margin({ top: 16 })
    }
  }
}

@ComponentV2
struct BookMenu {
  @Param @Require original: Book;
  @Local detail?: Book;
  @Local finished: boolean = false;
  @Local pending: boolean = false;
  @Local hide: boolean = false;

  aboutToAppear(): void {
    this.finished = this.original.card?.completed === true;
    const client = r.client;
    if (!client || !r.connected) return;
    const path = 'items/' + safeId(this.original.item_id);
    if (!this.original.permissions) {
      r.detail(this.original.item_id).then((value: Book) => {
        if (client === r.client && value.item_id === this.original.item_id) this.detail = value;
      }).catch(() => {});
    }
    client.get<Completion>(path + '/completion').then((v: Completion) => {
      if (client === r.client) this.finished = v.completed;
    }).catch(() => {});
  }

  private async commit(hide: boolean): Promise<void> {
    if (this.pending || !r.books) return;
    this.pending = true;
    const books = r.books;
    try {
      if (hide) await books.hide(this.original);
      else await r.complete(this.original, !this.finished);
      if (r.books !== books) return;
      r.message(hide ? '已从最近在听移除' : this.finished ? '已取消听完标记' : '已标记为听完');
      if (r.panel === 'book' && r.editingBook?.item_id === this.original.item_id) r.panel = '';
    } finally {
      this.pending = false;
    }
  }

  @Computed
  get book(): Book {
    return this.detail ?? this.original;
  }

  @Computed
  get liked(): boolean {
    return r.books?.favorite(this.book) ?? false;
  }

  build() {
    if (this.hide) {
      ConfirmSheet({ title: '从最近在听移除', label: '移除', busy: this.pending,
        description: '从账号的最近在听列表移除《' + this.book.title + '》。续听进度、本机记录和书签将保留。',
        confirm: () => r.run(() => this.commit(true)), dismiss: () => { this.hide = false; } })
    } else {
      ReaderSheet({ title: this.book.title }) {
        if (!statusText(this.book)) {
          navRow({ icon: active(this.book) ? $r('app.media.ic_pause') : $r('app.media.ic_play_arrow'),
            name: active(this.book) ? '暂停' : '收听', tap: () => {
              r.panel = '';
              if (active(this.book)) r.player?.pause();
              else r.play(this.book);
            } })
        }
        navRow({ icon: $r('app.media.ic_auto_stories'), name: '书籍详情', tap: () => {
          const top = r.routes[r.routes.length - 1];
          if (top?.name === 'detail' && top.arg === this.book.item_id) r.panel = '';
          else r.go('detail', this.book.item_id);
        } })
        navRow({ icon: this.liked ? $r('app.media.ic_favorite_filled') : $r('app.media.ic_favorite'),
          name: this.liked ? '取消收藏专辑' : '收藏专辑', tap: () => { r.panel = ''; r.favorite(this.book); } })
        navRow({ icon: $r('app.media.ic_playlist_add'), name: '加入书单', tap: () => r.bookPanel(this.book, 'listPicker') })
        if (r.local(this.book.item_id) || r.allowed(this.book)) {
          navRow({ icon: $r('app.media.ic_download'), name: r.local(this.book.item_id) ? '管理本机副本' : '下载整书',
            tap: () => r.download(this.book) })
        }
        navRow({ icon: $r('app.media.ic_history'), name: '收听明细', tap: () => r.go('activity', this.book.item_id, this.book.title) })
        navRow({ icon: $r('app.media.ic_share'), name: '分享书籍', tap: () => { r.panel = 'share'; } })
        navRow({ icon: $r('app.media.ic_check_circle'), name: this.finished ? '取消听完标记' : '标记为听完',
          tap: () => r.run(() => this.commit(false)) })
        if (this.original.recent_revision) {
          navRow({ icon: $r('app.media.ic_visibility_off'), name: '从最近在听移除', tap: () => { this.hide = true; } })
        }
      }
    }
  }
}

interface Completion {
  completed: boolean;
}

@ComponentV2
struct AlbumArt {
  @Param @Require book: Book;
  @Local zoom: boolean = false;
  @Local magnify: number = 1;

  @Builder
  people(people: Person[], heading: string, kind: string) {
    if (people.length) {
      section({ title: heading })
      ForEach(people, (person: Person) => {
        navRow({ icon: kind === 'narrators' ? $r('app.media.ic_mic') : $r('app.media.ic_person'), name: person.name,
          tap: () => r.go('entity', kind + '/' + person.id, person.name) })
      }, (person: Person) => person.id + person.name)
    }
  }

  build() {
    if (!this.zoom) {
      ReaderSheet({ title: this.book.title }) {
        Cover({ book: this.book, large: true, radius: 18 }).width(Math.min(r.width - 40, r.height * 0.41))
          .aspectRatio(1).onClick(() => { this.zoom = true; })
        this.people(this.book.narrators ?? [], '演播', 'narrators')
        this.people(this.book.authors ?? [], '作者', 'authors')
        this.people(this.book.series ?? [], '系列', 'series')
      }
    } else {
      Stack({ alignContent: Alignment.TopStart }) {
        Stack() {
          Cover({ book: this.book, large: true, radius: 0 }).width(Math.min(r.width, r.height))
            .aspectRatio(1).scale({ x: this.magnify, y: this.magnify })
        }.width('100%').height('100%').backgroundColor('#000000')
          .onClick(() => { this.zoom = false; })
          .gesture(PinchGesture().onActionUpdate((v: GestureEvent) => {
            this.magnify = Math.max(1, Math.min(3, v.scale));
          }).onActionEnd(() => { this.magnify = 1; }))
        Row() {
          action({ icon: $r('app.media.ic_close'), label: '关闭大图', color: '#FFFFFF', tap: () => { this.zoom = false; } })
        }.margin({ left: 8, top: r.top + 6 })
      }.width('100%').height('100%')
    }
  }
}

@Builder
export function bookDialog() {
  if (r.panel === 'book' && r.editingBook) {
    BookMenu({ original: r.editingBook })
  } else if (r.panel === 'art' && r.editingBook) {
    AlbumArt({ book: r.editingBook })
  } else if (r.panel === 'share' && r.editingBook) {
    ShareBook({ book: r.editingBook })
  }
}

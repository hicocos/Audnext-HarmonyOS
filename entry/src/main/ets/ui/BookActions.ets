import { Completion as CompletionState } from '../core/Sync';
import { pasteboard } from '@kit.BasicServicesKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { Book, Person, statusText } from '../core/Models';
import { clock } from '../core/Timeline';
import { safeId } from '../core/Site';
import { bookAddress } from '../core/Sharing';
import { localHttp } from '../core/Lan';
import { r } from '../model/Reader';
import { active, albumPaneWidth, navRow, section, switchRow } from './Common';
import { Cover } from './Cover';
import { ConfirmSheet, ReaderSheet } from './Drawer';
import { action, caption, Glass, glyph, pill } from './Theme';

@ComponentV2
struct ShareBook {
  @Param @Require book: Book;
  @Local include: boolean = false;
  @Local at: number = 0;

  aboutToAppear(): void {
    const live = r.audio.book?.item_id === this.book.item_id &&
      r.audio.book?.media_version_id === this.book.media_version_id;
    this.at = Math.floor(live ? r.audio.position : r.sharePosition ?? r.books?.position(this.book) ?? 0);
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
struct AlbumMenu {
  @Param @Require book: Book;
  @Local confirm?: CompletionState;
  @Local busy: boolean = false;

  @Computed
  get completion(): CompletionState | undefined {
    return r.books?.completions.get(this.book.item_id);
  }

  private async submit(): Promise<void> {
    const choice = this.confirm;
    const client = r.client;
    if (this.busy || !choice || !client) return;
    this.busy = true;
    try {
      await r.complete(this.book, !choice.completed, choice.revision);
      if (client !== r.client) return;
      r.message(choice.completed ? '已取消听完标记' : '已标记为听完');
      if (r.panel === 'albumMenu' && r.editingBook?.item_id === this.book.item_id) r.panel = '';
    } finally {
      this.busy = false;
      this.confirm = undefined;
    }
  }

  @Builder
  entry(icon: Resource, name: string, tap: () => void) {
    Row({ space: 13 }) {
      glyph({ icon: icon, color: r.p.ink, size: 21 })
      Text(name).fontColor(r.p.ink).fontSize(16).layoutWeight(1)
    }.width('100%').constraintSize({ minHeight: 49 }).padding({ left: 16, right: 12 })
      .accessibilityGroup(true).onClick(tap)
  }

  build() {
    if (this.confirm) {
      ConfirmSheet({ title: this.confirm.completed ? '取消听完' : '标为听完', danger: false, label: '确定', busy: this.busy,
        description: '更新《' + this.book.title + '》的完成状态，仍会保留收听历史。',
        dismiss: () => { if (!this.busy) r.panel = ''; }, confirm: () => r.run(() => this.submit()) })
    } else {
      Stack({ alignContent: Alignment.TopEnd }) {
        Row().width('100%').height('100%').backgroundColor('#16051517').onClick(() => { r.panel = ''; })
        Column() {
          this.entry($r('app.media.ic_share'), '分享书籍', () => { r.panel = 'share'; })
          if (this.completion && r.connected) {
            this.entry(this.completion.completed ? $r('app.media.ic_check_circle') : $r('app.media.ic_radio_button_unchecked'),
              this.completion.completed ? '取消听完' : '标为听完', () => { this.confirm = this.completion; })
          }
          this.entry($r('app.media.ic_history'), '收听明细', () => r.go('activity', this.book.item_id, this.book.title))
          this.entry($r('app.media.ic_feedback'), '反馈问题', () => r.go('feedback', this.book.item_id, this.book.title))
        }.width(Math.min(232, r.width - 32)).padding({ top: 7, bottom: 7 }).margin({ top: r.top + 57, right: 14 + r.width - albumPaneWidth(this.book) })
          .attributeModifier(new Glass(r.p, 18, r.p.surface))
          .transition(TransitionEffect.OPACITY.animation({ duration: r.p.move ? 140 : 0 }))
      }.width('100%').height('100%')
    }
  }
}

@ComponentV2
struct AlbumArt {
  @Param @Require book: Book;
  @Local zoom: boolean = false;
  @Local magnify: number = 1;
  @Local dx: number = 0;
  @Local dy: number = 0;
  private originalScale = 1;
  private startX = 0;
  private startY = 0;
  private back = (): boolean => {
    if (!this.zoom) return false;
    this.closeZoom();
    return true;
  };

  aboutToDisappear(): void {
    if (r.sheetBack === this.back) r.sheetBack = undefined;
  }

  private openZoom(): void {
    this.dx = 0;
    this.dy = 0;
    this.magnify = 1;
    this.zoom = true;
    r.sheetBack = this.back;
  }

  private closeZoom(): void {
    this.zoom = false;
    if (r.sheetBack === this.back) r.sheetBack = undefined;
  }

  private placeCover(value: number, x: number, y: number): void {
    this.magnify = Math.max(1, Math.min(4, value));
    const side = Math.min(r.width, r.height) * this.magnify;
    const limitX = Math.max(0, (side - r.width) / 2);
    const limitY = Math.max(0, (side - r.height) / 2);
    this.dx = Math.max(-limitX, Math.min(x, limitX));
    this.dy = Math.max(-limitY, Math.min(y, limitY));
  }

  private remember(): void {
    this.startX = this.dx;
    this.startY = this.dy;
    this.originalScale = this.magnify;
  }

  private center(e: GestureEvent): void {
    const scale = this.magnify > 1 ? 1 : 2.5;
    const tap = e.fingerList[0];
    const x = tap ? (r.width / 2 - tap.localX) * scale : 0;
    const y = tap ? (r.height / 2 - tap.localY) * scale : 0;
    this.getUIContext().animateTo({ duration: r.p.move ? 230 : 0, curve: Curve.EaseOut },
      () => this.placeCover(scale, x, y));
  }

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
      ReaderSheet({ title: '专辑信息' }) {
        Cover({ book: this.book, large: true, radius: 18, contain: true })
          .width(Math.min(r.width - 40, this.book.cover?.url ? 360 : 240))
          .height(Math.min(r.width - 40, r.height * 0.41, this.book.cover?.url ? 320 : 240))
          .accessibilityText('查看完整封面').onClick(() => this.openZoom())
        Text(this.book.title).fontWeight(700).fontSize(20).fontColor(r.p.ink).lineHeight(28)
          .textAlign(TextAlign.Center).padding({ top: 16, bottom: 10 }).copyOption(CopyOptions.InApp)
        this.people(this.book.narrators ?? [], '演播', 'narrators')
        this.people(this.book.authors ?? [], '作者', 'authors')
        this.people(this.book.series ?? [], '系列', 'series')
      }
    } else {
      Stack({ alignContent: Alignment.TopStart }) {
        Stack() {
          Cover({ book: this.book, large: true, radius: 0, contain: true }).width(Math.min(r.width, r.height))
            .aspectRatio(1).scale({ x: this.magnify, y: this.magnify }).translate({ x: this.dx, y: this.dy })
        }.width('100%').height('100%').backgroundColor('#000000').clip(true)
          .gesture(GestureGroup(GestureMode.Exclusive,
            GestureGroup(GestureMode.Parallel,
              PinchGesture().onActionStart(() => this.remember()).onActionUpdate((e: GestureEvent) => {
                this.placeCover(this.originalScale * e.scale, this.startX * e.scale, this.startY * e.scale);
              }),
              PanGesture({ fingers: 1 }).onActionStart(() => this.remember()).onActionUpdate((e: GestureEvent) => {
                this.placeCover(this.magnify, this.startX + e.offsetX, this.startY + e.offsetY);
              })),
            TapGesture({ count: 2 }).onAction((e: GestureEvent) => this.center(e)),
            TapGesture().onAction(() => this.closeZoom())
          ))
        Row() {
          action({ icon: $r('app.media.ic_close'), label: '关闭大图', color: '#FFFFFF', tap: () => this.closeZoom() })
        }.margin({ left: 8, top: r.top + 6 })
      }.width('100%').height('100%')
    }
  }
}

@Builder
export function bookDialog() {
  if (r.panel === 'albumMenu' && r.editingBook) {
    AlbumMenu({ book: r.editingBook })
  } else if (r.panel === 'book' && r.editingBook) {
    BookMenu({ original: r.editingBook })
  } else if (r.panel === 'art' && r.editingBook) {
    AlbumArt({ book: r.editingBook })
  } else if (r.panel === 'share' && r.editingBook) {
    ShareBook({ book: r.editingBook })
  }
}

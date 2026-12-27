import { Download, humanBytes, validCopy } from '../core/Downloads';
import { Book, people } from '../core/Models';
import { stamp } from '../core/History';
import { r } from '../model/Reader';
import { action, caption, Glass, glyph, pill } from './Theme';
import { backTitle, hint, link, navRow, progressLine, reach, Segments } from './Common';
import { Cover } from './Cover';
import { ConfirmSheet, option, ReaderSheet } from './Drawer';

function progress(row: Download, now: number): string {
  if (row.status === 'queued') return r.waiting || '等待下载';
  if (row.status === 'paused') return '已暂停';
  if (row.status === 'denied') return '下载资格需要重新验证';
  if (row.status === 'running') return row.message || '正在下载 · ' + row.done + '/' + row.count + ' 轨';
  if (row.status === 'removing') return '正在清理文件';
  if (row.status === 'failed') return row.message || '下载失败';
  if (row.checked > now + 300000) return '本机时间早于上次复核，请检查日期与时间';
  if (!validCopy(row, now)) return '许可已过期，请联网更新';
  return (row.expires < now + 3 * 86400000 ? '即将到期 · ' : '可离线播放至 ') + stamp(row.expires).slice(0, 10);
}

function incomplete(row: Download): boolean {
  return row.status === 'queued' || row.status === 'running';
}

function expired(row: Download, now: number): boolean {
  return row.status === 'ready' && row.expires <= now;
}

function waiting(row: Download, now: number): boolean {
  return row.status === 'failed' || row.status === 'denied' || row.status === 'ready' && !validCopy(row, now);
}

@ComponentV2
struct TaskCard {
  @Param @Require row: Download;
  @Param @Require now: number;
  @Local busy: boolean = false;

  private async retry(): Promise<void> {
    const manager = r.downloads;
    if (!manager || this.busy) return;
    const id = this.row.item.item_id;
    this.busy = true;
    try {
      if (this.row.status === 'ready' || (this.row.status === 'denied' && this.row.count && this.row.done === this.row.count)) {
        await manager.review(id);
        if (r.downloads === manager) r.message('已更新离线许可');
      } else {
        manager.resume(id);
      }
    } finally { this.busy = false; }
  }

  private secondary(): string {
    const row = this.row;
    const bytes = humanBytes(row.bytes);
    if (row.status !== 'ready') return row.total ? bytes + ' / ' + humanBytes(row.total) : bytes;
    const pending = r.books?.history.find(v => v.book.item_id === row.item.item_id)?.pending;
    const branch = row.branch && r.journal?.branch(row.branch);
    return bytes + ' · ' + (!branch || Date.parse(branch.session.sync_deadline_at) <= this.now ?
      '仅本机' : pending ? '待同步' : '无需补传');
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Cover({ book: this.row.item }).width(57).height(57)
        Column({ space: 5 }) {
          Text(this.row.item.title).fontSize(16).fontWeight(600).fontColor(r.p.ink)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          caption({ text: progress(this.row, this.now), color: waiting(this.row, this.now) ? r.p.orange : r.p.muted, size: 13 })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          .onClick(() => r.go('detail', this.row.item.item_id))
        action({ icon: $r('app.media.ic_delete'), label: '移除' + this.row.item.title, color: r.p.muted,
          tap: () => r.bookPanel(this.row.item, 'removeCopy'), size: 21 })
      }.width('100%')
      if (this.row.total && this.row.status !== 'ready') {
        progressLine({ at: this.row.bytes, total: this.row.total, p: r.p })
      }
      Row() {
        Text(this.secondary()).fontColor(r.p.muted).fontSize(13).layoutWeight(1).maxLines(2)
        if (validCopy(this.row, this.now)) {
          Button('离线播放').fontSize(14).fontColor(r.p.primary).backgroundColor(r.p.selected).height(43)
            .onClick(() => r.listenLocal(this.row.item.item_id))
        }
        if (incomplete(this.row)) {
          link({ label: '暂停', tap: () => r.downloads?.pause(this.row.item.item_id) })
        } else if (this.row.status !== 'removing') {
          link({ label: this.busy ? '验证中' : this.row.status === 'paused' ? '继续下载' :
            this.row.status === 'failed' ? '重试' : '重新验证', tap: () => r.run(() => this.retry()) })
        }
      }.width('100%')
    }.width('100%').padding({ left: 14, right: 8, top: 14, bottom: 9 }).borderRadius(19).backgroundColor(r.p.card)
  }
}

@ComponentV2
export struct DownloadCenter {
  @Param embedded: boolean = false;
  @Local now: number = Date.now();
  @Local filter: number = 0;
  @Local query: string = '';
  @Local available: string = '';
  private timer = -1;

  aboutToAppear(): void {
    this.space();
    this.timer = setInterval(() => { this.now = Date.now(); this.space(); }, 30000);
  }

  aboutToDisappear(): void { clearInterval(this.timer); }

  private space(): void {
    r.downloads?.space().then((n: number) => { this.available = humanBytes(n); }).catch(() => {});
  }

  @Computed
  get shown(): Download[] {
    const q = this.query.trim().toLowerCase();
    const chosen = r.copies.filter((row: Download) => {
      const book = row.item;
      if (q && ![book.title, people(book), people(book, true)].join(' ').toLowerCase().includes(q)) return false;
      if (this.filter === 1) return validCopy(row, this.now);
      if (this.filter === 2) return incomplete(row) || row.status === 'paused';
      if (this.filter === 3) return waiting(row, this.now);
      if (this.filter === 4) return validCopy(row, this.now) && row.expires < this.now + 3 * 86400000;
      return true;
    });
    if (r.prefs.downloadSort === 1) chosen.sort((a: Download, b: Download) => b.bytes - a.bytes);
    if (r.prefs.downloadSort === 2) chosen.sort((a: Download, b: Download) => (a.expires || Infinity) - (b.expires || Infinity));
    if (r.prefs.downloadSort === 3) chosen.sort((a: Download, b: Download) => a.item.title.localeCompare(b.item.title));
    return chosen;
  }

  @Computed
  get used(): string {
    return humanBytes(r.copies.reduce((total: number, row: Download) => total + row.bytes, 0));
  }

  @Builder
  status() {
    Column({ space: 8 }) {
      Row() {
        Text(r.copies.filter((v: Download) => validCopy(v, this.now)).length + ' 本可离线收听')
          .fontSize(20).fontWeight(700).fontColor(r.p.word).layoutWeight(1)
        Text(this.used).fontSize(16).fontWeight(600).fontColor(r.p.word)
      }.width('100%')
      caption({ text: (r.prefs.wifiOnly ? '仅在 Wi-Fi 下下载' : '允许使用移动流量下载') +
        (this.available ? ' · 可用 ' + this.available : ''), color: r.p.word })
      if (!r.connected) {
        caption({ text: '网络已断开，联网后会补传收听记录。', color: r.p.word })
      }
    }.width('100%').padding(18).alignItems(HorizontalAlign.Start).attributeModifier(new Glass(r.p, 21, r.p.selected))
  }

  build() {
    Column() {
      if (!this.embedded) {
        Row() {
          backTitle({ title: r.mayDownload ? '离线下载' : '本机副本' })
          action({ icon: $r('app.media.ic_settings'), label: '下载设置', color: r.p.ink, tap: () => r.go('settings', 'network') })
        }.width('100%').padding({ left: 6, right: 6 })
      }
      List({ space: 10 }) {
        ListItem() { this.status() }
        if (r.copies.length) {
          ListItem() {
            Row() {
              if (r.copies.some((v: Download) => incomplete(v))) {
                link({ label: '全部暂停', tap: () => {
                  for (const row of r.copies) if (incomplete(row)) r.downloads?.pause(row.item.item_id);
                } })
              }
              if (r.copies.some((v: Download) => v.status === 'paused')) {
                link({ label: '全部继续', tap: () => {
                  for (const row of r.copies) if (row.status === 'paused') r.downloads?.resume(row.item.item_id);
                } })
              }
              if (r.copies.some((v: Download) => expired(v, this.now))) {
                link({ label: '清理过期', tap: () => { r.panel = 'clearExpired'; } })
              }
              Blank()
              action({ icon: $r('app.media.ic_sort'), label: '下载排序', color: r.p.primary, tap: () => { r.panel = 'downloadSort'; } })
            }.width('100%')
          }
          ListItem() {
            Scroll() {
              Row({ space: 6 }) {
                ForEach(['全部', '已下载', '任务', '需处理', '临近到期'], (label: string, i: number) => {
                  Button(label).fontSize(14).height(38).fontColor(i === this.filter ? r.p.onPrimary : r.p.ink)
                    .backgroundColor(i === this.filter ? r.p.primary : r.p.card).padding({ left: 11, right: 11 })
                    .onClick(() => { this.filter = i; })
                }, (label: string) => label)
              }
            }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
          }
          ListItem() {
            Search({ value: this.query, placeholder: '搜索已下载的书名、作者或演播' })
              .height(45).backgroundColor(r.p.card).fontColor(r.p.ink).placeholderColor(r.p.muted)
              .onChange((s: string) => { this.query = s; })
          }
          ForEach(this.shown, (row: Download) => {
            ListItem() { TaskCard({ row: row, now: this.now }) }
          }, (v: Download) => v.item.item_id + '/' + v.status + '/' + v.bytes + '/' + v.updated + '/' + v.checked + '/' + v.message)
          if (!this.shown.length) {
            ListItem() {
              Column() {
                hint({ title: '当前筛选下没有下载', icon: $r('app.media.ic_search_off') })
                link({ label: '查看全部', tap: () => { this.filter = 0; this.query = ''; } })
              }.width('100%')
            }
          }
        } else {
          ListItem() {
            Column() {
              hint({ title: '还没有离线书籍', message: '在有下载权限的书籍详情页，点击「下载」即可保存整书。',
                icon: $r('app.media.ic_offline_pin') })
              pill({ text: '前往找书', icon: $r('app.media.ic_search'), p: r.p, tap: () => r.go('find') })
            }.width('100%')
          }
        }
        ListItem() { Row().height(reach()) }
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        .padding({ left: this.embedded ? 0 : 19, right: this.embedded ? 0 : 19, top: 10 })
    }.width('100%').height('100%')
  }
}

async function clearFiles(list: Download[]): Promise<void> {
  const manager = r.downloads;
  if (!manager) return;
  r.panel = '';
  for (const row of list) {
    if (manager !== r.downloads) return;
    if (r.audio.mode === 'offline' && r.audio.book?.item_id === row.item.item_id) await r.player?.stop();
    await manager.remove(row.item.item_id);
  }
  if (r.downloads === manager) r.message('已移除本机文件');
}

function start(book: Book): void {
  if (!r.allowed(book) || !r.profile || !r.downloads) return;
  r.downloads.enqueue(r.profile.site, book);
  r.panel = '';
  r.message(r.waiting || '已加入下载队列');
}

@Builder
export function downloadDialogs() {
  if (r.panel === 'download' && r.editingBook) {
    ConfirmSheet({ title: '下载整书', label: '开始下载', danger: false,
      description: '《' + r.editingBook.title + '》 · ' + (r.editingBook.timeline?.tracks.length ?? 0) + ' 轨\n' +
        (r.prefs.wifiOnly ? '仅在 Wi-Fi 下下载。' : '允许使用移动流量下载。') + '下载前会检查授权和本机空间。',
      confirm: () => r.run(async () => { start(r.editingBook!); }) })
  } else if (r.panel === 'removeCopy' && r.editingBook) {
    ConfirmSheet({ title: '移除本机文件', label: '移除',
      description: '将移除《' + r.editingBook.title + '》的音频。书库原件、收听进度和待同步事件会保留。',
      confirm: () => {
        const row = r.local(r.editingBook!.item_id);
        if (row) r.run(() => clearFiles([row]));
        else r.panel = '';
      } })
  } else if (r.panel === 'clearExpired') {
    ConfirmSheet({ title: '清理过期副本', label: '清理', description: '删除本机许可已过期的音频文件。保留收听记录和书签。',
      confirm: () => r.run(() => clearFiles(r.copies.filter((d: Download) => expired(d, Date.now())))) })
  } else if (r.panel === 'downloadSort') {
    ReaderSheet({ title: '下载排序' }) {
      ForEach(['最近更新', '占用空间', '许可到期时间', '书名'], (name: string, i: number) => {
        option({ text: name, selected: r.prefs.downloadSort === i, choose: () => {
          r.settings(p => { p.downloadSort = i; });
          r.panel = '';
        } })
      }, (name: string) => name)
    }
  }
}

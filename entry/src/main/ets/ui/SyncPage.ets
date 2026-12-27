import { Book, Point } from '../core/Models';
import { ApiError, explain, safeId } from '../core/Site';
import { allPages } from '../core/Library';
import { Branch, Conflict, PendingFinish, Receipt } from '../core/Sync';
import { Note } from '../core/Notes';
import { BookClock, clock } from '../core/Timeline';
import { readClock, stamp } from '../core/History';
import { Books } from '../model/Books';
import { r, Route } from '../model/Reader';
import { caption, Glass, glyph } from './Theme';
import { failure, header, loading, navRow, reach, section } from './Common';
import { option, ReaderSheet } from './Drawer';

interface RecordSummary {
  title: string;
  branch: Branch;
  receipt?: Receipt;
}

interface Choice {
  conflict: Conflict;
  mine: boolean;
  title: string;
  clock?: BookClock;
}

@ComponentV2
export struct SyncPage {
  @Param @Require data: Books;
  @Param @Require route: Route;
  @Param signal: number = 0;
  @Local conflicts: Choice[] = [];
  @Local waiting: RecordSummary[] = [];
  @Local receipts: RecordSummary[] = [];
  @Local notes: Note[] = [];
  @Local last: number = 0;
  @Local message: string = '';
  @Local issue: string = '';
  @Local busy: boolean = false;
  @Local fetching: boolean = false;
  @Local selected?: Choice;
  @Local target: string = 'current';
  @Local manualTime: string = '';
  @Local saving: boolean = false;
  @Local more: boolean = false;
  private ticket: number = 0;

  @Computed
  get total(): number {
    return r.pending + r.pendingSkips + r.finishes.length + this.notes.length;
  }

  aboutToAppear(): void {
    this.local();
    this.load();
  }

  aboutToDisappear(): void {
    this.ticket++;
  }

  @Monitor('signal')
  changed(): void {
    this.local();
    if (!this.busy && !this.saving && !r.panel && r.routes[r.routes.length - 1]?.key === this.route.key) this.load();
  }

  @Monitor('data.marksSignal')
  local(): void {
    const journal = r.journal;
    if (!journal || r.books !== this.data) return;
    const branches = journal.working();
    const pending: RecordSummary[] = [];
    const receipts: RecordSummary[] = [];
    for (const b of branches) {
      const title = b.title ?? journal.recent(b.session.item_id)?.book.title ?? '收听记录';
      if (b.unsent || b.needsClose || b.frozen || b.conflict) pending.push({ title: title, branch: b });
    }
    for (const receipt of journal.receipts()) {
      const b = journal.branch(receipt.branch_id);
      if (b) receipts.push({ title: b.title ?? '收听记录', branch: b, receipt: receipt });
    }
    this.waiting = pending;
    this.receipts = receipts;
    this.last = r.sync?.lastSuccess ?? 0;
    this.message = r.sync?.message ?? '';
    this.notes = this.data.notes.pending();
  }

  private async load(): Promise<void> {
    const client = r.client;
    if (!client) return;
    const id = ++this.ticket;
    this.issue = '';
    this.fetching = true;
    try {
      const rows = await allPages<Conflict>(client, 'sync/conflicts?state=pending&limit=100');
      const choices: Choice[] = [];
      for (const item of rows) {
        if (id !== this.ticket || client !== r.client) return;
        const mine = this.waiting.some((v: RecordSummary) => v.branch.session.branch_id === item.branch_id);
        const choice: Choice = { conflict: item, mine: mine, title: r.journal?.recent(item.item_id)?.book.title ?? '请选择续听位置' };
        try {
          const book = await client.get<Book>('items/' + safeId(item.item_id));
          if (book.item_id === item.item_id) {
            choice.title = book.title;
            if (book.timeline && book.media_version_id === item.current_media_version_id) choice.clock = new BookClock(book.timeline);
          }
        } catch {}
        choices.push(choice);
      }
      if (id === this.ticket) this.conflicts = choices;
    } catch (e) {
      if (id === this.ticket) this.issue = explain(e as Error);
    } finally {
      if (id === this.ticket) this.fetching = false;
    }
  }

  private async flush(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await Promise.all([r.sync!.flush(), this.data.notes.flush(), r.skips?.flush()]);
    } catch (e) {
      if (r.books === this.data) r.message(explain(e as Error));
    } finally {
      if (r.books === this.data) {
        this.local();
        await this.load();
      }
      this.busy = false;
    }
  }

  private choose(choice: Choice): void {
    this.selected = choice;
    this.target = 'current';
    this.manualTime = clock(choice.conflict.current.position?.book_ms ?? 0);
    r.panel = 'conflict';
  }

  private async decide(): Promise<void> {
    const selected = this.selected;
    const sync = r.sync;
    if (!selected || !sync || this.saving) return;
    const item = selected.conflict;
    const target = this.target;
    let point: Point | undefined;
    if (target === 'position') {
      const at = readClock(this.manualTime);
      if (!selected.clock || at === undefined || at > selected.clock.data.duration_ms) {
        r.message('请填写有效的整书时间');
        return;
      }
      point = selected.clock.point(at);
    }
    this.saving = true;
    try {
      if (target !== 'branch' && r.audio.book?.item_id === item.item_id) await r.player?.stop();
      if (sync !== r.sync) return;
      await sync.resolve(item, target, point);
      if (sync !== r.sync) return;
      if (r.panel === 'conflict') r.panel = '';
      r.message('已更新续听位置');
      this.data.refreshHome();
    } catch (e) {
      if (sync !== r.sync) return;
      if (e instanceof ApiError && [404, 409, 410].includes(e.status) && r.panel === 'conflict') r.panel = '';
      r.message(explain(e as Error));
    } finally {
      if (sync === r.sync) {
        this.local();
        await this.load();
      }
      this.saving = false;
    }
  }

  private summary(value: RecordSummary): string {
    const row = value.branch;
    if (row.frozen) return row.frozen;
    if (row.conflict) return '等待选择续听位置';
    if (row.needsClose) return '等待关闭播放会话';
    return row.unsent + ' 条未确认 · ' + clock(row.last.book_ms);
  }

  private result(value: RecordSummary): string {
    const receipt = value.receipt!;
    const outcome = receipt.outcome === 'applied' ? '已更新进度' : receipt.outcome === 'history_only' ? '已补充历史' :
      value.branch.conflict ? '等待处理冲突' : '冲突已处理';
    return outcome + ' · 已确认至第 ' + receipt.accepted_through_sequence + ' 条记录';
  }

  @Builder
  place(title: string, at: number, time?: BookClock) {
    Row({ space: 6 }) {
      Column({ space: 3 }) {
        Text(title).fontColor(r.p.ink).fontSize(15).fontWeight(500)
        if (time) { caption({ text: time.chapter(at).title, color: r.p.muted, size: 13 }) }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text(clock(at)).fontSize(16).fontColor(r.p.primary).fontWeight(600)
    }.width('100%').padding({ top: 8, bottom: 8 })
  }

  @Builder
  card(choice: Choice) {
    Column() {
      Text(choice.title).fontSize(18).fontWeight(700).fontColor(r.p.ink).margin({ bottom: 7 })
      caption({ text: '选择后会保留两端的收听历史。', color: r.p.muted })
      this.place(choice.mine ? '本机' : '另一台设备', choice.conflict.branch_position.book_ms,
        choice.conflict.branch_position.media_version_id === choice.conflict.current_media_version_id ? choice.clock : undefined)
      this.place('服务器最新进度', choice.conflict.current.position?.book_ms ?? 0, choice.clock)
      if (choice.conflict.current_media_version_id) {
        Button('选择续听位置').width('100%').fontSize(15).fontColor(r.p.primary).backgroundColor(r.p.selected)
          .height(46).margin({ top: 7 }).onClick(() => this.choose(choice))
      } else {
        caption({ text: '当前音频版本暂不可用，媒体就绪后可继续处理。', color: r.p.orange })
      }
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start).backgroundColor(r.p.card).borderRadius(20)
  }

  @Builder
  chooser(value: Choice) {
    ReaderSheet({ title: '从哪里继续听？' }) {
      option({ text: '服务器进度  ' + clock(value.conflict.current.position?.book_ms ?? 0),
        selected: this.target === 'current', choose: () => { this.target = 'current'; } })
      if (value.conflict.branch_position.media_version_id === value.conflict.current_media_version_id) {
        option({ text: (value.mine ? '本机进度  ' : '另一台设备  ') + clock(value.conflict.branch_position.book_ms),
          selected: this.target === 'branch', choose: () => { this.target = 'branch'; } })
      }
      if (value.clock) {
        option({ text: '指定整书时间', selected: this.target === 'position', choose: () => { this.target = 'position'; } })
        if (this.target === 'position') {
          TextInput({ text: this.manualTime, placeholder: '时:分:秒 或 分:秒' }).height(50).fontColor(r.p.ink)
            .placeholderColor(r.p.muted).backgroundColor(r.p.light).onChange((v: string) => { this.manualTime = v; })
          caption({ text: '全书时长 ' + clock(value.clock.data.duration_ms), color: r.p.muted })
        }
      }
      if (this.target !== 'branch' && r.audio.book?.item_id === value.conflict.item_id) {
        caption({ text: '确认后会结束本机正在播放的这本书，下次从所选位置继续。', color: r.p.orange })
      }
      Button(this.saving ? '正在保存' : '确认选择').height(48).width('100%').enabled(!this.saving)
        .fontColor(r.p.onPrimary).backgroundColor(r.p.primary).margin({ top: 14 }).onClick(() => this.decide())
    }
  }

  build() {
    Stack() {
      Column() {
        header({ title: '进度同步' })
        Scroll() {
          Column({ space: 8 }) {
            Column({ space: 8 }) {
              Text(this.total ? this.total + ' 条记录等待同步' : '本机没有待上传事件')
                .fontSize(19).fontWeight(700).fontColor(r.p.ink)
              caption({ text: this.message || '联网后自动同步。', color: this.message ? r.p.orange : r.p.muted })
              if (r.pendingSkips) { caption({ text: '片头片尾设置 · ' + r.pendingSkips + ' 本待同步', color: r.p.muted }) }
              if (this.last) { caption({ text: '上次同步检查 ' + stamp(this.last), color: r.p.muted }) }
              Button(this.busy || r.syncBusy ? '同步中…' : '立即同步').backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
                .height(46).fontSize(15).enabled(!this.busy && !r.syncBusy).onClick(() => this.flush())
            }.width('100%').padding(18).alignItems(HorizontalAlign.Start).attributeModifier(new Glass(r.p, 22, r.p.selected))
            if (this.notes.length) {
              Column() {
                navRow({ icon: $r('app.media.ic_bookmarks'), name: '待同步书签 · ' + this.notes.length,
                  detail: '查看', tap: () => r.go('marks') })
              }.width('100%').backgroundColor(r.p.card).borderRadius(18)
            }
            if (r.finishes.length) {
              section({ title: '自动听完标记' })
              ForEach(r.finishes, (row: PendingFinish) => {
                Column({ space: 7 }) {
                  Text(row.title).fontColor(r.p.ink).fontSize(16).fontWeight(600)
                  caption({ text: row.issue ?? '同步进度后核对站点位置，仍在全书末尾才会标记为已听完。',
                    color: row.issue ? r.p.orange : r.p.muted })
                  Row({ space: 14 }) {
                    Button('查看专辑').fontSize(14).fontColor(r.p.primary).backgroundColor(r.p.light)
                      .onClick(() => r.go('detail', row.item))
                    if (row.issue) {
                      Button('忽略此标记').fontSize(14).fontColor(r.p.muted).backgroundColor(r.p.light)
                        .enabled(!r.syncBusy).onClick(() => r.sync?.discardFinish(row))
                    }
                  }
                }.width('100%').alignItems(HorizontalAlign.Start).padding(15).borderRadius(17).backgroundColor(r.p.card)
              }, (v: PendingFinish) => v.key + (v.issue ?? ''))
            }
            if (this.waiting.length) {
              section({ title: '待处理记录' })
              ForEach(this.waiting, (entry: RecordSummary) => {
                Column({ space: 7 }) {
                  Text(entry.title).fontSize(16).fontWeight(600).fontColor(r.p.ink)
                  caption({ text: this.summary(entry), color: entry.branch.frozen ? r.p.danger : r.p.muted })
                }.width('100%').alignItems(HorizontalAlign.Start).padding(15).borderRadius(17).backgroundColor(r.p.card)
              }, (v: RecordSummary) => v.branch.session.branch_id + this.summary(v))
            }
            section({ title: '进度冲突' })
            if (this.issue) { failure({ message: this.issue, retry: () => this.load() }) }
            else if (this.fetching && !this.conflicts.length) { loading({}) }
            else if (!this.conflicts.length) {
              Row({ space: 7 }) {
                glyph({ icon: $r('app.media.ic_check_circle'), color: r.p.primary, size: 20 })
                caption({ text: '当前没有进度冲突', color: r.p.muted })
              }.width('100%').padding(16).borderRadius(17).backgroundColor(r.p.card)
            }
            ForEach(this.conflicts, (value: Choice) => {
              this.card(value)
            }, (v: Choice) => v.conflict.conflict_id + '/' + v.conflict.current.revision + '/' + v.conflict.current_media_version_id)
            if (this.receipts.length) {
              section({ title: '已确认的回执', label: this.more ? '收起' : '查看详情', more: () => { this.more = !this.more; } })
              ForEach(this.receipts.slice(0, this.more ? 20 : 2), (v: RecordSummary) => {
                Column({ space: 6 }) {
                  Text(v.title).fontSize(15).fontWeight(600).fontColor(r.p.ink)
                  caption({ text: this.result(v), color: r.p.muted, size: 13 })
                  if (this.more) {
                    caption({ text: '批次 ' + v.receipt!.batch_id, color: r.p.muted, size: 12 })
                    caption({ text: '请求摘要已核对 · 站点已持久保存', color: r.p.primary, size: 13 })
                  }
                }.width('100%').padding(14).backgroundColor(r.p.card).borderRadius(17).alignItems(HorizontalAlign.Start)
              }, (v: RecordSummary) => v.receipt!.batch_id + '/' + this.result(v))
            }
          }.width('100%').padding({ left: 19, right: 19, top: 5, bottom: reach() })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      }.width('100%').height('100%')
      if (r.panel === 'conflict' && this.selected && this.route.key === r.routes[r.routes.length - 1]?.key) {
        this.chooser(this.selected)
      }
    }.width('100%').height('100%')
  }
}

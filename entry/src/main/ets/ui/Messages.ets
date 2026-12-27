import { TabBody } from './TabBody';
import { Content, noticeContent, inboxPath, noticeTitle } from '../core/Account';
import { Notice } from '../core/Library';
import { ApiError, explain, safeId } from '../core/Site';
import { stamp } from '../core/History';
import { Books } from '../model/Books';
import { r, Route } from '../model/Reader';
import { action, caption, glyph } from './Theme';
import { backTitle, failure, hint, link, loading, reach } from './Common';
import { ConfirmSheet, ReaderSheet } from './Drawer';

@ComponentV2
export struct MessagesPage {
  @Param @Require data: Books;
  @Param @Require route: Route;
  @Param generation: number = 0;
  @Local rows: Notice[] = [];
  @Local next: string = '';
  @Local busy: boolean = false;
  @Local issue: string = '';
  @Local unseen: boolean = false;
  @Local selection?: Notice;
  @Local content?: Content;
  @Local opening: boolean = false;
  @Local problem: string = '';
  @Local actionBusy: boolean = false;
  @Local tab: number = 0;
  @Local updating: boolean = false;
  @Local announcementError: string = '';
  private fetchId = 0;
  private ticket: number = 0;
  private requestId = 0;

  aboutToAppear(): void {
    if (this.data.inbox.unread === 0 && this.isNew) this.switchTo(1);
    else if (!r.localPaused) this.load();
  }

  aboutToDisappear(): void {
    this.requestId++;
    this.ticket++;
    this.fetchId++;
  }

  @Computed
  get paused(): boolean { return r.localPaused; }

  @Computed
  get isNew(): boolean {
    return !!this.data.announcement && this.data.announcement !== this.data.read;
  }

  @Monitor('generation', 'paused')
  refresh(): void {
    if (r.localPaused || r.routes[r.routes.length - 1]?.key !== this.route.key || r.books !== this.data) return;
    if (this.tab === 0) {
      this.load();
      if (r.panel === 'notice' && this.selection) this.open(this.selection);
    } else this.refreshAnnouncement();
  }

  private read(): void {
    if (this.isNew && this.tab === 1 && r.visible && !r.localPaused && r.books === this.data &&
      r.routes[r.routes.length - 1]?.key === this.route.key) this.data.markAnnouncement();
  }

  private async refreshAnnouncement(): Promise<void> {
    if (this.updating || r.localPaused) return;
    const id = ++this.fetchId;
    this.updating = true;
    this.announcementError = '';
    try {
      await r.refreshIdentity();
      if (id === this.fetchId) this.read();
    } catch (e) {
      if (id === this.fetchId) this.announcementError = explain(e as Error);
    } finally {
      if (id === this.fetchId) this.updating = false;
    }
  }

  private switchTo(tab: number): void {
    this.tab = tab;
    if (r.localPaused) return;
    if (tab === 1) {
      this.read();
      this.refreshAnnouncement();
    } else this.load();
  }

  private async load(more: boolean = false): Promise<void> {
    const id = ++this.ticket;
    this.busy = true;
    this.issue = '';
    try {
      const path = inboxPath(!!r.profile?.site.site_messages, this.unseen, more ? this.next : undefined);
      const page = await r.client!.get<Notice[]>(path);
      if (id !== this.ticket) return;
      if (!Array.isArray(page)) throw new Error('消息列表格式不匹配');
      const old = more ? this.rows : [];
      const keys = new Set(old.map((v: Notice) => v.notification_id));
      const joined = old.slice();
      for (const row of page) {
        if (keys.has(row.notification_id)) continue;
        joined.push(row);
        keys.add(row.notification_id);
      }
      this.rows = joined;
      this.next = page.length === 50 && (!more || this.next !== page[49].notification_id) ? page[49].notification_id : '';
      this.data.notifications();
    } catch (e) {
      if (id === this.ticket) this.issue = explain(e as Error);
    } finally { if (id === this.ticket) this.busy = false; }
  }

  private async open(notice: Notice): Promise<void> {
    const client = r.client!;
    const id = ++this.requestId;
    this.selection = notice;
    this.content = undefined;
    this.opening = true;
    this.problem = '';
    r.panel = 'notice';
    try {
      const value = await noticeContent(client, notice);
      if (id !== this.requestId || client !== r.client || r.panel !== 'notice') return;
      if (!notice.read_at) {
        try {
          await client.json<Object>('PUT', 'me/notifications/' + safeId(notice.notification_id) + '/read');
          if (id !== this.requestId || client !== r.client) return;
          this.load();
        } catch (e) {
          if (e instanceof ApiError && [401, 403, 404].includes(e.status)) throw e as Error;
          if (client === r.client) r.message('已打开消息，未能同步已读状态');
        }
      }
      if (id === this.requestId) this.content = value;
    } catch (e) {
      if (id !== this.requestId || client !== r.client) return;
      if (e instanceof ApiError && [404, 410].includes(e.status)) {
        if (r.panel === 'notice') r.panel = '';
        this.content = undefined;
        this.selection = undefined;
        this.rows = this.rows.filter((row: Notice) => row.notification_id !== notice.notification_id);
        r.message('消息已撤回或删除');
        this.load();
      } else this.problem = explain(e as Error);
    } finally { if (id === this.requestId) this.opening = false; }
  }

  private async mark(remove: boolean): Promise<void> {
    const current = remove ? this.selection : this.rows[0];
    if (!current || this.actionBusy) return;
    const client = r.client!;
    this.actionBusy = true;
    try {
      const path = 'me/notifications/' + safeId(current.notification_id) + (remove ? '' :
        '/read-through' + (r.profile?.site.site_messages ? '?include_messages=true' : ''));
      try {
        await client.json<Object>(remove ? 'DELETE' : 'PUT', path);
      } catch (e) {
        if (!remove || !(e instanceof ApiError) || ![404, 410].includes(e.status)) throw e as Error;
      }
      if (client !== r.client) return;
      if (r.panel === 'removeNotice') r.panel = '';
      r.message(remove ? '已删除这条消息' : '已标记为已读');
      await this.load();
    } finally { this.actionBusy = false; }
  }

  @Builder
  inbox() {
    Row() {
      Button('只看未读').height(36).fontSize(14).fontColor(this.unseen ? r.p.primary : r.p.muted)
        .backgroundColor(this.unseen ? r.p.selected : r.p.card).onClick(() => {
          this.unseen = !this.unseen;
          this.rows = [];
          this.load();
        })
      Blank()
      if (this.rows.some((n: Notice) => !n.read_at)) {
        link({ label: '全部已读', tap: () => r.run(() => this.mark(false)) })
      }
    }.width('100%').height(60)
    List({ space: 8 }) {
      ForEach(this.rows, (n: Notice) => {
        ListItem() {
          Row({ space: 12 }) {
            glyph({ icon: n.read_at ? $r('app.media.ic_drafts') : $r('app.media.ic_mark_email_unread'),
              color: n.read_at ? r.p.muted : r.p.primary, size: 23 })
            Column({ space: 5 }) {
              Text(noticeTitle(n)).fontWeight(n.read_at ? 500 : 600).fontColor(r.p.ink).fontSize(16).maxLines(2)
              caption({ text: (n.kind === 'message' ? '站点管理员 · ' : '') + stamp(n.created_at), color: r.p.muted, size: 13 })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (!n.read_at) { caption({ text: '未读', color: r.p.primary, size: 13 }) }
          }.width('100%').padding(13).borderRadius(16).backgroundColor(r.p.card)
            .accessibilityGroup(true).onClick(() => this.open(n))
        }
      }, (n: Notice) => n.notification_id + '/' + n.read_at + '/' + n.status)
      if (this.busy) { ListItem() { loading({}) } }
      else if (this.issue) { ListItem() { failure({ message: this.issue, retry: () => this.load() }) } }
      else if (!this.rows.length) {
        ListItem() {
          hint({ title: this.unseen ? '没有未读消息' : '暂无消息', icon: $r('app.media.ic_drafts'),
            message: r.profile?.site.site_messages ? '站内消息和反馈回复会显示在这里。' : '管理员回复反馈后会在这里提醒你。' })
        }
      } else if (this.next) { ListItem() { link({ label: '加载更多', tap: () => this.load(true) }) } }
      ListItem() { Row().height(reach()) }
    }.width('100%').layoutWeight(1)
  }

  @Builder
  detail() {
    ReaderSheet({ title: this.selection?.kind === 'message' ? '站内消息' : '反馈详情' }) {
      if (this.opening) { loading({}) }
      else if (this.problem) { failure({ message: this.problem, retry: () => this.open(this.selection!) }) }
      else if (this.content) {
        Column({ space: 10 }) {
          if (this.content.title) {
            Text(this.content.title).fontSize(18).fontWeight(700).fontColor(r.p.ink)
          }
          caption({ text: (this.selection?.kind === 'message' ? '站点管理员 · ' : '') + stamp(this.content.created), color: r.p.muted })
          Text(this.content.body).fontColor(r.p.ink).fontSize(16).lineHeight(24).copyOption(CopyOptions.InApp)
          if (this.content.reply) {
            Column({ space: 6 }) {
              Text('管理员回复').fontSize(16).fontColor(r.p.word).fontWeight(600)
              Text(this.content.reply).fontSize(15).lineHeight(23).fontColor(r.p.ink)
            }.width('100%').padding(15).backgroundColor(r.p.selected).alignItems(HorizontalAlign.Start).borderRadius(18)
          }
          link({ label: '删除这条消息', color: r.p.danger, tap: () => { r.panel = 'removeNotice'; } })
        }.width('100%').alignItems(HorizontalAlign.Start).padding(4)
      }
    }
  }

  @Builder
  announcement() {
    Scroll() {
      Column({ space: 11 }) {
        if (this.data.announcement) {
          Column({ space: 12 }) {
            Row({ space: 8 }) {
              glyph({ icon: $r('app.media.ic_campaign'), color: r.p.primary, size: 21 })
              Text(r.profile?.site.name ?? '站点公告').fontSize(17).fontWeight(600).fontColor(r.p.ink)
            }
            Text(this.data.announcement).fontSize(16).lineHeight(25).fontColor(r.p.ink)
              .width('100%').copyOption(CopyOptions.InApp)
          }.width('100%').padding(17).backgroundColor(r.p.card).borderRadius(21).alignItems(HorizontalAlign.Start)
          if (this.announcementError) {
            link({ label: '刷新失败，显示上次读取的公告', color: r.p.orange, tap: () => this.refreshAnnouncement() })
          }
        } else if (this.updating) {
          loading({ label: '正在读取站点公告' })
        } else if (this.announcementError) {
          failure({ message: '公告加载失败，' + this.announcementError, retry: () => this.refreshAnnouncement() })
        } else {
          hint({ title: '暂无站点公告', icon: $r('app.media.ic_campaign') })
        }
      }.width('100%').padding({ top: 16, bottom: reach() })
    }.width('100%').layoutWeight(1).align(Alignment.Top)
  }

  build() {
    Stack() {
      Column() {
        Row() {
          backTitle({ title: '消息中心' })
          action({ icon: $r('app.media.ic_refresh'), label: '刷新', color: r.p.ink, tap: () => this.refresh() })
        }.width('100%').padding({ left: 6, right: 6 })
        Row() {
          ForEach(['站内消息', '站点公告'], (label: string, i: number) => {
            Column() {
              Row({ space: 4 }) {
                Text(label).fontSize(15).fontColor(this.tab === i ? r.p.primary : r.p.muted).fontWeight(this.tab === i ? 600 : 500)
                if (i === 1 && this.isNew) { Circle().width(7).height(7).fill('#BF4333') }
              }.height(44)
              Row().width(61).height(3).backgroundColor(this.tab === i ? r.p.primary : Color.Transparent).borderRadius(3)
            }.layoutWeight(1).onClick(() => this.switchTo(i))
          }, (label: string) => label)
        }.width('100%').border({ width: { bottom: 0.6 }, color: r.p.hairline })
        Column() {
          if (this.paused) {
            hint({ title: '局域网 HTTP 已暂停', icon: $r('app.media.ic_shield') })
            link({ label: '确认连接', tap: () => { if (r.profile) r.askLocal(r.profile.origin); } })
          } else {
            TabBody({ index: this.tab, count: 2, choose: (i: number) => this.switchTo(i) }) {
              if (this.tab === 0) { this.inbox() }
              else { this.announcement() }
            }
          }
        }.width('100%').layoutWeight(1).padding({ left: 19, right: 19 })
      }.width('100%').height('100%')
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'notice' && this.selection) { this.detail() }
        else if (r.panel === 'removeNotice') {
          ConfirmSheet({ title: '删除这条消息？', label: '删除', description: this.selection?.kind === 'message' ?
              '从收件箱删除后无法恢复。' : '从收件箱删除后无法恢复。反馈和回复将保留。',
            busy: this.actionBusy, confirm: () => r.run(() => this.mark(true)), dismiss: () => { r.panel = 'notice'; } })
        }
      }
    }.width('100%').height('100%')
  }
}

import { Book } from '../core/Models';
import { Feedback } from '../core/Library';
import { categories, categoryLabels, feedbackBody } from '../core/Account';
import { stamp } from '../core/History';
import { explain, safeId } from '../core/Site';
import { r, Route } from '../model/Reader';
import { action, caption } from './Theme';
import { failure, header, hint, link, loading, reach, section, Segments, switchRow } from './Common';
import { ConfirmSheet } from './Drawer';

function stateText(item: Feedback): string {
  const label = categoryLabels[categories.indexOf(item.category ?? '')] ?? categoryLabels[0];
  return stamp(item.created_at).slice(0, 10) + ' · ' + label + ' · ' +
    (item.status === 'resolved' ? '已处理' : item.status === 'working' ? '处理中' : '待处理');
}

@ComponentV2
export struct FeedbackPage {
  @Param @Require route: Route;
  @Local rows: Feedback[] = [];
  @Local busy: boolean = false;
  @Local sending: boolean = false;
  @Local draft: string = '';
  @Local category: number = 0;
  @Local item?: Book;
  @Local attach: boolean = false;
  @Local issue: string = '';
  @Local next: string = '';
  @Local selected?: Feedback;
  @Local fetching: boolean = false;

  aboutToAppear(): void {
    if (this.route.arg) {
      this.category = 1;
      this.attach = true;
      if (r.audio.book?.item_id === this.route.arg) this.item = r.audio.book;
      else {
        this.fetching = true;
        r.client!.get<Book>('items/' + safeId(this.route.arg)).then((value: Book) => {
          if (value.item_id === this.route.arg) this.item = value;
        }).catch(() => {}).finally(() => { this.fetching = false; });
      }
    }
    this.load();
  }

  private async load(more: boolean = false): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.issue = '';
    try {
      const page = await r.client!.get<Feedback[]>('me/feedback?recent=true' + (more ? '&after=' + safeId(this.next) : ''));
      if (!Array.isArray(page)) throw new Error('反馈列表格式不匹配');
      const old = more ? this.rows : [];
      const ids = new Set(old.map((item: Feedback) => item.feedback_id));
      this.rows = old.concat(page.filter((v: Feedback) => !ids.has(v.feedback_id)));
      this.next = page.length === 50 && (!more || this.next !== page[49].feedback_id) ? page[49].feedback_id : '';
    } catch (e) { this.issue = explain(e as Error); }
    finally { this.busy = false; }
  }

  private async send(remove: boolean = false): Promise<void> {
    const client = r.client;
    if (this.sending || !client) return;
    this.sending = true;
    try {
      if (remove) {
        if (!this.selected?.revision) return;
        await client.json<Object>('DELETE', 'me/feedback/' + safeId(this.selected.feedback_id) +
          '?revision=' + this.selected.revision);
        if (r.client === client && r.panel === 'hideFeedback') r.panel = '';
      } else {
        const body = feedbackBody(this.draft, this.category, this.attach ? this.item : undefined);
        await client.json<Feedback>('POST', 'me/feedback', body);
        this.draft = '';
      }
      if (r.client !== client) return;
      r.message(remove ? '已从我的反馈移除' : '反馈已提交');
      await this.load();
      r.books?.notifications();
    } finally { this.sending = false; }
  }

  build() {
    Stack() {
      Column() {
        header({ title: '意见反馈' })
        List({ space: 5 }) {
          ListItem() {
            Column({ space: 11 }) {
              caption({ text: '请勿填写密码或验证码。', color: r.p.muted })
              Segments({ labels: categoryLabels, index: this.category, choose: (i: number) => { this.category = i; } })
              if (this.item) {
                switchRow({ title: this.item.media_version_id ? '附书目编号及音频版本' : '附书目编号',
                  note: this.item.title, checked: this.attach, toggle: (v: boolean) => { this.attach = v; } })
              } else if (this.route.arg && !this.fetching) {
                caption({ text: '暂时无法读取书籍，可直接提交文字反馈。', color: r.p.muted })
              }
              TextArea({ text: this.draft, placeholder: '描述问题或建议' }).height(138).maxLength(2000)
                .enabled(!this.sending).fontSize(16).fontColor(r.p.ink).placeholderColor(r.p.muted)
                .caretColor(r.p.primary).backgroundColor(r.p.card).borderRadius(19)
                .onChange((v: string) => { this.draft = v; })
              Text(this.draft.length + ' / 2000').fontColor(r.p.muted).fontSize(13).width('100%').textAlign(TextAlign.End)
              Button(this.sending ? '正在提交…' : '提交反馈').height(48).width('100%')
                .backgroundColor(r.p.primary).fontColor(r.p.onPrimary).enabled(!this.sending && !this.fetching && !!this.draft.trim())
                .onClick(() => r.run(() => this.send()))
              section({ title: '最近反馈', label: '刷新', more: () => this.load() })
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
          ForEach(this.rows, (v: Feedback) => {
            ListItem() {
              Column({ space: 6 }) {
                Row() {
                  caption({ text: stateText(v), color: r.p.muted, size: 13 })
                  Blank()
                  if (v.revision) {
                    action({ icon: $r('app.media.ic_delete'), label: '从我的反馈移除', color: r.p.muted, size: 20,
                      tap: () => { this.selected = v; r.panel = 'hideFeedback'; } })
                  }
                }.width('100%')
                Text(v.message).fontSize(16).lineHeight(23).fontColor(r.p.ink).copyOption(CopyOptions.InApp)
                if (v.reply) {
                  Text('管理员回复　' + v.reply).fontSize(14).lineHeight(21).fontColor(r.p.primary)
                }
                if (v.item_id) { link({ label: '查看相关书目', tap: () => r.go('detail', v.item_id!) }) }
                Divider().color(r.p.hairline).margin({ top: 10 })
              }.width('100%').alignItems(HorizontalAlign.Start)
            }
          }, (v: Feedback) => v.feedback_id + '/' + v.revision + '/' + v.status)
          if (this.busy) { ListItem() { loading({}) } }
          else if (this.issue) { ListItem() { failure({ message: this.issue, retry: () => this.load() }) } }
          else if (!this.rows.length) { ListItem() { hint({ title: '暂无反馈', icon: $r('app.media.ic_feedback') }) } }
          else if (this.next) { ListItem() { link({ label: '加载更多', tap: () => this.load(true) }) } }
          ListItem() { Column().height(reach()) }
        }.width('100%').layoutWeight(1).padding({ left: 19, right: 19, top: 7 }).scrollBar(BarState.Off)
      }.width('100%').height('100%')
      if (r.panel === 'hideFeedback' && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ConfirmSheet({ title: '从我的反馈移除', description: '这条反馈将从你的反馈列表中移除。', label: '移除',
          busy: this.sending, confirm: () => r.run(() => this.send(true)) })
      }
    }.width('100%').height('100%')
  }
}

import { EmailCode } from './EmailCode';
import { Email, exportId, ExportStatus, passwordChange, SecurityEvent, TelegramAccount, validateExport } from '../core/Account';
import { ApiError, explain, safeId } from '../core/Site';
import { stamp } from '../core/History';
import { r, Route } from '../model/Reader';
import { exportText } from '../platform/Documents';
import { action, caption, Glass } from './Theme';
import { backTitle, failure, header, hint, link, loading, navRow, reach, section, switchRow } from './Common';
import { ConfirmSheet, ReaderSheet } from './Drawer';

const labels: Record<string, string> = {
  'signed_in': '登录成功', 'signed_out': '退出登录', 'password_changed': '修改密码', 'device_revoked': '撤销设备',
  'other_devices_revoked': '撤销其他设备', 'password_reset_issued': '签发恢复码', 'account_joined': '新账号注册',
  'account_created': '创建账号', 'email_verified': '验证邮箱', 'email_removed': '移除邮箱', 'email_challenge': '申请邮箱验证',
  'membership_renewed_with_points': '积分续期', 'membership_reward_claimed': '领取积分奖励',
  'membership_extended_by_administrator': '管理员延期', 'membership_points_adjusted': '调整积分',
  'telegram_bound': '绑定 Telegram', 'telegram_unbound': '解除 Telegram 绑定',
  'administrator_revoked_devices': '管理员撤销设备', 'download_group_changed': '调整下载组', 'library_grant_changed': '书库权限更新'
};

@ComponentV2
struct PasswordSheet {
  @Local before: string = '';
  @Local next: string = '';
  @Local confirm: string = '';
  @Local busy: boolean = false;
  @Local problem: string = '';

  private async save(): Promise<void> {
    const client = r.client;
    const profile = r.profile;
    if (!client || !profile || this.busy) return;
    this.problem = '';
    this.busy = true;
    try {
      const body = passwordChange(this.before, this.next, this.confirm);
      await r.sync?.flush();
      await client.json<Object>('POST', 'me/password', body);
      if (r.client !== client) return;
      await r.leave(true);
      r.preselect(profile);
      r.loginError = '密码已修改，请使用新密码重新登录';
    } catch (e) {
      this.problem = explain(e as Error);
    } finally { this.busy = false; }
  }

  aboutToDisappear(): void {
    this.before = '';
    this.next = '';
    this.confirm = '';
  }

  build() {
    ReaderSheet({ title: '修改密码' }) {
      Column({ space: 11 }) {
        caption({ text: '新密码至少 12 个字符。修改后需使用新密码重新登录。', color: r.p.muted })
        ForEach(['当前密码', '新密码', '确认新密码'], (label: string, i: number) => {
          TextInput({ text: i === 0 ? this.before : i === 1 ? this.next : this.confirm, placeholder: label })
            .height(51).fontColor(r.p.ink).placeholderColor(r.p.muted).backgroundColor(r.p.light).fontSize(16)
            .enableAutoFill(false).type(InputType.Password).enabled(!this.busy).accessibilityText(label)
            .onChange((v: string) => {
              if (i === 0) this.before = v;
              else if (i === 1) this.next = v;
              else this.confirm = v;
            })
        }, (label: string) => label)
        if (this.problem) { caption({ text: this.problem, color: r.p.danger }) }
        Button('确认修改').width('100%').height(48).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
          .enabled(!this.busy && !!this.before && !!this.next && !!this.confirm).onClick(() => this.save())
      }.width('100%')
    }
  }
}

@ComponentV2
struct Reminder {
  @Local state?: TelegramAccount;
  @Local issue: string = '';
  @Local busy: boolean = false;
  @Local missing: boolean = false;

  aboutToAppear(): void { this.load(); }

  @Computed
  get generation(): number { return r.foregroundId; }

  @Monitor('generation')
  refresh(): void { this.load(); }

  @Computed
  get schedule(): string {
    const time = this.state?.schedule;
    if (!time) return '站点已暂停提醒，仍可退订。';
    return '到期前 ' + time.lead_days + ' 天内，北京时间 ' + time.hour + ' 时至 ' + time.end_hour + ' 时私聊提醒一次。';
  }

  private async load(change?: boolean): Promise<void> {
    const client = r.client;
    if (this.busy || !client) return;
    this.busy = true;
    this.missing = false;
    this.issue = '';
    try {
      if (change !== undefined && this.state) {
        const input: Subscription = { revision: this.state.revision, subscribed: change };
        this.state = await client.json<TelegramAccount>('PUT', 'me/telegram', JSON.stringify(input));
        if (client === r.client) r.message(this.state.subscribed ? '已订阅到期提醒' : '已退订到期提醒');
      } else this.state = await client.get<TelegramAccount>('me/telegram');
    } catch (e) {
      if (client !== r.client) return;
      if (e instanceof ApiError && [403, 404].includes(e.status)) this.missing = true;
      else if (change !== undefined) {
        r.message(explain(e as Error));
        try {
          this.state = await client.get<TelegramAccount>('me/telegram');
        } catch (failure) { this.issue = explain(failure as Error); }
      } else this.issue = explain(e as Error);
    } finally { this.busy = false; }
  }

  build() {
    ReaderSheet({ title: 'Telegram 到期提醒' }) {
      if (this.busy) { loading({ label: this.state ? '正在保存' : '正在加载' }) }
      else if (this.missing) {
        hint({ title: '当前账号没有可管理的 Telegram 绑定', message: '可联系站点管理员确认绑定和提醒设置。' })
      } else if (this.issue) { failure({ message: this.issue, retry: () => this.load() }) }
      else if (this.state) {
        Column({ space: 12 }) {
          if (this.state.registered_at) { caption({ text: '绑定时间  ' + stamp(this.state.registered_at), color: r.p.muted }) }
          if (this.state.username) { Text('@' + this.state.username).fontColor(r.p.ink).fontSize(16) }
          if (!this.state.schedule && !this.state.subscribed) {
            caption({ text: '站点暂未开放提醒', color: r.p.muted })
          } else {
            switchRow({ title: '会员到期提醒', checked: this.state.subscribed, note: this.schedule, toggle: (v: boolean) => this.load(v) })
          }
          caption({ text: '此设置与站点机器人同步，不会更改账号绑定。', color: r.p.muted })
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
  }
}

interface Subscription {
  subscribed: boolean;
  revision: number;
}

@ComponentV2
export struct SecurityPage {
  @Param @Require route: Route;
  @Local events: SecurityEvent[] = [];
  @Local error: string = '';
  @Local next: number = 0;
  @Local busy: boolean = false;
  @Local saving: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  private async load(more: boolean = false): Promise<void> {
    if (this.busy) return;
    this.error = '';
    this.busy = true;
    try {
      const data = await r.client!.get<SecurityEvent[]>('me/security-events' + (more ? '?before=' + this.next : ''));
      this.events = more ? this.events.concat(data) : data;
      this.next = data.length >= 50 && data[data.length - 1].event_id !== this.next ? data[data.length - 1].event_id : 0;
    } catch (e) { this.error = explain(e as Error); }
    finally { this.busy = false; }
  }

  private async revokeOthers(): Promise<void> {
    const client = r.client;
    if (this.saving || !client) return;
    this.saving = true;
    try {
      await client.json<Object>('POST', 'me/logout-others');
      if (r.client !== client) return;
      if (r.panel === 'otherDevices') r.panel = '';
      r.message('其他设备已退出');
      await this.load();
    } finally { this.saving = false; }
  }

  build() {
    Stack() {
      Column() {
        header({ title: '账号安全' })
        List({ space: 6 }) {
          ListItem() {
            Column() {
              navRow({ icon: $r('app.media.ic_lock'), name: '修改密码', tap: () => { r.panel = 'password'; } })
              navRow({ icon: $r('app.media.ic_mail'), name: '绑定邮箱与邮件提醒', tap: () => r.go('email') })
              if (r.profile?.site.telegram_bot) {
                navRow({ icon: $r('app.media.ic_notifications_active'), name: 'Telegram 到期提醒', tap: () => { r.panel = 'reminder'; } })
              }
              navRow({ icon: $r('app.media.ic_download'), name: '导出个人记录', tap: () => r.go('export') })
              navRow({ icon: $r('app.media.ic_devices'), name: '管理登录设备', tap: () => r.go('devices') })
              navRow({ icon: $r('app.media.ic_logout'), name: '退出其他设备', tint: r.p.danger, tap: () => { r.panel = 'otherDevices'; } })
            }.width('100%').padding(6).backgroundColor(r.p.card).borderRadius(20)
          }
          ListItem() { section({ title: '安全记录', label: '刷新', more: () => this.load() }) }
          ForEach(this.events, (v: SecurityEvent) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(labels[v.action] ?? '账号信息更新').fontColor(r.p.ink).fontSize(15).layoutWeight(1)
                caption({ text: stamp(v.occurred_at), color: r.p.muted, size: 13 })
              }.width('100%').constraintSize({ minHeight: 43 })
            }
          }, (v: SecurityEvent) => String(v.event_id))
          if (this.busy) { ListItem() { loading({}) } }
          else if (this.error) { ListItem() { failure({ message: this.error, retry: () => this.load(!!this.next) }) } }
          else if (this.next) { ListItem() { link({ label: '加载更多', tap: () => this.load(true) }) } }
          else if (!this.events.length) { ListItem() { hint({ title: '暂无安全记录' }) } }
          ListItem() { Row().height(reach()) }
        }.width('100%').layoutWeight(1).padding({ left: 19, right: 19, top: 9 }).scrollBar(BarState.Off)
      }.width('100%').height('100%')
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'password') { PasswordSheet() }
        else if (r.panel === 'reminder') { Reminder() }
        else if (r.panel === 'otherDevices') {
          ConfirmSheet({ title: '退出其他设备', label: '确认退出', busy: this.saving,
            description: '本机将保持登录，其他设备将退出并停止播放。', confirm: () => r.run(() => this.revokeOthers()) })
        }
      }
    }.width('100%').height('100%')
  }
}

interface MailBody {
  email: string | null;
  enabled: boolean;
}

@ComponentV2
export struct EmailPage {
  @Param @Require route: Route;
  @Local state?: Email;
  @Local address: string = '';
  @Local code: string = '';
  @Local issue: string = '';
  @Local busy: boolean = false;
  @Local wait: number = 0;
  private timer = -1;

  aboutToAppear(): void { this.update(); }
  aboutToDisappear(): void { clearInterval(this.timer); }

  private cooldown(): void {
    this.wait = 60;
    clearInterval(this.timer);
    this.timer = setInterval(() => {
      if (--this.wait <= 0) clearInterval(this.timer);
    }, 1000);
  }

  private async update(task: string = '', enabled: boolean = true): Promise<void> {
    const client = r.client;
    if (this.busy || !client) return;
    this.busy = true;
    this.issue = '';
    const path = 'me/email';
    try {
      if (task === 'verify') {
        const body: Record<string, string> = { 'code': this.code.trim() };
        await client.json<Object>('POST', path + '/verify', JSON.stringify(body));
        this.code = '';
      } else if (task === 'resend') {
        await client.json<Object>('POST', path + '/resend');
        this.cooldown();
      } else if (task) {
        const body: MailBody = { email: task === 'remove' ? null :
          task === 'toggle' ? this.state!.email! : this.address.trim(), enabled: task !== 'remove' && enabled };
        await client.json<Email>('PUT', path, JSON.stringify(body));
        if (task === 'remove' && client === r.client && r.panel === 'removeEmail') r.panel = '';
        if (task === 'send') {
          this.address = '';
          this.cooldown();
        }
      }
      if (task === 'send' || task === 'resend' || task === 'remove') this.code = '';
      this.state = await client.get<Email>(path);
      if (task && client === r.client) r.message(task === 'send' || task === 'resend' ? '验证码已发送' :
        task === 'verify' ? '邮箱验证成功' : task === 'remove' ? '已移除邮箱' : '邮件偏好已更新');
    } catch (e) {
      this.issue = explain(e as Error);
      if (client === r.client && r.panel === 'removeEmail') r.panel = '';
    } finally { this.busy = false; }
  }

  build() {
    Stack() {
      Column() {
        header({ title: '邮箱与提醒' })
        Scroll() {
          Column() {
            if (this.issue) { failure({ message: this.issue, retry: () => this.update() }) }
            if (this.state) {
              Column({ space: 10 }) {
                Text(this.state.email || '当前未绑定邮箱').fontSize(17).fontWeight(600).fontColor(r.p.ink)
                if (!this.state.delivery_available) {
                  caption({ text: '站点暂时无法发送验证邮件，请联系管理员。', color: r.p.orange })
                }
                if (this.state.email) {
                  switchRow({ title: '接收邮件提醒', checked: this.state.enabled, toggle: (v: boolean) => this.update('toggle', v) })
                }
              }.width('100%').padding(16).backgroundColor(r.p.card).borderRadius(20).alignItems(HorizontalAlign.Start)
              if (this.state.pending_email) {
                section({ title: '验证邮箱' })
                Column({ space: 12 }) {
                  caption({ text: this.state.pending_email, color: r.p.ink })
                  EmailCode({ value: this.code, editable: !this.busy, change: (v: string) => {
                    this.code = v;
                    this.issue = '';
                  } })
                  Row() {
                    Button('验证').backgroundColor(r.p.primary).fontColor(r.p.onPrimary).height(46)
                      .enabled(!this.busy && /^\d{6}$/.test(this.code)).onClick(() => this.update('verify'))
                    Blank()
                    link({ label: this.wait ? this.wait + ' 秒后重发' : '重新发送验证码',
                      tap: () => { if (!this.wait) this.update('resend'); } })
                  }.width('100%')
                }.width('100%').padding(16).backgroundColor(r.p.card).borderRadius(20)
              }
              section({ title: this.state.email ? '更换邮箱' : '绑定新邮箱' })
              TextInput({ text: this.address, placeholder: '邮箱地址' }).height(50).type(InputType.Email)
                .backgroundColor(r.p.card).placeholderColor(r.p.muted).fontColor(r.p.ink).maxLength(254)
                .onChange((v: string) => { this.address = v; })
              Button('发送验证码').width('100%').backgroundColor(r.p.primary).fontColor(r.p.onPrimary).height(47)
                .enabled(!this.busy && !this.wait && this.state.delivery_available && this.address.includes('@'))
                .margin({ top: 14, bottom: 14 }).onClick(() => this.update('send'))
              if (this.state.email || this.state.pending_email) {
                link({ label: '移除绑定与待验证邮箱', color: r.p.danger, tap: () => { r.panel = 'removeEmail'; } })
              }
            } else if (this.busy) { loading({}) }
          }.width('100%').padding({ left: 19, right: 19, top: 7, bottom: reach() })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }.width('100%').height('100%')
      if (r.panel === 'removeEmail' && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ConfirmSheet({ title: '移除邮箱', label: '移除', description: '已绑定和正在验证的邮箱都会移除，邮件提醒也会关闭。',
          busy: this.busy, confirm: () => this.update('remove') })
      }
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct ExportPage {
  @Param @Require route: Route;
  @Local status?: ExportStatus;
  @Local issue: string = '';
  @Local task: string = '';
  @Local receipt: string = '';
  private alive: boolean = false;
  private timer = -1;

  aboutToAppear(): void {
    this.alive = true;
    this.refresh();
  }

  aboutToDisappear(): void {
    this.alive = false;
    clearTimeout(this.timer);
  }

  private async refresh(create: boolean = false, next: boolean = false): Promise<void> {
    const client = r.client;
    if (!client || this.task) return;
    this.task = create ? '正在创建导出任务' : '正在检查导出状态';
    this.issue = '';
    try {
      let id = '';
      if (create) {
        const path = next ? 'me/export/' + exportId(this.status!) + '/next' : 'me/export';
        const result = await client.json<ExportStatus>('POST', path);
        id = safeId(result.export_id ?? '');
        this.receipt = '';
      }
      for (const delay of [0, 850, 1500, 2500, 4000, 5000]) {
        if (delay > 0) await new Promise<void>((resolve: () => void) => { this.timer = setTimeout(resolve, delay); });
        if (client !== r.client || !this.alive) return;
        const value = await client.get<ExportStatus>('me/export');
        if (id && value.export_id !== id) {
          if (!delay) continue;
          throw new Error('导出任务已更新，请刷新查看最新一卷');
        }
        if (this.status?.export_id !== value.export_id) this.receipt = '';
        this.status = value;
        if (value.state !== 'queued') return;
        this.task = '服务器正在准备记录';
      }
    } catch (e) { this.issue = explain(e as Error); }
    finally { this.task = ''; }
  }

  private async save(): Promise<void> {
    const client = r.client;
    const status = this.status;
    if (!client || !status || !r.context || this.task) return;
    this.task = '正在核对导出文件';
    this.issue = '';
    try {
      const id = exportId(status);
      const text = await client.records(id);
      const summary = validateExport(text, status, client.userId);
      if (!this.alive || r.client !== client) return;
      this.task = '请选择本机保存位置';
      const saved = await exportText(r.context, 'Audnext-记录-' + status.page_number + '.json', text,
        () => r.client === client && this.alive && this.status === status &&
          r.routes[r.routes.length - 1]?.key === this.route.key && exportId(status) === id);
      if (saved) this.receipt = '已保存第 ' + status.page_number + ' 卷\n' + summary;
    } catch (e) { this.issue = explain(e as Error); }
    finally { this.task = ''; }
  }

  build() {
    Stack() {
      Column() {
        Row() {
          backTitle({ title: '导出个人记录' })
          action({ icon: $r('app.media.ic_refresh'), label: '刷新导出状态', color: r.p.ink, tap: () => this.refresh() })
        }.width('100%').padding({ left: 6, right: 6 })
        Scroll() {
          Column({ space: 12 }) {
            Column({ space: 9 }) {
              Text('进度、书签和收听历史').fontSize(18).fontWeight(600).fontColor(r.p.ink)
              Text('站点只导出已同步的记录。JSON 文件可能包含明文笔记，请妥善保管。')
                .fontSize(15).fontColor(r.p.muted).lineHeight(22)
              link({ label: '检查进度同步', tap: () => r.go('sync') })
            }.width('100%').padding(17).alignItems(HorizontalAlign.Start).attributeModifier(new Glass(r.p, 21))
            if (this.task) { loading({ label: this.task }) }
            if (this.issue) { failure({ message: this.issue, retry: () => this.refresh() }) }
            if (this.receipt) { caption({ text: this.receipt, color: r.p.primary }) }
            if (!this.task && this.status) {
              if (this.status.state === 'ready') {
                Column({ space: 9 }) {
                  Text('第 ' + this.status.page_number + ' 卷已就绪').fontSize(18).fontWeight(600).fontColor(r.p.ink)
                  caption({ text: '有效期至 ' + stamp(this.status.expires_at ?? ''), color: r.p.muted })
                  Button('保存到本机').height(48).width('100%').backgroundColor(r.p.primary)
                    .fontColor(r.p.onPrimary).onClick(() => this.save())
                  if (this.status.has_more) {
                    caption({ text: '还有下一卷，请先保存本卷。', color: r.p.muted })
                    link({ label: '生成下一卷', tap: () => { r.panel = 'nextExport'; } })
                  } else {
                    caption({ text: '这是本次导出的最后一卷。', color: r.p.muted })
                  }
                }.width('100%').padding(15).alignItems(HorizontalAlign.Start).backgroundColor(r.p.card).borderRadius(20)
              } else if (this.status.state === 'queued') {
                hint({ title: '服务器正在准备记录', message: '请稍后刷新查看。', icon: $r('app.media.ic_schedule') })
              } else if (this.status.state === 'failed') {
                caption({ text: '记录超过站点导出限制，请联系管理员。', color: r.p.danger })
              }
              if (this.status.state !== 'queued') {
                link({ label: this.status.state === 'ready' ? '重新导出' : '申请导出', tap: () => { r.panel = 'createExport'; } })
              }
            }
          }.width('100%').padding({ left: 19, right: 19, top: 7, bottom: reach() })
        }.width('100%').layoutWeight(1).align(Alignment.Top)
      }.width('100%').height('100%')
      if ((r.panel === 'nextExport' || r.panel === 'createExport') && this.route.key === r.routes[r.routes.length - 1]?.key) {
        ConfirmSheet({ title: r.panel === 'nextExport' ? '已保存本卷？' : '申请导出', danger: false,
          description: '站点只保留最近两卷。若已有可用的导出卷，请先保存。继续后站点将生成新的导出卷。',
          label: r.panel === 'nextExport' ? '已保存，继续' : '继续',
          confirm: () => {
            const next = r.panel === 'nextExport';
            r.panel = '';
            this.refresh(true, next);
          } })
      }
    }.width('100%').height('100%')
  }
}

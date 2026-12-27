import { importCertificate } from '../platform/Certificates';
import { CertificateError, randomId } from '../platform/Network';
import { Cancellation } from '../core/Cancel';
import { cost, expiredBalance, Renewal, renewExpired, Wallet } from '../core/Account';
import { ConfirmSheet, ReaderSheet } from './Drawer';
import { failure, loading, navRow } from './Common';
import { EmailCode } from './EmailCode';
import { Profile, Site, ownerKey } from '../core/Models';
import { ApiError, CaptchaProof, explain, originOf, PublicSite } from '../core/Site';
import { AccountForm, submitAccount } from '../core/Verification';
import { r } from '../model/Reader';
import { Glass, alpha, action, caption, glyph, logo } from './Theme';
import { Verification } from './Verification';
import { localHttp, localEndpoint } from '../core/Lan';
import { unencrypted } from './LocalConsent';

interface FieldArgs {
  label: string;
  value: string;
  icon: Resource;
  update: (value: string) => void;
  kind?: string;
  limit?: number;
}

@ComponentV2
export struct Login {
  @Local address: string = r.loginOrigin;
  @Local reconnect: boolean = r.reconnectProfile;
  @Local ca: string = r.loginCA ?? '';
  @Local showCA: boolean = false;
  @Local name: string = r.loginName;
  @Local password: string = '';
  @Local code: string = '';
  @Local binding: boolean = false;
  @Local reveal: boolean = false;
  @Local working: boolean = false;
  @Local focused: string = '';
  @Local conflict: boolean = false;
  @Local replace: boolean = false;
  @Local site?: Site;
  @Local error: string = '';
  @Local captcha: string = '';
  @Local mode: string = 'login';
  @Local form: AccountForm = new AccountForm();
  @Local emailCode: string = '';
  @Local cooldown: number = 0;
  @Local expired: boolean = false;
  @Local renewing: boolean = false;
  @Local wallet?: Wallet;
  @Local quote?: Renewal;
  @Local renewIssue: string = '';
  private orderKey = '';
  private probe?: Cancellation;
  private visible = false;
  private target?: PublicSite;
  private timer: number = -1;
  private connectedOn = '';

  @Computed
  get network(): string { return r.localCandidate; }

  @Monitor('network')
  changedNetwork(): void {
    if (!this.site || !localHttp(this.address) || this.connectedOn === this.network) return;
    this.captcha = '';
    this.changeSite();
    this.error = '网络已变化，请重新确认局域网连接';
  }

  private hintLocal(): boolean {
    if (!this.error || this.address.includes('://') || this.site) return false;
    try {
      localEndpoint('http://' + this.address.trim().toLowerCase());
      return true;
    } catch {
      return false;
    }
  }

  aboutToAppear(): void {
    this.visible = true;
    r.readLogins();
    if (this.reconnect && this.address && this.name) {
      r.reconnectProfile = false;
      this.connect();
    }
    r.loginBack = (): boolean => {
      if (this.probe) {
        this.probe.cancel();
        return true;
      }
      if (this.working) return true;
      if (this.captcha) this.captcha = '';
      else if (this.renewing) this.closeRenewal();
      else if (this.mode !== 'login') this.reset('login');
      else if (this.site) this.changeSite();
      else return false;
      return true;
    };
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.probe?.cancel();
    clearInterval(this.timer);
    this.password = '';
    this.form = new AccountForm();
    r.loginBack = undefined;
  }

  private reset(mode: string): void {
    this.expired = false;
    this.renewing = false;
    this.quote = undefined;
    this.wallet = undefined;
    this.renewIssue = '';
    this.orderKey = '';
    this.error = '';
    this.mode = mode;
    this.password = '';
    this.reveal = false;
    this.form = new AccountForm();
    this.emailCode = '';
    this.cooldown = 0;
    clearInterval(this.timer);
    this.code = '';
    this.binding = false;
    this.replace = false;
    this.conflict = false;
    r.loginError = '';
  }

  private changeSite(): void {
    this.probe?.cancel();
    this.reconnect = false;
    this.reset('login');
    this.site = undefined;
    this.target = undefined;
  }

  private addressChanged(value: string): void {
    if (value !== this.address) {
      this.ca = '';
      this.showCA = false;
      this.address = value;
    }
  }

  private async certificate(): Promise<void> {
    const context = r.context;
    if (this.working || !context) return;
    this.working = true;
    try {
      const origin = originOf(this.address);
      if (localHttp(origin)) return;
      const pem = await importCertificate(context);
      if (this.visible && pem && this.address && originOf(this.address) === origin && r.context === context) {
        this.ca = pem;
        this.error = '';
      }
    } catch (e) {
      const error = e as Error;
      if (!error.message?.toLowerCase().includes('cancel')) this.error = explain(error);
    } finally {
      this.working = false;
    }
  }

  private async connect(): Promise<void> {
    if (this.working || !this.visible || r.busy || r.profile) return;
    const probe = new Cancellation();
    this.probe = probe;
    const input = this.address;
    const ca = this.ca;
    this.working = true;
    this.error = '';
    r.loginError = '';
    try {
      const address = originOf(this.address);
      this.getUIContext().getFocusController().clearFocus();
      if (r.askLocal(address, () => {
        if (this.address === input && this.ca === ca) this.connect();
      })) return;
      const route = r.localCandidate;
      const target = r.publicSite(address, ca || undefined);
      const site = await target.site(probe);
      if (probe.stopped || !this.visible || this.address !== input || this.ca !== ca || r.profile) return;
      if (localHttp(address) && (!route || route !== r.localCandidate)) {
        throw new Error('网络已变化，请重新确认局域网连接');
      }
      this.connectedOn = route;
      this.address = address;
      this.target = target;
      this.site = site;
    } catch (e) {
      if (probe.stopped || !this.visible || this.address !== input || this.ca !== ca) return;
      this.error = explain(e as Error);
      if (e instanceof CertificateError) this.showCA = true;
      if (!this.address.trim()) this.getUIContext().getFocusController().requestFocus('origin');
    } finally {
      this.probe = undefined;
      this.working = false;
    }
  }

  private async send(mode: string, proof?: CaptchaProof): Promise<void> {
    if (this.working || !this.visible || !this.site || !this.target || this.target.origin !== this.address) return;
    const target = this.target;
    if (localHttp(this.address) && (this.network !== this.connectedOn || r.askLocal(this.address, () => this.connect()))) {
      this.changeSite();
      this.error = '网络已变化，请重新确认局域网连接';
      return;
    }
    this.working = true;
    this.error = '';
    this.reveal = false;
    this.getUIContext().getFocusController().clearFocus();
    try {
      if (mode === 'points' || mode === 'extend') {
        this.renewIssue = '';
        if (mode === 'points') {
          const wallet = await expiredBalance(target, this.name, this.password, proof);
          if (this.visible && this.target === target) this.wallet = wallet;
        } else if (this.wallet && this.quote) {
          await renewExpired(target, this.name, this.password, this.wallet, this.quote, this.orderKey, proof);
          if (!this.visible || this.target !== target) return;
          this.reset('login');
          r.message('会员已续期，请重新登录');
        }
      } else if (mode === 'login') {
        this.expired = false;
        await r.login(this.site, this.address, this.name, this.password, this.binding ? this.code : undefined,
          proof, this.replace, this.ca || undefined);
        this.password = '';
      } else {
        this.form.name = this.name;
        this.form.emailCode = this.emailCode;
        this.form.password = this.password;
        await submitAccount(target, this.site, mode, this.form, proof);
        if (!this.visible || this.target !== target) return;
        if (mode === 'registration_code') {
          this.emailCode = '';
          r.message('验证码已发送，请检查邮箱');
          this.cooldown = 60;
          clearInterval(this.timer);
          this.timer = setInterval(() => {
            this.cooldown--;
            if (this.cooldown <= 0) clearInterval(this.timer);
          }, 1000);
        } else {
          this.reset('login');
          r.message(mode === 'join' ? '账号已创建，请登录' : '密码已重设，请使用新密码登录');
        }
      }
    } catch (e) {
      if (!this.visible || this.target !== target) return;
      if (this.renewing) {
        if (e instanceof ApiError && e.code === 'GEETEST_REQUIRED') this.captcha = mode;
        else {
          this.renewIssue = explain(e as Error);
          this.quote = undefined;
        }
        return;
      }
      this.error = explain(e as Error);
      if (e instanceof ApiError) {
        if (e.code === 'GEETEST_REQUIRED') {
          this.error = '';
          this.captcha = mode;
        } else if (mode === 'login') {
          this.expired = e.code === 'MEMBERSHIP_EXPIRED';
          this.conflict = e.code === 'STATE_CONFLICT';
          if (this.expired) {
            this.error = '会员已到期，可尝试积分续期或联系管理员。';
            this.binding = false;
            this.code = '';
          } else if (e.code === 'TELEGRAM_BINDING_REQUIRED' && e.status === 403) {
            this.binding = true;
            this.error = '';
          } else if (e.code === 'TELEGRAM_ALREADY_BOUND' || e.status === 401) {
            this.binding = false;
            this.code = '';
            if (e.status === 401) this.error = '登录未通过，请核对本站用户名和密码';
            else this.error = '此账号无需再绑定 Telegram，请再次点「登录」。';
          } else if (e.code === 'STATE_CONFLICT') {
            this.conflict = true;
            this.error = '原设备已失效，请重新登记。';
          }
        }
      }
    } finally {
      this.working = false;
    }
  }

  private closeRenewal(): void {
    if (this.working) return;
    if (this.quote) {
      this.quote = undefined;
      return;
    }
    this.renewing = false;
    this.renewIssue = '';
    this.wallet = undefined;
  }

  private choosePlan(days: number): void {
    if (this.working || !this.wallet?.enabled) return;
    const points = cost(this.wallet, days);
    if (points > this.wallet.balance) {
      this.renewIssue = '积分不足，请联系管理员。';
      return;
    }
    if (!this.orderKey) this.orderKey = randomId();
    this.renewIssue = '';
    this.quote = { days, max_points: points };
  }

  @Builder
  renewal() {
    if (this.quote) {
      ConfirmSheet({ title: '确认积分续期', label: '确认续期', danger: false, busy: this.working,
        description: '将从「' + this.name.trim() + '」扣除最多 ' + this.quote.max_points + ' 积分，延长 ' +
          this.quote.days + ' 天会员有效期。', dismiss: () => this.closeRenewal(), confirm: () => this.send('extend') })
    } else {
      ReaderSheet({ title: '积分续期', dismiss: () => this.closeRenewal() }) {
        if (this.working) {
          loading({ label: '正在读取积分' })
        } else if (this.wallet) {
          Column({ space: 9 }) {
            Text('可用积分  ' + this.wallet.balance + ' 分').fontSize(18).fontWeight(600).fontColor(r.p.ink)
            caption({ text: this.name.trim() + ' · ' + this.address, color: r.p.muted })
            if (this.renewIssue) { Text(this.renewIssue).fontSize(15).fontColor(r.p.danger) }
            if (this.wallet.membership_status !== 'expired' && this.wallet.membership_status !== 'grace') {
              caption({ text: '当前会员状态已更新，请返回重新登录。', color: r.p.primary })
            } else if (this.wallet.enabled) {
              ForEach([7, 30, 365], (days: number) => {
                navRow({ icon: $r('app.media.ic_event_available'), name: '续期 ' + days + ' 天',
                  detail: cost(this.wallet!, days) + ' 积分', tap: () => this.choosePlan(days) })
              }, (days: number) => String(days))
            } else {
              caption({ text: '站点尚未开启积分续期，请联系管理员。', color: r.p.muted })
            }
          }.width('100%').alignItems(HorizontalAlign.Start)
        } else if (this.renewIssue) {
          failure({ message: this.renewIssue, retry: () => this.send('points') })
        } else {
          this.link('查看积分', () => this.send('points'))
        }
      }
    }
  }

  private roomy(): boolean {
    return r.height >= 660 && !r.profiles.length && !this.site;
  }

  private canSend(): boolean {
    return !this.working && (!this.site || (!!this.name.trim() && this.password.length > 0));
  }

  private replaceDevice(): void {
    if (this.replace) {
      this.replace = false;
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '登记为新设备', message: '将占用一个新设备名额，旧设备的本机记录不会转移。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '使用新设备', action: () => {
        this.replace = true;
        this.error = '';
      } }
    });
  }

  @Computed
  get knownAccount(): boolean {
    return r.profiles.some((p: Profile) => p.origin === this.address && p.account.username === this.name.trim());
  }

  private async scan(): Promise<void> {
    if (this.working || r.busy || this.site) return;
    this.working = true;
    try {
      const address = await r.scan();
      if (!this.visible || r.profile || this.site) return;
      this.addressChanged(address);
      r.loginError = '';
      this.error = '';
    } catch (e) {
      if (!this.visible || (e as Error).message?.includes('cancel')) return;
      this.error = explain(e as Error);
    } finally {
      this.working = false;
    }
  }

  @Builder
  circle(icon: Resource, label: string, tap: () => void) {
    Stack() {
      action({ icon: icon, label: label, color: r.p.clear && !this.wideLogin ? '#FFFFFF' : r.p.ink, tap: tap, size: 23 })
    }.width(48).height(48).attributeModifier(new Glass(r.p, 24, r.p.clear && !this.wideLogin ? '#31153244' : ''))
  }

  @Builder
  field($$: FieldArgs) {
    Row() {
      glyph({ icon: $$.icon, color: r.p.primary, size: 24 })
      TextInput({ text: $$.value, placeholder: ($$.kind ?? 'text') === 'origin' && this.focused === $$.label ? 'https://' : $$.label })
        .id(($$.kind ?? 'text') === 'origin' ? 'origin' : $$.label)
        .type(($$.kind ?? 'text') === 'origin' ? InputType.URL : ($$.kind ?? 'text') === 'password' && !this.reveal ? InputType.Password :
          ($$.kind ?? 'text') === 'secret' ? InputType.Password : ($$.kind ?? 'text') === 'email' ? InputType.Email : InputType.Normal)
        .showPasswordIcon(false).enableAutoFill(false).maxLength(($$.limit ?? 128)).fontSize(16)
        .backgroundColor(Color.Transparent).fontColor(r.p.ink).placeholderColor(r.p.muted)
        .placeholderFont({ size: 16 }).caretColor(r.p.primary).height(54).padding({ left: 14, right: 4 })
        .layoutWeight(1).enabled(!this.working).accessibilityText($$.label)
        .enterKeyType(($$.kind ?? 'text') === 'origin' || ($$.kind ?? 'text') === 'text' ? EnterKeyType.Next : EnterKeyType.Done)
        .onFocus(() => { this.focused = $$.label; }).onBlur(() => { this.focused = ''; })
        .onChange((text: string) => {
          this.error = '';
          r.loginError = '';
          $$.update(text);
        })
        .onSubmit(() => {
          if (!this.site) this.connect();
          else if ($$.label === '用户名') this.getUIContext().getFocusController().requestFocus('密码');
          else if (this.canSend() && this.mode === 'login') this.send('login');
        })
      if (($$.kind ?? 'text') === 'origin') {
        action({ icon: $r('app.media.ic_qr_code_scanner'), label: '扫描站点二维码', color: r.p.primary, tap: () => this.scan(), size: 23 })
      } else if (($$.kind ?? 'text') === 'password') {
        action({ icon: this.reveal ? $r('app.media.ic_visibility_off') : $r('app.media.ic_visibility'),
          label: this.reveal ? '隐藏密码' : '显示密码', color: r.p.muted, tap: () => { this.reveal = !this.reveal; } })
      }
    }.width('100%').constraintSize({ minHeight: 58 }).padding({ left: 13, right: 2 })
      .attributeModifier(new Glass(r.p, r.p.glass ? 32 : 16, r.p.clear ? (r.p.dark ? '#70263736' : '#65FFFFFF') : r.p.surface))
      .outline({ width: this.focused === $$.label ? 1.5 : 0, color: r.p.primary, radius: r.p.glass ? 32 : 16 })
  }

  @Builder
  link(label: string, tap: () => void) {
    Button(label).height(44).padding({ left: 9, right: 9 }).backgroundColor(Color.Transparent)
      .fontColor(r.p.primary).fontSize(14).enabled(!this.working).onClick(tap)
  }

  @Builder
  account() {
    Row({ space: 6 }) {
      if (localHttp(this.address)) { unencrypted() }
      else { glyph({ icon: $r('app.media.ic_lock'), color: r.p.primary, size: 15 }) }
      Text(this.address).fontColor(r.p.muted).fontSize(14).layoutWeight(1).maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      this.link('更换站点', () => this.changeSite())
    }.width('100%')
    if (this.reconnect) {
      caption({ text: '请重新登录，收听记录已保留。', color: r.p.muted })
    }
    if (this.site?.maintenance) {
      caption({ text: '站点正在维护，部分账号可能暂时无法登录。', color: r.p.orange })
    }
    if (this.mode !== 'login') {
      Text(this.mode === 'join' ? '注册读者账号' : '重设密码').fontColor(r.p.ink).fontSize(20)
        .fontWeight(FontWeight.Bold).margin({ top: 8, bottom: 5 })
      caption({ text: this.mode === 'join' ? '用户名和密码各至少 6 个字符，均不能包含汉字。' :
        '使用管理员签发的恢复码设置新密码，新密码至少 9 个字符。', color: r.p.muted })
    }
    Column({ space: 12 }) {
      this.field({ label: '用户名', value: this.name, icon: $r('app.media.ic_person'), update: (value: string) => {
        this.name = value;
        this.expired = false;
        this.orderKey = '';
        this.code = '';
        this.binding = false;
        this.conflict = false;
        this.replace = false;
      } })
      if (this.mode === 'join') {
        this.field({ label: this.site?.registration === 'invite' ? '邀请码' : '邀请码（可选）',
          value: this.form.invite, icon: $r('app.media.ic_loyalty'), update: (v: string) => { this.form.invite = v; }, kind: 'secret', limit: 43 })
        if (this.site?.telegram_bot) {
          this.field({ label: 'Telegram 绑定码', value: this.form.telegram, icon: $r('app.media.ic_send'),
            update: (v: string) => { this.form.telegram = v; }, kind: 'text', limit: 32 })
        }
        if (this.site?.registration_email_required) {
          this.field({ label: '邮箱', value: this.form.email, icon: $r('app.media.ic_mail'), update: (v: string) => { this.form.email = v; this.emailCode = ''; }, kind: 'email' })
          EmailCode({ value: this.emailCode, editable: !this.working, change: (value: string) => {
            this.emailCode = value;
            this.error = '';
          } })
          this.link(this.cooldown ? this.cooldown + ' 秒后重新发送' : '发送验证码', () => {
            if (!this.cooldown) this.send('registration_code');
          })
        }
      } else if (this.mode === 'recover') {
        this.field({ label: '恢复码', value: this.form.recovery, icon: $r('app.media.ic_shield'),
          update: (v: string) => { this.form.recovery = v; }, kind: 'secret', limit: 43 })
      }
      this.field({ label: this.mode === 'recover' ? '新密码' : '密码', value: this.password, icon: $r('app.media.ic_key'),
        update: (v: string) => { this.password = v; this.expired = false; }, kind: 'password', limit: 512 })
      if (this.mode !== 'login') {
        this.field({ label: '确认密码', value: this.form.confirmation, icon: $r('app.media.ic_lock'),
          update: (v: string) => { this.form.confirmation = v; }, kind: 'secret', limit: 512 })
      } else if (this.binding) {
        this.field({ label: 'Telegram 绑定码', value: this.code, icon: $r('app.media.ic_send'),
          update: (v: string) => { this.code = v; }, kind: 'text', limit: 32 })
        caption({ text: '此账号需要首次绑定，请私聊 ' + (this.site?.telegram_bot ? '@' + this.site!.telegram_bot : '本站机器人') +
          ' 获取 12 位绑定码。', color: r.p.muted })
        this.link('已在别处绑定，返回普通登录', () => { this.binding = false; this.code = ''; this.error = ''; })
      }
    }.width('100%').margin({ top: 10 })
    if (this.mode === 'login' && (this.conflict || this.replace || this.knownAccount)) {
      this.link(this.replace ? '将登记为新设备，点此取消' : '原设备已撤销？', () => this.replaceDevice())
    }
  }

  @Builder
  submitButton() {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 8 }) {
        if (this.working) {
          LoadingProgress().color(r.p.onPrimary).width(18).height(18)
        }
        Text(!this.site ? '连接站点' : this.mode === 'join' ? '创建账号' : this.mode === 'recover' ? '重设密码' : '登录')
          .fontSize(16).fontColor(this.canSend() ? r.p.onPrimary : r.p.muted).fontWeight(FontWeight.Medium)
        glyph({ icon: $r('app.media.ic_arrow_forward'), color: this.canSend() ? r.p.onPrimary : r.p.muted, size: 19 })
      }
    }.width('100%').height(r.p.glass ? 56 : 52).padding(0).enabled(this.canSend())
      .attributeModifier(new Glass(r.p, 32, this.canSend() ? alpha(r.p.primary, r.p.clear ? 0.88 : 1) : r.p.light, 9))
      .margin({ top: r.p.glass ? 14 : 21 })
      .onClick(() => {
        if (this.site) this.send(this.mode);
        else this.connect();
      })
  }

  @Builder
  recent() {
    Column() {
      Text('最近使用').fontColor(r.p.ink).fontSize(18).fontWeight(FontWeight.Bold).margin({ top: 3, bottom: 6 })
      ForEach(r.profiles, (profile: Profile) => {
        Row() {
          glyph({ icon: $r('app.media.ic_account_circle'), color: r.p.primary })
          Column({ space: 4 }) {
            if (localHttp(profile.origin)) { unencrypted() }
            Text(profile.site.name + ' · ' + profile.account.username)
              .fontSize(15).fontColor(r.p.ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            caption({ text: profile.origin, color: r.p.muted, size: 12 })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 9 })
            .onClick(() => r.run(() => r.switchTo(profile)))
          this.link(r.signedProfiles.has(ownerKey(profile)) ? '进入' : '登录', () => r.run(() => r.switchTo(profile)))
          action({ icon: $r('app.media.ic_delete'), label: '移除账号', color: r.p.danger, tap: () => {
            this.getUIContext().showAlertDialog({
              title: '从本机移除账号？', message: '保留服务器账号、设备编号和待同步记录。',
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '移除', action: () => r.run(async () => {
                await r.remove(profile);
                if (this.address === profile.origin && (!this.name.trim() || this.name === profile.account.username) &&
                  !r.profiles.some((p: Profile) => ownerKey(p) === ownerKey(profile))) {
                  this.changeSite();
                  this.addressChanged('');
                  this.name = '';
                }
              }) }
            });
          }, size: 20 })
        }.width('100%').constraintSize({ minHeight: 56 })
      }, (profile: Profile) => ownerKey(profile))
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12).enabled(!this.working && !r.busy)
      .attributeModifier(new Glass(r.p, 22))
      .margin({ top: 20 })
  }

  @Builder
  fields() {
    if (r.incoming && !this.site) {
      Text('登录后查看分享的书籍').width('100%').fontSize(14).fontColor(r.p.muted).margin({ bottom: 14 })
    }
    if (this.site) {
      this.account()
    } else {
      this.field({ label: '站点地址', value: this.address, icon: $r('app.media.ic_language'),
        update: (value: string) => this.addressChanged(value), kind: 'origin', limit: 768 })
      if ((this.showCA || this.ca) && !localHttp(this.address)) {
        Row() {
          glyph({ icon: this.ca ? $r('app.media.ic_verified_user') : $r('app.media.ic_shield'),
            color: r.p.primary, size: 17 })
          this.link(this.ca ? '已载入站点 CA' : '私有站点 CA（可选）', () => this.certificate())
          if (this.ca) {
            action({ icon: $r('app.media.ic_close'), label: '移除 CA', color: r.p.muted, size: 19, tap: () => {
              if (this.working) return;
              this.ca = '';
              this.showCA = true;
              this.error = '';
            } })
          }
        }.width('100%').margin({ top: 7 })
        caption({ text: '只导入站点管理员提供的可信证书，证书仅用于此 HTTPS 地址。', color: r.p.muted, size: 13 })
      }
    }
    if (this.error || r.loginError) {
      Text(this.error || r.loginError).fontSize(14).fontColor(r.p.danger).width('100%').margin({ top: 14 })
    }
    if (this.hintLocal()) {
      Text('如果内网站点只提供 HTTP，请手动在地址前加 http://。')
        .fontSize(14).fontColor(r.p.muted).width('100%').margin({ top: 8 })
    }
    this.submitButton()
    if (!this.site && r.profiles.length > 0) {
      this.recent()
    } else if (this.site) {
      Row() {
        if (this.mode === 'login') {
          if (!this.site.maintenance && (this.site.registration === 'invite' || this.site.registration === 'open')) {
            this.link('注册账号', () => this.reset('join'))
          }
          if (this.expired) {
            this.link('积分续期', () => {
              this.renewing = true;
              this.error = '';
              this.send('points');
            })
          }
          this.link('重设密码', () => this.reset('recover'))
        } else {
          this.link('返回登录', () => this.reset('login'))
        }
      }.width('100%').margin({ top: 7 })
      if (this.site.web_playback === false) {
        caption({ text: '本站未开放在线播放。', color: r.p.muted })
      }
    }
  }

  private get wideLogin(): boolean { return r.width >= 620 && r.width > r.height; }
  private get compactLogin(): boolean { return r.width < 350 || (r.context?.config.fontSizeScale ?? 1) > 1.24; }
  private get inset(): number { return this.compactLogin ? 14 : 20; }

  @Builder
  controls() {
    this.circle($r('app.media.ic_info'), '关于 Audnext', () => r.go('about'))
    Row().width(10)
    this.circle($r('app.media.ic_palette'), '主题与外观', () => { r.panel = 'appearance'; })
  }

  @Builder
  harbor() {
    Stack({ alignContent: this.wideLogin ? Alignment.End : Alignment.Top }) {
      Column() {
        Scroll() {
          Column() {
            if (!this.wideLogin) {
              Row().height(Math.max(8, r.height * (!this.site && !r.profiles.length ? 0.51 : 0.29) - 60))
            }
            Column() {
              Row() {
                Text(this.site?.name ?? '登录站点').layoutWeight(1).fontSize(this.compactLogin ? 23 : 26)
                  .fontColor(r.p.ink).lineHeight(32).fontWeight(700).maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.wideLogin) { this.controls() }
              }.width('100%')
              if (!this.site) {
                Text('连接你的有声书站点，在不同设备间接着听。').fontSize(14).lineHeight(21).fontColor(r.p.muted)
                  .width('100%').margin({ top: 6, bottom: 24 })
              } else { Row().height(6) }
              this.fields()
            }.width('100%').padding(this.inset)
              .attributeModifier(new Glass(r.p, 28, r.p.dark ? '#D0132E42' : '#D1EAF9FF', 22))
          }.width('100%').padding({ left: this.inset, right: this.inset, top: 12, bottom: r.bottom + 12 })
        }.width('100%').constraintSize({ maxHeight: Math.max(110, r.height - r.top - (this.wideLogin ? 0 : 60)) })
          .scrollBar(BarState.Off).align(Alignment.Top)
      }.width('100%').constraintSize({ maxWidth: this.wideLogin ? Math.max(336, Math.min(464, r.width * 0.49)) : 500 })
        .padding({ top: r.top + (this.wideLogin ? 0 : 60) })
      Row() {
        Image($r('app.media.brand')).width(40).height(40).draggable(false).accessibilityText('Audnext')
        if (r.width >= 200 + 96 * (r.context?.config.fontSizeScale ?? 1)) {
          Text('Audnext').fontSize(23).fontWeight(600).fontColor('#FFFFFF').letterSpacing(-1).margin({ left: 6 })
        }
        Blank()
        if (!this.wideLogin) { this.controls() }
      }.height(48).width(this.wideLogin ? '44%' : '100%').padding({ left: this.inset, right: this.inset })
        .position({ x: 0, y: r.top + 12 })
    }.width('100%').height('100%')
  }

  @Builder
  classic() {
    Scroll() {
      Column() {
        Row() {
          if (!r.p.glass) { logo({ p: r.p, size: 39 }) }
          Blank()
          this.controls()
        }.width('100%')
        if (r.p.glass) {
          Image($r('app.media.brand')).width(this.roomy() ? 98 : 71).height(this.roomy() ? 98 : 71)
            .padding(this.roomy() ? 4 : 3).attributeModifier(new Glass(r.p, this.roomy() ? 25 : 19))
            .margin({ top: this.roomy() ? Math.min(r.height * 0.066 + 4, 88) : 6 })
            .draggable(false).accessibilityLevel('no')
        }
        Text(this.site?.name ?? (r.p.glass ? 'Audnext' : '连接 Audnext 站点'))
          .width('100%').fontSize(r.p.glass && !this.site ? 37 : 30)
          .fontColor(r.p.glass && !this.site ? r.p.word : r.p.ink)
          .lineHeight(r.p.glass && !this.site ? 45 : 39)
          .fontWeight(r.p.glass && !this.site ? 600 : FontWeight.Bold)
          .letterSpacing(r.p.glass && !this.site ? -1.75 : 0).maxLines(3)
          .textAlign(r.p.glass ? TextAlign.Center : TextAlign.Start)
          .margin({ top: r.p.glass ? 14 : 28, bottom: this.site ? 8 : this.roomy() && r.p.glass ? 45 : 30 })
        this.fields()
      }.width('100%').constraintSize({ maxWidth: 500 })
        .padding({ left: r.p.glass ? 23 : 25, right: r.p.glass ? 23 : 25,
          top: r.top + (r.p.glass ? 11 : 20), bottom: 25 + r.bottom })
    }.align(Alignment.Top).width('100%').height('100%').scrollBar(BarState.Off)
  }

  build() {
    Stack() {
      if (r.p.clear) { this.harbor() }
      else { this.classic() }
      if (this.renewing) { this.renewal() }
      if (this.captcha && this.target) {
        Verification({ api: this.target, scene: this.renewing ? 'login' : this.captcha, cancel: () => { this.captcha = ''; },
          accepted: (proof: CaptchaProof) => {
            const mode = this.captcha;
            this.captcha = '';
            this.send(mode, proof);
          } })
      }
    }.width('100%').height('100%')
  }
}

import { cost, Wallet } from '../core/Account';
import { ApiError, CaptchaProof, explain } from '../core/Site';
import { clock } from '../core/Timeline';
import { stamp } from '../core/History';
import { r, Route } from '../model/Reader';
import { randomId } from '../platform/Network';
import { caption, Glass } from './Theme';
import { failure, header, loading, navRow, progressLine, reach, section } from './Common';
import { ConfirmSheet } from './Drawer';
import { Verification } from './Verification';

interface Claim {
  task: string;
  day: string;
  geetest?: CaptchaProof;
}

interface Quote {
  days: number;
  max_points: number;
}

function membership(wallet: Wallet): string {
  if (wallet.membership_status === 'permanent') return '永久有效';
  if (wallet.membership_status === 'grace') return '宽限期内';
  if (wallet.membership_status === 'expired') return '会员已到期';
  return wallet.membership_expires_at ? '有效期至 ' + stamp(wallet.membership_expires_at).slice(0, 10) : '有效';
}

@ComponentV2
export struct MembershipPage {
  @Param @Require route: Route;
  @Local wallet?: Wallet;
  @Local quote?: Quote;
  @Local busy: boolean = false;
  @Local issue: string = '';
  private orderKey = '';

  aboutToAppear(): void { this.load(); }

  private async load(): Promise<void> {
    this.busy = true;
    this.issue = '';
    try {
      const value = await r.client!.get<Wallet>('me/membership-points');
      if (value.enabled) {
        for (const days of [7, 30, 365]) cost(value, days);
      }
      this.wallet = value;
    } catch (e) { this.issue = explain(e as Error); }
    finally { this.busy = false; }
  }

  private async claim(task: string, proof?: CaptchaProof): Promise<void> {
    const client = r.client;
    if (!client || this.busy || !this.wallet?.progress) return;
    this.busy = true;
    try {
      const input: Claim = { task: task, day: this.wallet.progress.day, geetest: proof };
      this.wallet = await client.json<Wallet>('POST', 'me/membership-points/claim', JSON.stringify(input));
      if (client === r.client) r.message(task === 'checkin' ? '签到成功' : '听书积分已领取');
    } catch (e) {
      if (client !== r.client || r.routes[r.routes.length - 1]?.key !== this.route.key) return;
      if (e instanceof ApiError && e.code === 'GEETEST_REQUIRED' && task === 'checkin') r.panel = 'checkin';
      else r.message(explain(e as Error));
    } finally { this.busy = false; }
  }

  private choose(days: number): void {
    if (!this.wallet || this.busy) return;
    const n = cost(this.wallet, days);
    if (n > this.wallet.balance) {
      r.message('当前积分不足');
      return;
    }
    if (this.quote?.days !== days || this.quote?.max_points !== n) this.orderKey = randomId();
    this.quote = { days: days, max_points: n };
    r.panel = 'renew';
  }

  private async confirm(): Promise<void> {
    const client = r.client;
    if (!client || !this.quote || this.busy) return;
    this.busy = true;
    try {
      await client.json<Object>('POST', 'me/renew-membership', JSON.stringify(this.quote), this.orderKey);
      if (client !== r.client) return;
      r.message('会员续期成功');
      if (r.panel === 'renew') r.panel = '';
      this.quote = undefined;
      this.orderKey = '';
      await this.load();
    } catch (e) {
      if (client === r.client) r.message(explain(e as Error));
    } finally { this.busy = false; }
  }

  @Builder
  content() {
    Column({ space: 7 }) {
      caption({ text: '可用积分', color: r.p.word })
      Text(String(this.wallet!.balance)).fontColor(r.p.word).fontWeight(700).fontSize(32)
      caption({ text: membership(this.wallet!), color: r.p.word })
    }.width('100%').alignItems(HorizontalAlign.Start).padding(19).attributeModifier(new Glass(r.p, 22, r.p.selected))
    if (this.wallet!.progress) {
      section({ title: '今日任务' })
      Column({ space: 9 }) {
        Text('已连续签到 ' + this.wallet!.progress!.streak + ' 天').fontColor(r.p.ink).fontSize(17).fontWeight(600)
        caption({ text: '今天已听 ' + clock(this.wallet!.progress!.listened_ms) +
          '，目标 ' + this.wallet!.rewards.listen_minutes + ' 分钟', color: r.p.muted })
        progressLine({ at: this.wallet!.progress!.listened_ms, total: this.wallet!.rewards.listen_minutes * 60000, p: r.p })
        Row({ space: 10 }) {
          Button(this.wallet!.progress!.checked_in ? '已签到' : '每日签到')
            .height(45).fontSize(14).layoutWeight(1).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
            .enabled(!this.busy && !this.wallet!.progress!.checked_in && this.wallet!.rewards.checkin_points > 0)
            .onClick(() => this.claim('checkin'))
          Button(this.wallet!.progress!.listening_claimed ? '已领取' : '领取听书积分')
            .height(45).fontSize(14).layoutWeight(1).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
            .enabled(!this.busy && !this.wallet!.progress!.listening_claimed && this.wallet!.rewards.listen_points > 0 &&
              this.wallet!.progress!.listened_ms >= this.wallet!.rewards.listen_minutes * 60000)
            .onClick(() => this.claim('listening'))
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16).backgroundColor(r.p.card).borderRadius(20)
    }
    if (this.wallet!.enabled && this.wallet!.membership_status !== 'permanent') {
      section({ title: '积分续期' })
      caption({ text: '每一天 ' + this.wallet!.points_per_day + ' 积分，以下为折后所需积分。', color: r.p.muted })
      Column() {
        ForEach([7, 30, 365], (days: number) => {
          navRow({ icon: $r('app.media.ic_event_available'), name: '续期 ' + days + ' 天',
            detail: cost(this.wallet!, days) + ' 积分', tap: () => this.choose(days) })
        }, (days: number) => String(days))
      }.width('100%').padding(6).backgroundColor(r.p.card).borderRadius(18).margin({ top: 10 })
    } else if (!this.wallet!.enabled && !this.wallet!.progress) {
      Text('当前站点暂未提供积分服务').fontColor(r.p.muted).fontSize(14).margin({ top: 16 })
    }
  }

  build() {
    Stack() {
      Column() {
        header({ title: '积分与会员' })
        Scroll() {
          Column() {
            if (this.issue) { failure({ message: this.issue, retry: () => this.load() }) }
            else if (this.wallet) { this.content() }
            else { loading({}) }
          }.width('100%').padding({ left: 19, right: 19, top: 8, bottom: reach() }).alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }.width('100%').height('100%')
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'renew' && this.quote) {
          ConfirmSheet({ title: '确认积分续期', label: '确认续期', danger: false, busy: this.busy,
            description: '将从本账号扣除最多 ' + this.quote.max_points + ' 积分，延长 ' + this.quote.days + ' 天会员有效期。',
            confirm: () => this.confirm() })
        } else if (r.panel === 'checkin' && r.profile) {
          Verification({ scene: 'checkin', api: r.publicSite(r.profile.origin, r.profile.localCA), cancel: () => { r.panel = ''; },
            accepted: (proof: CaptchaProof) => { r.panel = ''; this.claim('checkin', proof); } })
        }
      }
    }.width('100%').height('100%')
  }
}

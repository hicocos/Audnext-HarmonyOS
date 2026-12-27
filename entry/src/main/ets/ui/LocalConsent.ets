import { r } from '../model/Reader';
import { explain } from '../core/Site';
import { alpha, glyph } from './Theme';
import { ReaderSheet } from './Drawer';

@Builder
export function unencrypted() {
  Text('未加密').fontSize(12).fontWeight(600).fontColor(r.p.orange)
    .padding({ left: 8, right: 8, top: 3, bottom: 3 }).backgroundColor(alpha(r.p.orange, 0.12)).borderRadius(14)
}

@ComponentV2
export struct LocalConsent {
  @Param @Require origin: string;
  @Param @Require candidate: string;
  @Local accepted: boolean = false;
  @Local error: string = '';

  @Monitor('origin', 'candidate')
  reset(): void {
    this.accepted = false;
    this.error = '';
  }

  private proceed(): void {
    if (!this.candidate || !this.accepted) return;
    try {
      r.approveLocal(this.origin, this.candidate);
    } catch (e) {
      this.accepted = false;
      this.error = explain(e as Error);
    }
  }

  build() {
    ReaderSheet({ title: '此连接未加密', dismiss: () => r.cancelLocal() }) {
      Column({ space: 13 }) {
        Row({ space: 9 }) {
          glyph({ icon: $r('app.media.ic_shield'), size: 23, color: r.p.danger })
          Text(this.origin).layoutWeight(1).fontSize(16).fontWeight(600).fontColor(r.p.ink)
        }.width('100%')
        Text('HTTP 会明文传输密码、登录凭据和收听记录，同一网络中的其他人可能截获或篡改这些内容。')
          .fontSize(15).lineHeight(23).fontColor(r.p.ink)
        if (this.candidate) {
          Text(r.localRemember ? '本次 Wi-Fi 连接期间，重新打开应用无需再次确认。断开重连、换网或重启手机后需重新确认。' :
            '本次确认仅在当前网络和应用运行期间有效。').fontColor(r.p.muted).fontSize(14).lineHeight(22)
          Row({ space: 10 }) {
            Checkbox().select(this.accepted).selectedColor(r.p.primary)
              .onChange((value: boolean) => { this.accepted = value; }).accessibilityText('我已了解风险')
            Text('我已了解风险，允许在当前网络连接此站点').fontSize(15).fontColor(r.p.ink).layoutWeight(1)
              .onClick(() => { this.accepted = !this.accepted; })
          }.width('100%').constraintSize({ minHeight: 50 })
        } else {
          Text('请连接可信的 Wi-Fi 或有线网络后再试。').fontSize(15).fontColor(r.p.danger)
        }
        if (this.error) { Text(this.error).fontSize(14).fontColor(r.p.danger) }
        Row({ space: 12 }) {
          Button('取消').layoutWeight(1).height(46).backgroundColor(r.p.light).fontColor(r.p.ink)
            .onClick(() => r.cancelLocal())
          Button('继续连接').layoutWeight(1).height(46).enabled(this.accepted && !!this.candidate)
            .backgroundColor(this.accepted && this.candidate ? r.p.primary : r.p.selected)
            .fontColor(this.accepted && this.candidate ? r.p.onPrimary : r.p.muted).onClick(() => this.proceed())
        }.width('100%')
      }.alignItems(HorizontalAlign.Start).width('100%')
    }
  }
}

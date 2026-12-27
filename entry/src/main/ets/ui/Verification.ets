import { webview } from '@kit.ArkWeb';
import { CaptchaProof, explain, PublicSite } from '../core/Site';
import { readProof, verificationPage } from '../core/Verification';
import { decode } from '../platform/Network';
import { r } from '../model/Reader';
import { action, caption } from './Theme';

@ComponentV2
export struct Verification {
  @Param @Require api: PublicSite;
  @Param scene: string = 'login';
  @Event cancel: () => void = () => {};
  @Event accepted: (proof: CaptchaProof) => void = () => {};
  @Local html: string = '';
  @Local error: string = '';
  private controller: webview.WebviewController = new webview.WebviewController();
  private timer: number = -1;
  private attempts: number = 0;
  private stopped: boolean = false;

  aboutToAppear(): void {
    this.prepare();
  }

  aboutToDisappear(): void {
    this.stopped = true;
    clearTimeout(this.timer);
    try { this.controller.stop(); } catch {}
  }

  async prepare(): Promise<void> {
    this.error = '';
    this.html = '';
    this.attempts = 0;
    try {
      const template = await r.context!.resourceManager.getRawFileContent('geetest.html');
      this.html = await verificationPage(this.api, this.scene, decode(template));
    } catch (e) {
      this.error = explain(e as Error);
    }
  }

  async poll(): Promise<void> {
    if (this.stopped) return;
    try {
      const raw = await this.controller.runJavaScript('JSON.stringify(window.proof || null)');
      if (this.stopped) return;
      const result = raw.startsWith('"\\"') || raw.startsWith('"{') ? JSON.parse(raw) as string : raw;
      if (result === '"closed"' || result === 'closed') {
        this.cancel();
        return;
      }
      const proof = readProof(result);
      if (proof) {
        this.accepted(proof);
        return;
      }
      if (++this.attempts > 480) throw new Error('验证超时，请重试');
      this.timer = setTimeout(() => this.poll(), 250);
    } catch (e) {
      this.error = explain(e as Error);
    }
  }

  build() {
    Stack() {
      Column().width("100%").height("100%").hitTestBehavior(HitTestMode.Block)
      Column() {
        Row() {
          Text('人机验证').fontSize(18).fontWeight(FontWeight.Bold).fontColor(r.p.ink).layoutWeight(1)
          action({ icon: $r('app.media.ic_close'), label: '取消验证', color: r.p.ink, tap: () => this.cancel() })
        }.width('100%').padding({ left: 18, right: 6, top: 4 })
        if (this.error) {
          Column({ space: 14 }) {
            caption({ text: this.error, color: r.p.danger })
            Button('重试').backgroundColor(r.p.primary).fontColor(r.p.onPrimary).onClick(() => this.prepare())
          }.padding(24)
        } else if (this.html) {
          Web({ src: 'about:blank', controller: this.controller, incognitoMode: true })
            .javaScriptAccess(true).domStorageAccess(false).fileAccess(false)
            .mixedMode(MixedMode.None).width('100%').height(Math.min(425, r.height * 0.68))
            .onControllerAttached(() => {
              this.controller.loadData(this.html, 'text/html', 'UTF-8', this.api.origin + '/');
              this.timer = setTimeout(() => this.poll(), 500);
            })
            .onLoadIntercept((event) => {
              const req = event.data;
              return req.isMainFrame() && req.isRedirect();
            })
        } else {
          LoadingProgress().color(r.p.primary).width(32).height(32).margin(32)
        }
      }.width('94%').constraintSize({ maxWidth: 500 }).borderRadius(22).backgroundColor(r.p.surface).clip(true)
    }.width('100%').height('100%').backgroundColor('#72000000')
  }
}

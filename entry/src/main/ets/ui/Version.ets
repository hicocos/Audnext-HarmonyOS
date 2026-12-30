import { BUILD_NUMBER, PROJECT, VERSION } from '../core/Release';
import { humanBytes } from '../core/Downloads';
import { Cancellation } from '../core/Cancel';
import { explain } from '../core/Site';
import { downloadUpdate } from '../platform/Updates';
import { exportFile } from '../platform/Documents';
import { r } from '../model/Reader';
import { link } from './Common';
import { ReaderSheet } from './Drawer';
import { caption, glyph } from './Theme';

interface VersionRow {
  version: string;
  date: string;
  changes: string[];
}

const versions: VersionRow[] = [
  { version: '0.0.3', date: '2026-12-30', changes: [
    '在支持的站点，前台浏览计入当前在线，实际播放计入正在收听。锁屏听书也能识别。',
    '暂停或停止时更新状态。没有播放时退到后台将停止定时上报，恢复联网后只发送当前状态。'
  ] },
  { version: '0.0.2', date: '2026-12-28', changes: [
    '液态玻璃使用昼夜海湾与灯塔插画。首页可左右滑动换书，点「继续收听」才播放。',
    '专辑和播放器保留封面原图比例，背景与底栏随封面换色。外观可选网格、点阵或波纹，可关闭声音光效。',
    '可信 Wi-Fi 或有线网络可手动连接局域网 HTTP 站点。HTTP 会明文传输密码和登录凭据，请优先使用 HTTPS。',
    '私有 HTTPS 站点可导入 CA。最近账号可移除，会员到期时支持登录前积分续期。',
    '书架、专辑、收听历史、消息和设置支持横滑。找书排序和播放偏好按账号保存，首页和封面可复用近期缓存。',
    '收藏和书单切集前核对站点状态。目录长按可循环本章，书签可组合筛选、勾选并导出笔记。',
    '片头片尾离线修改可补传。听完整本后核对进度回执，再同步听完标记。',
    '平板专辑可分栏查看简介和目录。半折时可按折痕位置分开封面与播放控件。',
    '新增长短两款桌面服务卡片、系统播放列表和通知设置。应用内可下载并校验新版未签名 HAP。'
  ] },
  { version: '0.0.1', date: '2026-12-28', changes: [
    '首次公开发布，支持连接 Audnext 站点、找书、管理书架和书单。',
    '原生播放器支持连播、倍速、定时、音效、字幕跟读和片段复听。',
    '可收藏专辑和单集，写书签，下载已授权的书籍，并在多台设备间同步收听进度。'
  ] }
];

export function visit(url: string): void {
  r.context?.openLink(url).catch(() => r.message('无法打开链接，请检查浏览器'));
}

@Builder
export function changeLog() {
  ReaderSheet({ title: '更新日志' }) {
    ForEach(versions, (item: VersionRow) => {
      Column({ space: 8 }) {
        Row({ space: 9 }) {
          Text(item.version).fontSize(19).fontWeight(700).fontColor(r.p.ink)
          if (item.version === VERSION) {
            Text('当前版本').fontSize(12).fontColor(r.p.primary).fontWeight(500).backgroundColor(r.p.selected)
              .padding({ left: 9, right: 9, top: 2, bottom: 2 }).borderRadius(12)
          }
          Blank()
          caption({ text: item.date, size: 13, color: r.p.muted })
          glyph({ icon: $r('app.media.ic_open_in_new'), color: r.p.muted, size: 16 })
        }.width('100%').constraintSize({ minHeight: 48 }).accessibilityGroup(true)
          .onClick(() => visit(PROJECT + '/releases/tag/' + item.version))
        ForEach(item.changes, (text: string) => {
          Row({ space: 9 }) {
            Text('•').fontSize(16).fontWeight(700).fontColor(r.p.primary).lineHeight(23).accessibilityLevel('no')
            Text(text).fontSize(15).lineHeight(23).fontColor(r.p.ink).layoutWeight(1)
          }.width('100%').alignItems(VerticalAlign.Top)
        }, (text: string) => text)
        Divider().color(r.p.hairline).strokeWidth(0.5).margin({ top: 9, bottom: 8 })
      }.width('100%')
    }, (item: VersionRow) => item.version)
    link({ label: '在 GitHub 查看全部版本', tap: () => visit(PROJECT + '/releases') })
  }
}

@ComponentV2
export struct UpdateSheet {
  @Local received: number = 0;
  @Local busy: boolean = false;
  @Local verified: boolean = false;
  @Local saving: boolean = false;
  @Local issue: string = '';
  @Local saved: boolean = false;
  private signal = new Cancellation();
  private bytes?: ArrayBuffer;

  aboutToDisappear(): void {
    this.signal.cancel();
    this.bytes = undefined;
  }

  private async start(): Promise<void> {
    const context = r.context;
    const info = r.releaseInfo;
    if (!info?.asset || !context || this.busy || this.saving || this.verified) return;
    this.busy = true;
    this.received = 0;
    this.issue = '';
    const signal = new Cancellation();
    this.signal = signal;
    const size = info.asset.size;
    try {
      const data = await downloadUpdate(context.cacheDir, info, signal, (value: number) => {
        if (!signal.stopped && (value === size || value - this.received >= size / 100)) this.received = value;
      });
      if (signal.stopped || r.releaseInfo !== info) return;
      this.bytes = data;
      this.verified = true;
    } catch (e) {
      if (!signal.stopped) this.issue = explain(e as Error);
    } finally {
      this.busy = false;
    }
  }

  private async save(): Promise<void> {
    const context = r.context;
    const asset = r.releaseInfo?.asset;
    if (!context || !asset || !this.bytes || this.saving || !this.verified) return;
    this.saving = true;
    r.savingUpdate = true;
    this.issue = '';
    try {
      this.saved = await exportFile(context, asset.name, this.bytes, () => !this.signal.stopped);
      if (this.saved) r.message('HAP 已保存，请使用 DevEco Studio 签名');
    } catch {
      this.issue = '保存失败，请选择有足够空间的目录';
    } finally {
      this.saving = false;
      r.savingUpdate = false;
    }
  }

  private dismiss(): void {
    if (this.saving) return;
    this.signal.cancel();
    r.later();
  }

  build() {
    ReaderSheet({ title: '发现新版本 ' + r.release, dismiss: () => this.dismiss() }) {
      Column({ space: 11 }) {
        caption({ text: '当前版本 ' + VERSION + ' (' + BUILD_NUMBER + ')' +
          (r.releaseInfo?.asset ? '   ·   ' + humanBytes(r.releaseInfo.asset.size) : ''), color: r.p.muted })
        if (r.releaseInfo?.notes) {
          Scroll() {
            Text(r.releaseInfo.notes).fontColor(r.p.ink).fontSize(15).lineHeight(23).width('100%')
              .copyOption(CopyOptions.InApp)
          }.width('100%').constraintSize({ maxHeight: Math.max(100, r.height * 0.27) }).scrollBar(BarState.Auto)
        }
        if (r.releaseInfo?.asset) {
          Text('公开包未签名。保存后请用 DevEco Studio 签名，覆盖升级需沿用原签名。')
            .fontColor(r.p.muted).fontSize(14).lineHeight(21)
          if (this.busy) {
            Progress({ value: this.received, total: r.releaseInfo.asset.size }).width('100%').color(r.p.primary)
            caption({ text: this.received === r.releaseInfo.asset.size ? '正在校验…' :
              humanBytes(this.received) + ' / ' + humanBytes(r.releaseInfo.asset.size), color: r.p.primary })
          }
          if (this.verified) {
            caption({ text: (this.saved ? '已保存 · ' : '') + 'SHA-256、应用标识和版本校验通过', color: r.p.primary })
          }
        }
        if (this.issue) {
          Text(this.issue).fontColor(r.p.danger).fontSize(14).lineHeight(21)
        }
        Row({ space: 14 }) {
          link({ label: '发行说明', tap: () => visit(PROJECT + '/releases/tag/' + r.release) })
          link({ label: '签名说明', tap: () => visit(PROJECT + '/blob/main/docs/build.md') })
        }
        Row({ space: 12 }) {
          Button(this.busy ? '取消下载' : this.saved ? '完成' : '稍后').layoutWeight(1).height(46)
            .backgroundColor(r.p.light).fontColor(r.p.ink).enabled(!this.saving).onClick(() => this.dismiss())
          if (r.releaseInfo?.asset) {
            Button(this.saving ? '保存中…' : this.verified ? '保存 HAP' : this.busy ? '下载中…' : '下载更新')
              .layoutWeight(1).height(46).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
              .enabled(!this.saving && !this.busy).onClick(() => {
                if (this.verified) this.save();
                else this.start();
              })
          } else {
            Button('查看更新').layoutWeight(1).height(46).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
              .onClick(() => visit(PROJECT + '/releases/latest'))
          }
        }.width('100%').margin({ top: 6 })
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
}

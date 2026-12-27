import { BUILD_NUMBER, PROJECT, VERSION } from '../core/Release';
import { r } from '../model/Reader';
import { caption, Glass, glyph, pill } from './Theme';
import { header, link, reach, switchRow } from './Common';
import { ReaderSheet } from './Drawer';

import { changeLog, UpdateSheet, visit } from './Version';
import { HelpSheet } from './Help';
import { humanBytes } from '../core/Downloads';

@Builder
function topic(title: string, content: string) {
  Column({ space: 6 }) {
    Text(title).fontSize(16).fontColor(r.p.ink).fontWeight(600)
    Text(content).fontSize(15).fontColor(r.p.muted).lineHeight(23).copyOption(CopyOptions.InApp)
  }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 9, bottom: 9 })
}

@ComponentV2
export struct AboutPage {
  @Builder
  row(icon: Resource, label: string, tap: () => void, external: boolean = false) {
    Row({ space: 15 }) {
      glyph({ icon: icon, color: r.p.muted })
      Text(label).fontColor(r.p.ink).fontSize(16).fontWeight(500).layoutWeight(1)
      glyph({ icon: external ? $r('app.media.ic_open_in_new') : $r('app.media.ic_chevron_right'),
        color: r.p.muted, size: 20 })
    }.width('100%').padding({ left: 17, right: 17, top: 10, bottom: 10 })
      .constraintSize({ minHeight: 59 }).accessibilityGroup(true).onClick(tap)
  }

  @Builder
  rule() {
    Divider().strokeWidth(0.5).color(r.p.hairline).padding({ left: 57 })
  }

  build() {
    Column() {
      header({ title: '关于 Audnext' })
      Scroll() {
        Column({ space: 16 }) {
          Column() {
            Stack() {
              Image($r('app.media.brand')).width(79).height(79).draggable(false)
            }.width(92).height(92).attributeModifier(new Glass(r.p, 24))
            Text('Audnext').fontSize(27).fontWeight(600).letterSpacing(-0.7).fontColor(r.p.word)
              .margin({ top: 10, bottom: 3 })
            caption({ text: '版本 ' + VERSION + ' (' + BUILD_NUMBER + ')', color: r.p.muted })
            Row({ space: 9 }) {
              pill({ text: r.checking ? '检查中' : '检查更新', icon: $r('app.media.ic_update'), p: r.p, tap: () => r.check() })
              if (r.release) {
                link({ label: r.updateStatus, tap: () => { r.panel = 'newRelease'; } })
              } else if (r.updateStatus && !r.checking) {
                caption({ text: r.updateStatus, color: r.p.muted, size: 13 })
              }
            }.margin({ top: 16 })
          }.width('100%')
          if (r.release && r.releaseInfo) {
            Column({ space: 8 }) {
              Row({ space: 10 }) {
                Text('新版本 ' + r.release).fontColor(r.p.ink).fontSize(17).fontWeight(700).layoutWeight(1)
                if (r.releaseInfo.asset) {
                  caption({ text: humanBytes(r.releaseInfo.asset.size), color: r.p.muted })
                }
              }.width('100%')
              if (r.releaseInfo.notes) {
                Text(r.releaseInfo.notes).fontColor(r.p.muted).fontSize(14).lineHeight(21).maxLines(4)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              link({ label: r.releaseInfo.asset ? '查看并下载更新' : '查看发行说明', tap: () => { r.panel = 'newRelease'; } })
            }.alignItems(HorizontalAlign.Start).padding(17).width('100%').attributeModifier(new Glass(r.p, 22, r.p.selected))
          }
          Column() {
            this.row($r('app.media.ic_waving_hand'), '使用帮助', () => { r.panel = 'help'; })
            this.rule()
            this.row($r('app.media.ic_history'), '更新日志', () => { r.panel = 'changelog'; })
            this.rule()
            this.row($r('app.media.ic_code'), '项目主页', () => visit(PROJECT), true)
            this.rule()
            this.row($r('app.media.ic_campaign'), '问题反馈', () => visit(PROJECT + '/issues'), true)
          }.width('100%').attributeModifier(new Glass(r.p, 22))
          Column() {
            switchRow({ title: '启动时检查更新', checked: r.prefs.updates, toggle: (v: boolean) =>
              r.settings(p => { p.updates = v; }), note: '启动或回到前台时从 GitHub 检查，每 6 小时最多一次' })
          }.width('100%').padding({ left: 12, right: 12, top: 5, bottom: 5 }).attributeModifier(new Glass(r.p, 22))
          if (r.profile?.site.help || r.profile?.site.contact) {
            Column() {
              this.row($r('app.media.ic_support_agent'), '站点帮助', () => { r.panel = 'siteHelp'; })
            }.width('100%').attributeModifier(new Glass(r.p, 22))
          }
          Column() {
            this.row($r('app.media.ic_dns'), 'Audnext 服务端', () => visit('https://github.com/hicocos/Audnext'), true)
            this.rule()
            this.row($r('app.media.ic_description'), '开源许可', () => { r.panel = 'licenses'; })
            this.rule()
            this.row($r('app.media.ic_shield'), '隐私说明', () => { r.panel = 'privacy'; })
          }.width('100%').attributeModifier(new Glass(r.p, 22))
        }.width('100%').padding({ left: 19, right: 19, top: 15, bottom: r.profile ? reach() : r.bottom + 24 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').constraintSize({ maxWidth: 580 }).height('100%')
  }
}

@Builder
export function aboutDialog() {
  if (r.panel === 'newRelease' && r.release) {
    UpdateSheet()
  } else if (r.panel === 'help') {
    HelpSheet()
  } else if (r.panel === 'changelog') {
    changeLog()
  } else if (r.panel === 'licenses') {
    ReaderSheet({ title: '开源许可' }) {
      topic('Audnext HarmonyOS', '本客户端采用 GNU Affero General Public License v3.0。应用品牌与安卓端一致，海湾和潮汐插画来自 Audnext 桌面端 0.3。')
      link({ label: '查看 AGPL-3.0 全文', tap: () => visit(PROJECT + '/blob/main/LICENSE') })
      topic('Kubai Icons', '图标由 Kubai Icons 绘制，© 2026 Kubai087。')
      link({ label: '查看图标许可', tap: () => visit(PROJECT + '/blob/main/entry/src/main/resources/rawfile/kubai-icons.txt') })
    }
  } else if (r.panel === 'siteHelp' && r.profile) {
    ReaderSheet({ title: '站点帮助' }) {
      topic(r.profile.site.name, [r.profile.site.help ?? '', r.profile.site.contact ?? ''].join('\n').trim())
    }
  } else if (r.panel === 'privacy') {
    ReaderSheet({ title: '隐私说明' }) {
      topic('站点与账号', '账号、书架、播放位置、实际听时、书签和主动发送的反馈由你连接的站点处理。密码仅用于所选站点的账号操作，登录凭据保存在系统安全存储中。导入的 CA 只用于所选 HTTPS 站点，不改变系统信任设置。')
      topic('局域网 HTTP', '手动确认后才允许通过指定网络连接私有 IP。密码、登录凭据和书籍内容都可能被同网人员看到。可在「服务器与账号」暂停连接。')
      topic('保存在设备上', '本机按站点、账号和设备区分收听记录。退出后会移除登录凭据，尚未确认的进度仍保留在本机。删除应用数据也会删除这些记录。')
      topic('书库缓存与导出', '最近入库、书库统计和部分封面会缓存在本机的加密数据库中。可在应用设置的网络栏目清除封面。导出的笔记和个人记录是明文文件，请妥善保管。')
      topic('播放显示', '音量光效只读取当前播放器的输出幅度，不使用麦克风。系统播控和桌面卡片可显示书名与封面，应用设置的工具栏目可隐藏桌面卡片内容。')
      topic('其他服务', '站点要求人机验证时会加载极验。新安装默认开启启动检查，可随时关闭。手动或开启启动检查时，应用向 GitHub 请求公开版本信息。下载更新时会访问 GitHub 文件服务，不携带站点凭据。')
      link({ label: '详细说明', tap: () => visit(PROJECT + '/blob/main/PRIVACY.md') })
    }
  }
}

import { BUILD_NUMBER, PROJECT, VERSION } from '../core/Release';
import { r } from '../model/Reader';
import { caption, Glass, glyph, pill } from './Theme';
import { header, link, reach, switchRow } from './Common';
import { ReaderSheet } from './Drawer';

function visit(url: string): void {
  r.context?.openLink(url).catch(() => r.message('无法打开链接，请检查浏览器'));
}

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
                link({ label: r.updateStatus, tap: () => visit(PROJECT + '/releases/latest') })
              } else if (r.updateStatus && !r.checking) {
                caption({ text: r.updateStatus, color: r.p.muted, size: 13 })
              }
            }.margin({ top: 16 })
          }.width('100%')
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
    ReaderSheet({ title: '发现新版本 ' + r.release, dismiss: () => r.later() }) {
      Text('当前版本 ' + VERSION + '。可在 GitHub 查看更新内容、发行文件和安装说明。')
        .width('100%').lineHeight(23).fontSize(15).fontColor(r.p.muted)
      Row({ space: 12 }) {
        Button('稍后').layoutWeight(1).height(46).backgroundColor(r.p.light).fontColor(r.p.ink)
          .onClick(() => r.later())
        Button('查看更新').layoutWeight(1).height(46).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
          .onClick(() => {
            r.later();
            visit(PROJECT + '/releases/latest');
          })
      }.width('100%').margin({ top: 20 })
    }
  } else if (r.panel === 'help') {
    ReaderSheet({ title: '使用帮助' }) {
      topic('连接站点', '输入管理员提供的 HTTPS 站点地址，或扫描只含站点地址的二维码。通过站点检查后，使用已有账号登录。')
      topic('继续收听', '轻点底部中间的封面可续播。长按或上滑只打开播放器。点章节名称打开目录，拖动进度条可定位到本章中的任意位置。')
      topic('快速操作', '双击封面左侧快退，右侧快进，中间暂停或继续。长按封面可以在当前位置写笔记。')
      topic('切换设备', '暂停后到「我的 → 进度同步」查看回执。记录未确认时，请保留本机数据。若两台设备同时推进，可在这里选择续听位置。')
      topic('无法播放', '先在「我的 → 连接检查」检查账号和站点权限。遇到不兼容的音频，可在播放器的「更多操作」中切换播放来源。')
    }
  } else if (r.panel === 'changelog') {
    ReaderSheet({ title: '更新日志' }) {
      topic('0.0.1 · 首个公开版本', '支持连接 Audnext 站点、找书、管理书架与书单。原生播放器支持跨集续听、倍速、定时、片段复听、字幕跟读和跨设备同步。')
      link({ label: '查看发布记录', tap: () => visit(PROJECT + '/releases') })
    }
  } else if (r.panel === 'licenses') {
    ReaderSheet({ title: '开源许可' }) {
      topic('Audnext HarmonyOS', '本客户端采用 GNU Affero General Public License v3.0。界面使用 Audnext 安卓客户端的品牌和美术资源。')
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
      topic('站点与账号', '账号、书架、播放位置、实际听时、书签和主动发送的反馈由你连接的站点处理。密码仅用于所选站点的账号操作，登录凭据保存在系统安全存储中。')
      topic('保存在设备上', '本机按站点、账号和设备区分收听记录。退出后会移除登录凭据，尚未确认的进度仍保留在本机。删除应用数据也会删除这些记录。')
      topic('其他服务', '站点要求人机验证时会加载极验。手动或开启启动检查时，应用向 GitHub 请求公开版本信息，不携带站点凭据。')
      link({ label: '详细说明', tap: () => visit(PROJECT + '/blob/main/PRIVACY.md') })
    }
  }
}

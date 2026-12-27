import { r } from '../model/Reader';
import { glyph } from './Theme';
import { link } from './Common';
import { ReaderSheet } from './Drawer';

@ComponentV2
export struct HelpSheet {
  @Local expanded: string = '';

  @Builder
  question(name: string, answer: string) {
    Column({ space: 8 }) {
      Row() {
        Text(name).fontColor(r.p.ink).fontWeight(500).fontSize(16).layoutWeight(1)
        glyph({ icon: this.expanded === name ? $r('app.media.ic_expand_less') : $r('app.media.ic_expand_more'),
          color: r.p.muted, size: 21 })
      }.width('100%')
      if (this.expanded === name) {
        Text(answer).fontSize(15).lineHeight(23).fontColor(r.p.muted).copyOption(CopyOptions.InApp)
          .width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 13, bottom: 13 }).accessibilityGroup(true)
      .onClick(() => { this.expanded = this.expanded === name ? '' : name; })
  }

  build() {
    ReaderSheet({ title: '使用帮助' }) {
      this.question('连接站点', '输入管理员提供的站点地址，或扫码连接 HTTPS 站点。扫码页也可从相册选择二维码。省略协议时使用 HTTPS。证书错误时请先核对站点地址和手机时间。私有站点可点「私有站点 CA」导入管理员提供的 PEM 或 DER 证书，所选证书仅用于该 HTTPS 站点。')
      this.question('局域网 HTTP', '请优先使用 HTTPS。仅在可信的 Wi-Fi 或有线网络中，手动输入私有地址和端口，例如 http://192.168.1.20:8080。HTTP 会明文传输密码和登录凭据。\n\n同一次 Wi-Fi 连接中，地址和端口不变时可复用授权。断开重连、换网、重启、无法核对网络或手动暂停后需重新确认。有线网络仅在应用进程内有效。可在「服务器与账号」暂停或恢复。')
      this.question('绑定与续期', '请先用用户名和密码登录。站点提示首次绑定 Telegram 时，输入机器人提供的 12 位绑定码，整串粘贴时可带空格或短横线。会员已到期时可查看本站积分，核对天数和扣分上限后再确认续期。')
      this.question('删除账号记录', '在「我的 → 服务器与账号」或登录页「最近使用」点垃圾桶会清除本机登录凭据。服务器账号、下载和待同步记录仍保留。再次登录请使用原站点和账号。')
      this.question('首页与外观', '液态玻璃主题下，有多本在听时可左右滑动首页横幅。点「继续收听」才会播放。长按快捷方式可选择最多四项。在「应用设置 → 外观」可切换主题、预览玻璃透镜或关闭播放时的声音光效。')
      this.question('播放与跳转', '轻点底栏封面打开播放器，暂停时会续播。长按或上滑只展开。双击大封面的左右侧快退或快进，双击中间暂停或继续。')
      this.question('播放器底栏', '从左到右依次为目录、倍速、定时、音效、书签和更多。「更多 → 本书收听明细」可查看记录或回听片段。')
      this.question('目录与书签', '长按章节可在章首加书签、写笔记或查看本章书签。在播放器的目录中还可以循环本章。拖动进度条靠近书签时可预览笔记。')
      this.question('导出听书笔记', '前往「我的 → 书签汇总」。按书籍、待处理状态和关键词筛选，再点下载图标勾选要导出的笔记。导出文件是明文，请妥善保存。')
      this.question('音效', '点底栏三根竖条切换音效，点「恢复原声」关闭。「快节奏」与「跳过静音」共用一个开关，按账号记在本机。')
      this.question('和其他应用同时播放', '在「我的 → 应用设置 → 播放」开启「被其他应用中断后继续播放」。断开耳机仍会暂停。通话、系统强制中断或其他应用的策略可能影响混播。')
      this.question('播放通知', '在「我的 → 通知设置」查看并允许 Audnext 发送通知。')
      this.question('系统播控与锁屏', '开始收听后下拉控制中心，点媒体卡片控制播放。展开后可查看系统支持的更多操作。在系统「设置 → 通知和状态栏」中检查锁屏显示。实况窗、爱心和当前播放列表的显示由设备和系统版本决定。')
      this.question('桌面组件', '长按桌面图标，在服务卡片中添加「继续收听」。小卡片支持续播和书签，大卡片还能快进、快退。在「应用设置 → 工具」可隐藏书名、章节、封面和进度。')
      this.question('宽屏和折叠屏', '平板上可对照专辑简介浏览目录。进入半折状态时，窗口跨过一条折痕且两侧空间足够，播放控件会移到封面的右侧或下方。应用设置中可单独关闭浏览书库时的侧边播放器。')
      this.question('收藏与书单', '专辑页的爱心收藏整张专辑。长按书封可以加入书单。在书单里调整顺序或连续播放。')
      if (r.profile?.site.collection_tracks) {
        this.question('书单选集', '点书单右上角加号，选择专辑，再勾选整本或单集。可以按标题、集数或范围（例如 5-12）搜索，并核对已选内容。播放器「更多 → 加入书单」只加入当前单集。')
      }
      if (r.profile?.site.track_favorites) {
        this.question('音频收藏', '播放器和系统播放卡片上的爱心都能收藏当前音频。到「书架 → 收藏 → 音频」按专辑或全部连播。')
      }
      this.question('书签与字幕', '长按大封面添加书签。在「更多」选择本机字幕，按句跟读或复听。')
      this.question('清理封面缓存', '在「应用设置 → 网络」里查看并清理当前账号的封面缓存，已下载的音频和续听记录不受影响。')
      this.question('离线收听', '从已获授权的专辑页下载，在下载管理里检查许可和副本。HTTP 连接暂停时，有效的本机副本仍可收听。')
      this.question('收听足迹', '同步日历按当前时区展示账号近 30 天的可见记录。离线补传按提交日期计入。本机记录按播放日期保存，清理它不影响已同步的足迹。')
      this.question('换设备续听', '暂停后到「我的 → 进度同步」查看回执。有冲突时可以选择一个续听位置。记录未确认前请保留本机数据。')
      this.question('更新与安装', '在「关于 Audnext」检查更新。下载并校验公开 HAP 后选择保存位置。公开包需要使用自己的开发证书和设备描述文件签名，升级时请沿用原签名。')
      if (r.profile) {
        link({ label: '打开通知设置', tap: () => r.notifications(false) })
      }
    }
  }
}

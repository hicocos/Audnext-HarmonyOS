import { SectionScroll } from './TabBody';
import { VERSION } from '../core/Release';
import { Download, humanBytes } from '../core/Downloads';
import { Profile } from '../core/Models';
import { r } from '../model/Reader';
import { Artwork } from '../platform/Artwork';
import { action, caption, Glass, glyph } from './Theme';
import { navRow, reach, section, switchRow } from './Common';

@Builder
export function logoutButton() {
  Button('退出当前账号').width('100%').height(49).fontSize(15).fontColor(r.p.danger)
    .backgroundColor(Color.Transparent).border({ width: 1, color: r.p.muted, radius: 26 })
    .margin({ top: 15 }).onClick(() => { r.panel = 'logout'; })
}

@ComponentV2
export struct ProfilePage {
  @Param @Require profile: Profile;
  @Local portrait?: Artwork;
  private ticket = 0;

  aboutToAppear(): void {
    r.readNotifications();
    this.refresh();
  }

  @Computed
  get syncStatus(): string {
    const books = r.books;
    if (books?.conflicts) return books.conflicts + ' 个冲突';
    if (r.syncBusy) return '同步中';
    if (books?.noteIssues || r.finishes.some(row => !!row.issue)) return '有待处理记录';
    const count = r.pending + r.pendingSkips + r.finishes.length + (books?.pendingNotes ?? 0);
    return count ? count + ' 条待同步' : '查看状态';
  }

  @Computed
  get savedSize(): string {
    return humanBytes(r.copies.reduce((sum: number, row: Download) => sum + row.bytes, 0));
  }

  @Monitor('profile')
  refresh(): void {
    const id = this.profile.account.avatar_id;
    const ticket = ++this.ticket;
    if (!id) this.portrait = undefined;
    else r.art?.load('/api/v1/me/avatar/' + id, false).then((image?: Artwork) => {
      if (ticket === this.ticket) this.portrait = image;
    });
  }

  @Builder
  card() {
    Row({ space: 14 }) {
      Stack() {
        if (this.portrait) {
          Image(this.portrait.pixels).objectFit(ImageFit.Cover).width('100%').height('100%')
        } else {
          Text(this.profile.account.username.slice(0, 1).toUpperCase())
            .fontColor(r.p.onPrimary).fontSize(23).fontWeight(FontWeight.Bold)
        }
      }.width(58).height(58).borderRadius(29).backgroundColor(r.p.primary).clip(true)
        .accessibilityText('设置头像').onClick(() => r.go('avatar'))
      Column({ space: 5 }) {
        Text(this.profile.account.username).maxLines(1).fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor(r.p.dark ? '#C5F5E8' : '#043D33').textOverflow({ overflow: TextOverflow.Ellipsis })
        caption({ text: this.profile.site.name, color: r.p.muted })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      glyph({ icon: $r('app.media.ic_swap_horiz'), color: r.p.primary, size: 24 })
    }.width('100%').padding(20).attributeModifier(new Glass(r.p, 25, r.p.glass ? '' : r.p.selected))
      .onClick(() => r.go('accounts'))
  }

  build() {
    Column() {
      Row() {
        Text('我的').fontColor(r.p.ink).fontSize(24).fontWeight(FontWeight.Bold).layoutWeight(1)
        action({ icon: $r('app.media.ic_settings'), label: '应用设置', color: r.p.ink, tap: () => r.go('settings') })
      }.width('100%').height(61).padding({ left: 19, right: 7 })
      Column() {
        SectionScroll({ index: 4 }) {
          Column() {
            this.card()
            Row().height(11)
            section({ title: '我的收听' })
            Column() {
              navRow({ icon: $r('app.media.ic_history'), name: '收听历史', tap: () => r.go('history') })
              navRow({ icon: $r('app.media.ic_bar_chart'), name: '听书统计', tap: () => r.go('stats') })
              navRow({ icon: $r('app.media.ic_calendar_month'), name: '收听足迹', tap: () => r.go('journal'),
                detail: r.books?.dailyGoal ? '目标 ' + r.books.dailyGoal + ' 分钟' : '' })
              navRow({ icon: $r('app.media.ic_bookmarks'), name: '书签汇总', tap: () => r.go('marks') })
              navRow({ icon: $r('app.media.ic_sync'), name: '进度同步', tap: () => r.go('sync'),
                detail: this.syncStatus })
              if (r.showDownloads) {
                navRow({ icon: r.mayDownload ? $r('app.media.ic_download') : $r('app.media.ic_offline_pin'),
                  name: r.mayDownload ? '离线下载' : '本机副本', detail: this.savedSize, tap: () => r.go('downloads') })
              }
            }.width('100%').padding({ top: 12, bottom: 12, left: 8, right: 8 }).backgroundColor(r.p.card).borderRadius(21)
            section({ title: '账号与设备' })
            Column() {
              navRow({ icon: $r('app.media.ic_dns'), name: '服务器与账号', tap: () => r.go('accounts'), detail: this.profile.site.name })
              navRow({ icon: $r('app.media.ic_network_check'), name: '连接检查', tap: () => r.go('connection') })
              navRow({ icon: $r('app.media.ic_devices_other'), name: '设备管理', tap: () => r.go('devices'),
                detail: '上限 ' + (this.profile.account.limits?.device_limit ?? 1) + ' 台' })
              navRow({ icon: $r('app.media.ic_shield'), name: '账号安全', tap: () => r.go('security') })
              navRow({ icon: $r('app.media.ic_loyalty'), name: '积分与会员', tap: () => r.go('points') })
            }.width('100%').padding(8).backgroundColor(r.p.card).borderRadius(21)
            section({ title: '应用' })
            Column() {
              navRow({ icon: $r('app.media.ic_tune'), name: '播放与外观', tap: () => r.go('settings') })
              navRow({ icon: $r('app.media.ic_notifications'), name: '消息中心', tap: () => r.go('messages'),
                detail: r.books?.inbox.unread ? r.books!.inbox.unread + ' 条未读' : '' })
              navRow({ icon: $r('app.media.ic_notifications_active'), name: '通知设置', tap: () => r.notifications(),
                detail: r.notificationsEnabled ? '已开启' : '已关闭' })
              navRow({ icon: $r('app.media.ic_feedback'), name: '意见反馈', tap: () => r.go('feedback') })
            }.width('100%').padding(8).backgroundColor(r.p.card).borderRadius(21)
            section({ title: '关于' })
            Column() {
              navRow({ icon: $r('app.media.ic_info'), name: '关于 Audnext', tap: () => r.go('about'),
                detail: r.release ? '新版本 ' + r.release : '版本 ' + VERSION })
              switchRow({ title: '启动时检查更新', checked: r.prefs.updates,
                toggle: (v: boolean) => r.settings(p => { p.updates = v; }) })
            }.width('100%').padding(8).backgroundColor(r.p.card).borderRadius(21)
            logoutButton()
          }.width('100%').padding({ left: 19, right: 19, bottom: reach() })
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
}

import { AvatarPage } from './Avatar';
import { DownloadCenter } from './DownloadCenter';
import { CaptionsPage } from './Captions';
import { FeedbackPage } from './Feedback';
import { MessagesPage } from './Messages';
import { MembershipPage } from './Membership';
import { SecurityPage, EmailPage, ExportPage } from './Security';
import { AccountsPage, DevicesPage, ConnectionPage } from './Accounts';
import { ReportsPage } from './Reports';
import { ActivityPage, HistoryPage } from './History';
import { SyncPage } from './SyncPage';
import { BookmarksPage } from './Bookmarks';
import { CollectionPage } from './Lists';
import { AboutPage } from './About';
import { SettingsPage } from './Settings';
import { DetailPage } from './Detail';
import { r, Route } from '../model/Reader';
import { FindPage } from './Find';
import { Backdrop } from './Theme';
import { header, hint } from './Common';

@ComponentV2
export struct RoutePage {
  @Param @Require route: Route;

  build() {
    Stack() {
      Column().width("100%").height("100%").hitTestBehavior(HitTestMode.Block)
      Backdrop({ p: r.p, active: !r.expanded && r.routes[r.routes.length - 1]?.key === this.route.key })
      Column() {
        if ((this.route.name === 'find' || this.route.name === 'entity') && r.books) {
          FindPage({ data: r.books, route: this.route })
        } else if (this.route.name === 'detail' && r.books) {
          DetailPage({ item: this.route.arg, data: r.books, generation: r.foregroundId, shared: this.route.shared })
        } else if (this.route.name === 'settings') {
          SettingsPage({ start: this.route.arg === 'playback' ? 1 : this.route.arg === 'tools' ? 2 : this.route.arg === 'network' ? 3 : 0 })
        } else if (this.route.name === 'about') {
          AboutPage()
        } else if (this.route.name === 'marks' && r.books) {
          BookmarksPage({ route: this.route, data: r.books })
        } else if (this.route.name === 'sync' && r.books) {
          SyncPage({ data: r.books, route: this.route, signal: r.syncSignal })
        } else if (this.route.name === 'history' && r.books) {
          HistoryPage({ data: r.books })
        } else if (this.route.name === 'activity' && r.books) {
          ActivityPage({ route: this.route })
        } else if (['journal', 'calendar', 'stats'].includes(this.route.name) && r.books) {
          ReportsPage({ route: this.route, signal: r.syncSignal })
        } else if (this.route.name === 'accounts' && r.profile) {
          AccountsPage({ route: this.route, profile: r.profile })
        } else if (this.route.name === 'avatar' && r.profile) {
          AvatarPage({ route: this.route, profile: r.profile })
        } else if (this.route.name === 'connection' && r.profile) {
          ConnectionPage({ route: this.route, profile: r.profile })
        } else if (this.route.name === 'devices' && r.profile) {
          DevicesPage({ route: this.route })
        } else if (this.route.name === 'security' && r.profile) {
          SecurityPage({ route: this.route })
        } else if (this.route.name === 'email' && r.profile) {
          EmailPage({ route: this.route })
        } else if (this.route.name === 'export' && r.profile) {
          ExportPage({ route: this.route })
        } else if (this.route.name === 'points' && r.profile) {
          MembershipPage({ route: this.route })
        } else if (this.route.name === 'messages' && r.books) {
          MessagesPage({ data: r.books, route: this.route, generation: r.foregroundId })
        } else if (this.route.name === 'feedback' && r.books) {
          FeedbackPage({ route: this.route })
        } else if (this.route.name === 'captions' && r.books) {
          CaptionsPage({ data: r.books, route: this.route, state: r.audio })
        } else if (this.route.name === 'downloads' && r.books) {
          DownloadCenter()
        } else if ((this.route.name === 'collection' || this.route.name === 'audioFavorites') && r.books) {
          CollectionPage({ data: r.books, route: this.route, generation: r.foregroundId })
        } else {
          header({ title: this.route.label || 'Audnext' })
          hint({ title: '页面已失效', message: '请返回后重新打开，或检查当前登录账号。' })
        }
      }.width('100%').height('100%').padding({ top: ['detail', 'collection', 'audioFavorites'].includes(this.route.name) ? 0 : r.top })
    }.width('100%').height('100%')
  }
}

import { patternTouch } from '../ui/GlassPattern';
import { LocalConsent } from '../ui/LocalConsent';
import { downloadDialogs } from '../ui/DownloadCenter';
import { NoteEditor } from '../ui/Bookmarks';
import { ListPicker } from '../ui/Lists';
import { bookDialog } from '../ui/BookActions';
import { aboutDialog } from '../ui/About';
import { settingDialog } from '../ui/Settings';
import { r, Route } from '../model/Reader';
import { Backdrop } from '../ui/Theme';
import { Login } from '../ui/Login';
import { Dock } from '../ui/Dock';
import { ListeningPage } from '../ui/Listening';
import { PlayerPanel, playerPanel } from '../ui/PlayerPanels';
import { HomePage } from '../ui/Home';
import { DiscoverPage } from '../ui/Discover';
import { ProfilePage } from '../ui/Profile';
import { ShelfPage } from '../ui/Shelf';

import { Library } from '../core/Models';
import { RoutePage } from '../ui/Routes';
import { ConfirmSheet, ReaderSheet, option } from '../ui/Drawer';

@Entry
@ComponentV2
struct Index {
  onPageHide(): void { patternTouch.clear(); }

  onBackPress(): boolean {
    return r.back();
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Backdrop({ p: r.p, login: !r.profile, active: !r.routes.length && !r.expanded })
      Row() {
        Stack({ alignContent: Alignment.Bottom }) {
          if (r.profile && r.books) {
            Column() {
              if (r.tab === 1) { DiscoverPage({ data: r.books }) }
              else if (r.tab === 3) { ShelfPage({ data: r.books }) }
              else if (r.tab === 4) { ProfilePage({ profile: r.profile }) }
              else { HomePage({ data: r.books }) }
            }.width('100%').height('100%').padding({ top: r.top })

          } else {
            ForEach([r.loginKey], (_key: number) => {
              Login()
            }, (key: number) => String(key))
          }
          ForEach(r.routes, (route: Route) => {
            RoutePage({ route: route })
              .transition(TransitionEffect.translate({ x: r.p.move ? 48 : 0 }).combine(TransitionEffect.OPACITY)
                .animation({ duration: r.p.move ? 160 : 0, curve: Curve.EaseOut }))
          }, (route: Route) => String(route.key))
          if (r.profile && r.books && !r.panel && r.routes[r.routes.length - 1]?.name !== 'captions') {
            Dock()
          }
        }.layoutWeight(1).height('100%')
        if (r.beside) {
          if (r.foldBeside) { Row().width(r.sideGap) }
          else { Divider().vertical(true).strokeWidth(1).height('100%').color(r.p.hairline) }
          ListeningPage({ state: r.audio, embedded: true }).width(r.sideWidth).height('100%')
        }
      }.width('100%').height('100%')
      if (r.panel === 'library' && r.books) {
        ReaderSheet({ title: '选择书库' }) {
          option({ text: '全部书库', selected: !r.books!.library, choose: () => { r.books?.setLibrary(''); r.panel = ''; } })
          ForEach(r.books.libraries, (lib: Library) => {
            option({ text: lib.name, selected: lib.library_id === r.books?.library, choose: () => {
              r.books?.setLibrary(lib.library_id);
              r.panel = '';
            } })
          }, (lib: Library) => lib.library_id)
        }
      }
      if (r.expanded) {
        ListeningPage({ state: r.audio })
          .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: r.p.move ? 315 : 0, curve: Curve.EaseOut }))
      }
      if ((r.expanded || r.beside || r.panel === 'sound') && playerPanel(r.panel)) {
        PlayerPanel({ state: r.audio, panel: r.panel })
      }
      settingDialog()
      aboutDialog()
      downloadDialogs()
      if (r.panel === 'sharedSite' && r.incoming) {
        ConfirmSheet({ title: r.profile ? '来自另一站点的书籍' : '打开分享的书籍',
          description: '这本书属于 ' + r.incoming.origin + '，请核对站点地址并使用对应账号登录。',
          danger: false, label: r.profile ? '切换站点' : '填写地址',
          dismiss: () => { r.incoming = undefined; r.panel = ''; }, confirm: () => r.run(() => r.acceptSite()) })
      }
      if (r.panel === 'logout' && r.profile) {
        ConfirmSheet({ title: '退出当前账号？', description: '停止播放，保留本机文件和待同步记录。', label: '退出',
          confirm: () => r.run(() => r.leave(true)) })
      }
      bookDialog()
      if (r.panel === 'mark' && r.editingBook && r.editingAt) {
        NoteEditor({ book: r.editingBook, point: r.editingAt, original: r.editingMark })
      }
      if ((r.panel === 'listPicker' || r.panel === 'createList') && r.books) {
        ListPicker({ data: r.books, book: r.editingBook })
      }
      if (r.panel === 'localHttp') {
        LocalConsent({ origin: r.localAddress, candidate: r.localCandidate })
      }
      if (r.busy || r.closing) {
        Stack() {
          LoadingProgress().width(36).height(36).color(r.p.primary).accessibilityText('正在切换账号')
        }.width('100%').height('100%').backgroundColor('#44000000').hitTestBehavior(HitTestMode.Block)
      }
      if (r.toast) {
        Text(r.toast).fontSize(15).fontColor('#FFFFFF').backgroundColor('#F2183E35')
          .padding(16).borderRadius(9).width('93%').constraintSize({ maxWidth: 530 }).margin({ bottom: r.bottom + 92 })
          .hitTestBehavior(HitTestMode.None)
      }
    }.width('100%').height('100%')
      .onTouch((event: TouchEvent) => {
        if (r.p.background === 2 && !patternTouch.down) return;
        const palette = r.expanded ? r.pp : r.p;
        patternTouch.move(event, !!r.profile && !r.panel && palette.clear && !palette.night &&
          palette.move && palette.background !== 2);
      })
      .onAreaChange((_old: Area, area: Area) => {
        r.width = Number(area.width);
        r.height = Number(area.height);
      })
  }
}

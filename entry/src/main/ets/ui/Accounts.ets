import { pasteboard } from '@kit.BasicServicesKit';
import { Book, Device, Page, Profile, Site, ensurePlayable, ownerKey } from '../core/Models';
import { allPages, catalog } from '../core/Library';
import { explain, safeId } from '../core/Site';
import { stamp } from '../core/History';
import { r, Route } from '../model/Reader';
import { action, caption, Glass, glyph, pill } from './Theme';
import { backTitle, failure, link, loading, navRow, reach, section } from './Common';
import { ConfirmSheet, ReaderSheet } from './Drawer';
import { localHttp } from '../core/Lan';
import { unencrypted } from './LocalConsent';

@ComponentV2
export struct AccountsPage {
  @Param @Require profile: Profile;
  @Param @Require route: Route;
  @Local selected?: Profile;

  aboutToAppear(): void { r.readLogins(); }

  private async copy(): Promise<void> {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.profile.origin);
    await pasteboard.getSystemPasteboard().setData(data);
    r.message('站点地址已复制');
  }

  @Builder
  card(value: Profile, current: boolean) {
    Column() {
      Row({ space: 10 }) {
        Column({ space: 5 }) {
          if (localHttp(value.origin)) { unencrypted() }
          if (value.localCA) { caption({ text: '私有站点 CA', color: r.p.primary, size: 12 }) }
          Text(value.site.name).fontSize(17).fontWeight(700).fontColor(r.p.ink)
          caption({ text: value.origin, color: r.p.muted })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        action({ icon: $r('app.media.ic_delete'), label: '移除账号 ' + value.account.username, color: r.p.danger,
          tap: () => { this.selected = value; r.panel = 'removeProfile'; } })
      }.width('100%')
      Row() {
        Text(value.account.username).fontSize(15).fontColor(r.p.ink).layoutWeight(1).maxLines(1)
        if (current) { caption({ text: '当前账号', color: r.p.primary }) }
        else { link({ label: r.signedProfiles.has(ownerKey(value)) ? '切换' : '重新登录',
          tap: () => r.run(() => r.switchTo(value)) }) }
      }.width('100%').height(44)
      if (current && localHttp(value.origin)) {
        if (r.localPaused) { link({ label: '确认连接', tap: () => { r.askLocal(value.origin); } }) }
        else { link({ label: '暂停局域网连接', tap: () => r.pauseLocal() }) }
      }
    }.width('100%').padding({ top: 15, left: 17, right: 14, bottom: 6 })
      .backgroundColor(current ? r.p.selected : r.p.card).borderRadius(20)
  }

  build() {
    Stack() {
      Column() {
        Row() {
          backTitle({ title: '服务器与账号' })
          if (!localHttp(this.profile.origin)) {
            action({ icon: $r('app.media.ic_qr_code_2'), label: '显示站点二维码', color: r.p.ink, tap: () => { r.panel = 'siteCode'; } })
          }
        }.width('100%').padding({ left: 6, right: 8 })
        Scroll() {
          Column({ space: 10 }) {
            ForEach(r.profiles, (v: Profile) => {
              this.card(v, ownerKey(v) === ownerKey(this.profile))
            }, (v: Profile) => ownerKey(v) + '/' + v.updated)
            Button() {
              Row({ space: 7 }) {
                glyph({ icon: $r('app.media.ic_add'), color: r.p.onPrimary, size: 21 })
                Text('添加服务器或账号').fontColor(r.p.onPrimary).fontSize(15).fontWeight(500)
              }
            }.width('100%').height(48).backgroundColor(r.p.primary).onClick(() => r.run(() => r.leave(false)))
            caption({ text: '切换账号将停止播放。', color: r.p.muted })
          }.width('100%').padding({ left: 19, right: 19, top: 10, bottom: reach() })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      }.width('100%').height('100%')
      if (r.routes[r.routes.length - 1]?.key === this.route.key) {
        if (r.panel === 'siteCode' && !localHttp(this.profile.origin)) {
          ReaderSheet({ title: '站点二维码' }) {
            Text(this.profile.site.name).fontSize(18).fontWeight(600).fontColor(r.p.ink)
            Stack() {
              QRCode(this.profile.origin).width(Math.min(r.width * 0.57, 245)).height(Math.min(r.width * 0.57, 245)).color("#FFFFFFFF")
                .backgroundColor('#FF000000').blendMode(BlendMode.DIFFERENCE, BlendApplyType.OFFSCREEN)
                .accessibilityText('扫码添加本站')
            }.backgroundColor('#FFFFFF').padding(35).borderRadius(16).blendMode(BlendMode.SRC_OVER, BlendApplyType.OFFSCREEN).margin(12)
            caption({ text: this.profile.origin, color: r.p.primary })
            Text('仅包含站点地址，登录时仍需使用自己的账号。').fontSize(14).fontColor(r.p.muted).margin(10)
            pill({ text: '复制地址', icon: $r('app.media.ic_copy'), p: r.p, tap: () => r.run(() => this.copy()) })
          }
        } else if (r.panel === 'removeProfile' && this.selected) {
          ConfirmSheet({ title: '删除本机记录？', label: '删除', busy: r.busy, confirm: () => r.remove(this.selected!),
            description: this.selected.site.name + ' · ' + this.selected.account.username + '\n' + this.selected.origin + '\n\n' +
              (ownerKey(this.selected) === ownerKey(this.profile) ? '将停止播放并退出当前账号。' : '') +
              '仅删除本机保存的账号和登录凭据。服务器上的账号、本机下载和待同步记录都会保留。' })
        }
      }
    }.width('100%').height('100%')
  }
}

@ComponentV2
export struct DevicesPage {
  @Param @Require route: Route;
  @Local rows: Device[] = [];
  @Local selected?: Device;
  @Local error: string = '';
  @Local busy: boolean = false;
  @Local saving: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    if (this.busy) return;
    this.error = '';
    this.busy = true;
    try {
      const devices = await allPages<Device>(r.client!, 'devices');
      this.rows = devices.filter((v: Device) => !v.revoked_at);
    } catch (e) { this.error = explain(e as Error); }
    finally { this.busy = false; }
  }

  private async revoke(): Promise<void> {
    const client = r.client;
    if (this.saving || !this.selected || !client || this.selected.device_id === client.deviceId) return;
    this.saving = true;
    try {
      await client.json<Device>('POST', 'devices/' + safeId(this.selected.device_id) + '/revoke');
      if (client !== r.client || r.routes[r.routes.length - 1]?.key !== this.route.key) return;
      if (r.panel === 'revoke') r.panel = '';
      r.message('设备已撤销');
      await this.load();
    } finally { this.saving = false; }
  }

  build() {
    Stack() {
      Column() {
        Row() {
          backTitle({ title: '设备管理' })
          action({ icon: $r('app.media.ic_refresh'), label: '刷新设备列表', color: r.p.ink, tap: () => this.load() })
        }.width('100%').padding({ left: 6, right: 6 })
        if (this.busy) { loading({}) }
        else if (this.error) { failure({ message: this.error, retry: () => this.load() }) }
        else {
          List() {
            ListItem() {
              Text('当前使用 ' + this.rows.length + ' 台设备' +
                (r.profile?.account.limits?.device_limit ? ' · 上限 ' + r.profile!.account.limits.device_limit + ' 台' : ''))
                .fontColor(r.p.muted).fontSize(14).margin({ top: 15, bottom: 15 })
            }
            ForEach(this.rows, (v: Device) => {
              ListItem() {
                Row({ space: 9 }) {
                  Column({ space: 5 }) {
                    Text(v.name || '阅读设备').fontColor(r.p.ink).fontSize(16).fontWeight(500)
                    caption({ text: '登记于 ' + stamp(v.created_at ?? '').slice(0, 10), color: r.p.muted })
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                  if (v.device_id === r.profile?.deviceId) {
                    caption({ text: '本机', color: r.p.primary })
                  } else {
                    link({ label: '撤销', color: r.p.danger, tap: () => { this.selected = v; r.panel = 'revoke'; } })
                  }
                }.width('100%').padding({ top: 11, bottom: 11 })
              }
            }, (d: Device) => d.device_id + '/' + d.name)
            ListItem() { Row().height(reach()) }
          }.width('100%').layoutWeight(1).padding({ left: 19, right: 19 })
        }
      }.width('100%').height('100%')
      if (r.panel === 'revoke' && this.selected && r.routes[r.routes.length - 1]?.key === this.route.key) {
        ConfirmSheet({ title: '撤销授权', description: '「' + (this.selected.name || '阅读设备') + '」将退出当前账号，设备编号也会失效。',
          label: '撤销', busy: this.saving, confirm: () => r.run(() => this.revoke()) })
      }
    }.width('100%').height('100%')
  }
}

interface Result {
  name: string;
  message: string;
  ok: boolean;
}

@ComponentV2
export struct ConnectionPage {
  @Param @Require profile: Profile;
  @Param @Require route: Route;
  @Local results: Result[] = [];
  @Local checking: boolean = false;
  @Local duration: number = -1;

  aboutToAppear(): void {
    this.check();
  }

  private async check(): Promise<void> {
    const client = r.client;
    if (!client || this.checking) return;
    r.readNetwork();
    this.checking = true;
    this.results = [];
    this.duration = -1;
    const start = Date.now();
    const rows: Result[] = [];
    let site = this.profile.site;
    try {
      site = await client.site();
      this.duration = Date.now() - start;
      rows.push({ name: '站点连接', message: site.maintenance ? '站点维护中，部分操作可能受限' : site.name + ' · 站点响应正常',
        ok: !site.maintenance });
    } catch (e) {
      rows.push({ name: '站点连接', message: explain(e as Error), ok: false });
    }
    if (client !== r.client) return;
    try {
      await r.refreshIdentity(site);
      rows.push({ name: '当前账号', message: client.userId === this.profile.userId ?
        this.profile.account.username + ' · 登录有效' : '账号已更新', ok: true });
    } catch (e) {
      rows.push({ name: '当前账号', message: explain(e as Error), ok: false });
    }
    try {
      const item = this.route.arg || (await client.get<Page<Book>>(catalog({ limit: 1, audio: true }))).items[0]?.item_id;
      if (!item) throw new Error('书库暂无可用于核对播放权限的音频');
      const book = await client.get<Book>('items/' + safeId(item));
      ensurePlayable(book, site);
      rows.push({ name: '书籍授权', message: '《' + book.title + '》可在线播放', ok: true });
    } catch (e) {
      rows.push({ name: '书籍授权', message: explain(e as Error), ok: false });
    }
    this.results = rows;
    this.checking = false;
  }

  @Builder
  line(v: Result) {
    Row({ space: 12 }) {
      glyph({ icon: v.ok ? $r('app.media.ic_check_circle') : $r('app.media.ic_error'),
        color: v.ok ? r.p.primary : r.p.orange, size: 22 })
      Column({ space: 5 }) {
        Text(v.name).fontSize(16).fontWeight(500).fontColor(r.p.ink)
        caption({ text: v.message, color: v.ok ? r.p.muted : r.p.orange })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').padding({ left: 14, right: 10, top: 10, bottom: 10 })
  }

  build() {
    Column() {
      Row() {
        backTitle({ title: '连接检查' })
        action({ icon: $r('app.media.ic_refresh'), label: '重新检查', color: r.p.ink, tap: () => this.check() })
      }.width('100%').padding({ left: 6, right: 6 })
      Scroll() {
        Column() {
          Column({ space: 8 }) {
            Text(this.profile.site.name).fontSize(21).fontColor(r.p.word).fontWeight(700)
            caption({ text: this.profile.origin, color: r.p.word })
            caption({ text: r.networkLabel, color: r.p.primary })
            if (localHttp(this.profile.origin)) {
              unencrypted()
              if (r.localPaused) {
                link({ label: '局域网连接已暂停，点此确认', tap: () => {
                  r.askLocal(this.profile.origin, () => this.check());
                } })
              } else {
                caption({ text: this.duration < 0 ? '局域网 HTTP' : 'HTTP · 站点响应 ' + this.duration + ' ms', color: r.p.word })
              }
            } else {
              caption({ text: this.duration < 0 ? 'HTTPS 安全连接' : 'HTTPS · 站点响应 ' + this.duration + ' ms', color: r.p.word })
            }
          }.width('100%').padding(19).alignItems(HorizontalAlign.Start).attributeModifier(new Glass(r.p, 22, r.p.selected))
          if (this.checking) { loading({ label: '检查中…' }) }
          else if (this.results.length) {
            section({ title: '登录与浏览' })
            Column() {
              this.line(this.results[0])
              this.line(this.results[1])
              navRow({ icon: $r('app.media.ic_dns'), name: '服务器与账号', tap: () => r.go('accounts') })
            }.width('100%').padding(7).backgroundColor(r.p.card).borderRadius(20)
            section({ title: '在线播放' })
            Column() {
              this.line(this.results[2])
            }.width('100%').padding(7).backgroundColor(r.p.card).borderRadius(20)
          }
          section({ title: '进度' })
          Column() {
            navRow({ icon: $r('app.media.ic_sync'), name: '进度同步', detail: r.pending + ' 条待处理', tap: () => r.go('sync') })
          }.width('100%').padding(7).backgroundColor(r.p.card).borderRadius(20)
        }.width('100%').padding({ left: 19, right: 19, top: 8, bottom: reach() })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%')
  }
}

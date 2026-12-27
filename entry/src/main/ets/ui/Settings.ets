import { Download, humanBytes } from '../core/Downloads';
import { TabBody } from './TabBody';
import { sleepSetting } from './Sleep';
import { effectLabel } from '../core/AudioSettings';
import { adaptiveColor } from '../core/Colors';
import { SpeedOptions } from './Sound';
import { r } from '../model/Reader';
import { accents, swatches, alpha, glyph, caption } from './Theme';
import { header, link, navRow, reach, section, Segments, switchRow } from './Common';
import { ActionEditor, shortcutLabel } from './HomeActions';
import { ConfirmSheet, ReaderSheet } from './Drawer';
import { fadeOptions, modeNames, modes, playbackChoices } from './PlayerPanels';

interface StyleSample {
  glass: boolean;
  selected: boolean;
}

@Builder
function material($$: StyleSample) {
  Column() {
    Stack() {
      if ($$.glass) {
        Image(r.p.dark ? $r('app.media.tide_night') : $r('app.media.tide_day'))
          .width('100%').height('100%').draggable(false)
      }
      Row({ space: 7 }) {
        Row().width(18).height(18).borderRadius(10).backgroundColor(r.p.primary)
        Column({ space: 4 }) {
          Row().width('86%').height(4).borderRadius(4).backgroundColor(alpha(r.p.ink, 0.74))
          Row().width('55%').height(3).borderRadius(3).backgroundColor(alpha(r.p.ink, 0.42))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('83%').height(34).padding({ left: 8, right: 8 }).borderRadius(19)
        .backgroundColor($$.glass ? alpha(r.p.surface, 0.52) : r.p.light)
        .border({ width: $$.glass ? 1 : 0, color: '#A6FFFFFF' })
    }.width('100%').height(76).borderRadius(12).clip(true).backgroundColor(r.p.surface)
    Row() {
      Text($$.glass ? '液态玻璃' : '经典').fontSize(14).fontColor($$.selected ? r.p.primary : r.p.ink)
        .fontWeight($$.selected ? 700 : 500).layoutWeight(1)
      if ($$.selected) {
        Stack() {
          glyph({ icon: $r('app.media.ic_check'), color: r.p.onPrimary, size: 14 })
        }.width(20).height(20).backgroundColor(r.p.primary).borderRadius(11)
      }
    }.width('100%').height(31).padding({ top: 6, left: 3 })
  }.layoutWeight(1).padding(8).borderRadius(19).backgroundColor($$.selected ? alpha(r.p.primary, 0.085) : r.p.light)
    .border({ width: $$.selected ? 1.8 : 1, color: $$.selected ? r.p.primary : r.p.hairline })
    .accessibilityGroup(true).onClick(() => r.settings(p => { p.liquid = $$.glass; }))
}

@Builder
export function appearanceOptions() {
  Row({ space: 12 }) {
    material({ glass: true, selected: r.prefs.liquid })
    material({ glass: false, selected: !r.prefs.liquid })
  }.width('100%').padding({ top: 9, bottom: 9 })
  if (r.prefs.liquid) {
    switchRow({ title: '降低透明度', note: '使用实色背景，提高文字对比度',
      checked: r.prefs.solid, toggle: (v: boolean) => r.settings(p => { p.solid = v; }) })
    switchRow({ title: '减弱动效', note: '关闭玻璃的弹性和跟手高光',
      checked: r.prefs.reduce, toggle: (v: boolean) => r.settings(p => { p.reduce = v; }) })
    if (!r.prefs.reduce && !r.prefs.solid) {
      switchRow({ title: '播放时的声音光效', checked: r.prefs.soundLight,
        toggle: (v: boolean) => r.settings(p => { p.soundLight = v; }) })
    }
  }
  Row().height(10)
  Segments({ labels: ['跟随系统', '浅色', '深色'], index: r.prefs.mode,
    choose: (i: number) => r.settings(p => { p.mode = i; }) })
  Row().height(12)
}

interface StyleChoice {
  theme: string;
  font_size: number;
}

interface AccountSettings {
  preferences: StyleChoice;
}

const themes: string[] = ['system', 'light', 'dark'];

async function syncAppearance(upload: boolean): Promise<void> {
  const client = r.client;
  if (!client) return;
  if (upload) {
    const current = (await client.get<AccountSettings>('me')).preferences;
    const choice: StyleChoice = { theme: themes[r.prefs.mode], font_size: r.prefs.font || current?.font_size || 100 };
    await client.json<StyleChoice>('PUT', 'me/preferences', JSON.stringify(choice));
  } else {
    const style = (await client.get<AccountSettings>('me')).preferences;
    if (r.client !== client) return;
    if (!style || !themes.includes(style.theme)) throw new Error('站点未返回外观设置');
    r.settings(p => {
      p.mode = themes.indexOf(style.theme);
      if (r.adjustable && style.font_size >= 80 && style.font_size <= 150) p.font = style.font_size;
    });
  }
  if (r.client !== client) return;
  if (r.panel === 'syncStyle') r.panel = '';
  r.message(upload ? '已保存账号外观' : '已应用账号外观');
}

@ComponentV2
export struct SettingsPage {
  @Param start: number = 0;
  @Local tab: number = 0;
  @Local previewSize: number = 0;
  private positions: number[] = [0, 0, 0, 0];
  private panes: Scroller[] = [new Scroller(), new Scroller(), new Scroller(), new Scroller()];

  aboutToAppear(): void {
    this.tab = this.start;
    r.readNetwork();
  }

  @Builder
  styleOptions() {
    section({ title: '外观' })
    appearanceOptions()
    Column() {
      Text('主题色').fontSize(14).fontColor(r.p.muted).margin({ left: 8, top: 4 })
      Row({ space: 6 }) {
        ForEach(accents, (name: string, i: number) => {
          Column({ space: 6 }) {
            Stack() {
              if (r.prefs.accent === i) { glyph({ icon: $r('app.media.ic_check'), color: '#FFFFFF', size: 22 }) }
            }.width(35).height(35).borderRadius(19).backgroundColor(i === 4 ? adaptiveColor(r.systemColor, false) : swatches[i])
            caption({ text: name, color: r.prefs.accent === i ? r.p.primary : r.p.muted })
          }.width(Math.min(54, (r.contentWidth - 88) / 5)).padding({ top: 6, bottom: 6 }).accessibilityGroup(true)
            .onClick(() => r.settings(p => { p.accent = i; }))
        }, (name: string) => name)
      }.padding({ top: 9, bottom: 9 })
      switchRow({ title: '深色模式使用纯黑背景', checked: r.prefs.black, toggle: (v: boolean) => r.settings(p => { p.black = v; }) })
      switchRow({ title: '夜间播放器', checked: r.prefs.bedtime, toggle: (v: boolean) => r.settings(p => { p.bedtime = v; }) })
      switchRow({ title: '大屏侧边播放器', note: '在宽屏上浏览书库时并排显示播放器',
        checked: r.prefs.sidePlayer, toggle: (v: boolean) => r.settings(p => { p.sidePlayer = v; }) })
      Divider().color(r.p.hairline).margin({ top: 8, bottom: 8 })
      if (r.adjustable) {
        Row() {
          Text('界面字号').fontColor(r.p.ink).fontSize(16).layoutWeight(1)
          caption({ text: this.previewSize || r.prefs.font ? (this.previewSize || r.prefs.font) + '%' : '跟随系统', color: r.p.primary })
          link({ label: '还原', tap: () => r.settings(p => { p.font = 100; }) })
        }.width('100%').padding({ left: 6 })
        Slider({ value: this.previewSize || r.prefs.font || 100, min: 80, max: 150, step: 5 })
          .blockColor(r.p.primary).selectedColor(r.p.primary).accessibilityText('界面字号')
          .onChange((n: number, mode: SliderChangeMode) => {
            this.previewSize = Math.round(n);
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
              r.settings(p => { p.font = this.previewSize; });
              this.previewSize = 0;
            }
          })
      }
      navRow({ icon: $r('app.media.ic_widgets'), name: '首页快捷方式', detail: shortcutLabel(),
        tap: () => { r.panel = 'homeActions'; } })
      navRow({ icon: $r('app.media.ic_cloud_sync'), name: '与账号同步外观', tap: () => { r.panel = 'syncStyle'; } })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(r.p.card).borderRadius(21)
  }

  @Builder
  playback() {
    section({ title: '播放' })
    Column() {
      navRow({ icon: $r('app.media.ic_speed'), name: '默认播放倍速', tap: () => { r.panel = 'systemSpeed'; }, detail: r.prefs.speed + '×' })
      navRow({ icon: $r('app.media.ic_equalizer'), name: '音效', tap: () => { r.panel = 'sound'; },
        detail: effectLabel(r.prefs.effect) })
      Text('快进与后退').fontSize(14).fontColor(r.p.muted).margin(9)
      Segments({ labels: ['5 秒', '10 秒', '15 秒', '30 秒', '60 秒'], index: [5, 10, 15, 30, 60].indexOf(r.prefs.back),
        choose: (i: number) => r.settings(p => { p.forward = p.back = [5, 10, 15, 30, 60][i]; }) })
      Text('恢复播放时回退').fontSize(14).fontColor(r.p.muted).margin(9)
      Segments({ labels: ['关闭', '3 秒', '5 秒', '10 秒', '15 秒', '30 秒'],
        index: [0, 3, 5, 10, 15, 30].indexOf(r.prefs.rewind),
        choose: (i: number) => r.settings(p => { p.rewind = [0, 3, 5, 10, 15, 30][i]; }) })
      Row().height(14)
      switchRow({ title: '自动连播', checked: r.prefs.automatic, toggle: (v: boolean) => r.settings(p => { p.automatic = v; }) })
      switchRow({ title: '被其他应用中断后继续播放', checked: r.prefs.mixAudio || r.panel === 'confirmMix',
        toggle: (v: boolean) => {
          if (v && !r.prefs.mixAudio) r.panel = 'confirmMix';
          else if (!v && r.prefs.mixAudio) r.settings(p => { p.mixAudio = false; });
        } })
      switchRow({ title: '封面手势', checked: r.prefs.gestures, toggle: (v: boolean) => r.settings(p => { p.gestures = v; }),
        note: '双击两侧快退或快进，长按添加书签' })
      switchRow({ title: '跳过静音', checked: r.prefs.skipSilence, toggle: (v: boolean) =>
        r.settings(p => { p.skipSilence = v; }) })
      switchRow({ title: '显示剩余收听时间', checked: r.prefs.remaining, toggle: (v: boolean) => r.settings(p => { p.remaining = v; }) })
      navRow({ icon: $r('app.media.ic_graphic_eq'), name: '在线播放方式', tap: () => { r.panel = 'systemSource'; },
        detail: modeNames[modes.indexOf(r.prefs.playback)] })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(r.p.card).borderRadius(21)
    section({ title: '睡眠定时' })
    Column() {
      fadeOptions()
      sleepSetting()
    }.alignItems(HorizontalAlign.Start).width('100%').padding(12).backgroundColor(r.p.card).borderRadius(21)
  }

  @Builder
  tools() {
    section({ title: '字幕跟读' })
    Column() {
      switchRow({ title: '跟读时保持屏幕常亮', checked: r.prefs.awake, toggle: (v: boolean) => r.settings(p => { p.awake = v; }) })
      if (r.audio.book) {
        navRow({ icon: $r('app.media.ic_subtitles'), name: '字幕跟读', tap: () => r.go('captions', r.audio.book!.item_id, r.audio.book!.title) })
      } else {
        caption({ text: '播放专辑后，在播放器的「更多操作」中导入字幕。', color: r.p.muted, size: 13 })
      }
      if (r.books?.subtitleLines) {
        navRow({ icon: $r('app.media.ic_cleaning_services'), name: '清理字幕副本', detail: r.books.subtitleLines + ' 句',
          tap: () => { r.panel = 'clearSubtitles'; } })
      }
    }.width('100%').padding(12).backgroundColor(r.p.card).borderRadius(21)
    section({ title: '桌面组件' })
    Column() {
      switchRow({ title: '隐藏桌面组件的书籍信息', checked: r.prefs.privateWidget,
        toggle: (v: boolean) => r.settings(p => { p.privateWidget = v; }),
        note: '隐藏书名、章节、封面和进度，保留播放控制' })
    }.width('100%').padding(12).backgroundColor(r.p.card).borderRadius(21)
    section({ title: '收听记录' })
    Column() {
      navRow({ icon: $r('app.media.ic_calendar_month'), name: '收听日历', tap: () => r.go('calendar') })
      navRow({ icon: $r('app.media.ic_bookmarks'), name: '书签汇总', tap: () => r.go('marks') })
      navRow({ icon: $r('app.media.ic_bar_chart'), name: '听书统计', tap: () => r.go('stats') })
    }.width('100%').padding(8).backgroundColor(r.p.card).borderRadius(21)
  }

  @Builder
  network() {
    section({ title: '网络与存储' })
    Column() {
      Text(r.networkLabel).fontSize(14).fontColor(r.p.primary).padding(9)
      if (r.showDownloads) {
        switchRow({ title: '优先播放离线文件', checked: r.prefs.preferLocal,
          toggle: (v: boolean) => r.settings(p => { p.preferLocal = v; }) })
        if (r.mayDownload) {
          switchRow({ title: '仅在 Wi-Fi 下下载', checked: r.prefs.wifiOnly,
            toggle: (v: boolean) => r.settings(p => { p.wifiOnly = v; }) })
        }
        navRow({ icon: $r('app.media.ic_storage'), name: r.mayDownload ? '管理下载' : '管理本机副本',
          detail: humanBytes(r.copies.reduce((sum: number, row: Download) => sum + row.bytes, 0)), tap: () => r.go('downloads') })
      }
      navRow({ icon: $r('app.media.ic_cleaning_services'), name: '清理封面缓存',
        detail: humanBytes(r.coverBytes), tap: () => { r.panel = 'clearCovers'; } })
    }.width('100%').alignItems(HorizontalAlign.Start).padding(8).backgroundColor(r.p.card).borderRadius(21)
  }

  build() {
    Column() {
      header({ title: '应用设置' })
      Column() {
        Segments({ labels: ['外观', '播放', '工具', '网络'], index: this.tab, choose: (i: number) => { this.tab = i; } })
      }.width('100%').padding({ top: 4, left: 19, right: 19, bottom: 4 })
      Column() {
        TabBody({ index: this.tab, count: 4, choose: (i: number) => { this.tab = i; } }) {
          ForEach([this.tab], (tab: number) => {
            Scroll(this.panes[tab]) {
              Column() {
                if (tab === 0) { this.styleOptions() }
                else if (tab === 1) { this.playback() }
                else if (tab === 2) { this.tools() }
                else { this.network() }
              }.width('100%').padding({ left: 19, right: 19, bottom: reach() })
            }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.Top)
              .initialOffset({ xOffset: 0, yOffset: this.positions[tab] })
              .onDidScroll((_x: number, y: number) => {
                if (this.tab === tab && y !== 0) this.positions[tab] = Math.max(0, this.panes[tab].currentOffset().yOffset);
              })
          }, (i: number) => String(i))
        }
      }.layoutWeight(1)
    }.height('100%').width('100%').constraintSize({ maxWidth: 660 })
  }
}

@Builder
export function settingDialog() {
  if (r.panel === 'appearance') {
    ReaderSheet({ title: '主题与外观' }) {
      appearanceOptions()
    }
  } else if (r.panel === 'homeActions') {
    ActionEditor()
  } else if (r.panel === 'clearCovers') {
    ConfirmSheet({ title: '清理封面缓存', label: '清理', description: '清理当前账号已缓存的封面。保留已下载的音频。',
      confirm: () => r.run(async () => {
        r.art?.clear();
        r.panel = '';
        r.message('封面缓存已清理');
      }) })
  } else if (r.panel === 'clearSubtitles' && r.books) {
    ConfirmSheet({ title: '清理字幕副本', label: '清理',
      description: '移除当前账号在本机导入的所有字幕和校时设置。原始文件、下载音频和书签会保留。',
      confirm: () => r.run(async () => {
        r.books?.removeSubtitles();
        r.panel = '';
        r.message('已清理当前账号的字幕副本');
      }) })
  } else if (r.panel === 'confirmMix') {
    ConfirmSheet({ title: '和其他应用同时播放？', label: '确认开启', danger: false,
      description: '开启后，Audnext 会向系统申请与其他应用混播。来电、系统限制或耳机断开时仍可能暂停。可以在系统媒体中心手动暂停。',
      confirm: () => {
        r.settings(p => { p.mixAudio = true; });
        r.panel = '';
      } })
  } else if (r.panel === 'systemSpeed') {
    ReaderSheet({ title: '默认播放倍速' }) {
      SpeedOptions()
    }
  } else if (r.panel === 'systemSource') {
    ReaderSheet({ title: '在线播放方式' }) {
      playbackChoices()
    }
  } else if (r.panel === 'syncStyle') {
    ReaderSheet({ title: '同步外观' }) {
      caption({ text: r.adjustable ? '同步明暗模式和字号。' : '同步明暗模式。', color: r.p.muted })
      navRow({ icon: $r('app.media.ic_cloud_download'), name: '从账号读取', tap: () => r.run(() => syncAppearance(false)) })
      navRow({ icon: $r('app.media.ic_cloud_upload'), name: '保存到账号', tap: () => r.run(() => syncAppearance(true)) })
    }
  }
}

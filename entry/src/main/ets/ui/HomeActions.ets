import { r } from '../model/Reader';
import { PageName } from '../core/Navigation';
import { alpha, caption, Glass, glyph } from './Theme';
import { link } from './Common';
import { ReaderSheet } from './Drawer';

type ShortcutName = PageName | 'inProgress' | 'favorites' | 'lists';

interface Shortcut {
  key: ShortcutName;
  label: string;
  icon: Resource;
}

const preset: string[] = ['favorites', 'lists', 'marks', 'history'];
const options: Shortcut[] = [
  { key: 'favorites', label: '收藏', icon: $r('app.media.ic_favorite') },
  { key: 'lists', label: '书单', icon: $r('app.media.ic_queue_music') },
  { key: 'marks', label: '书签', icon: $r('app.media.ic_bookmarks') },
  { key: 'history', label: '历史', icon: $r('app.media.ic_history') },
  { key: 'journal', label: '足迹', icon: $r('app.media.ic_calendar_month') },
  { key: 'downloads', label: '下载', icon: $r('app.media.ic_download') },
  { key: 'inProgress', label: '在听', icon: $r('app.media.ic_headphones') },
  { key: 'stats', label: '统计', icon: $r('app.media.ic_insights') },
  { key: 'sync', label: '同步', icon: $r('app.media.ic_sync') },
  { key: 'accounts', label: '账号', icon: $r('app.media.ic_swap_horiz') },
  { key: 'settings', label: '设置', icon: $r('app.media.ic_settings') }
];

function choices(): Shortcut[] {
  return options.filter((item: Shortcut) => item.key !== 'downloads' || r.mayDownload);
}

function selected(): Shortcut[] {
  const links: Shortcut[] = [];
  const available = choices();
  for (const name of r.prefs.homeActions ?? preset) {
    const found = available.find((v: Shortcut) => v.key === name);
    if (found && !links.includes(found)) links.push(found);
    if (links.length === 4) break;
  }
  return links;
}

export function shortcutLabel(): string {
  return selected().map((item: Shortcut) => item.label).join('、') || '已隐藏';
}

function openShortcut(name: ShortcutName): void {
  if (name === 'inProgress') r.select(3);
  else if (name === 'favorites') r.select(3, 1);
  else if (name === 'lists') r.select(3, 2);
  else r.go(name);
}

function shortcutColor(name: string): string {
  if (!r.p.clear) return r.p.primary;
  if (name === 'favorites') return r.p.dark ? '#FF8098' : '#C52750';
  if (name === 'lists') return r.p.dark ? '#91B3FF' : '#3F62CC';
  if (name === 'marks') return r.p.dark ? '#FFBC63' : '#AC5906';
  return r.p.primary;
}

@ComponentV2
export struct HomeActions {
  @Local availableWidth: number = 0;

  @Computed
  get links(): Shortcut[] { return selected(); }

  @Computed
  get inline(): boolean {
    const scale = r.prefs.font ? r.prefs.font / 100 : r.context?.config.fontSizeScale ?? 1;
    const width = this.availableWidth || r.contentWidth - 38;
    return r.p.clear && width / Math.max(1, this.links.length) >= 42 + 28 * scale;
  }

  build() {
    if (this.links.length) {
      Row({ space: this.inline ? 7 : 0 }) {
        ForEach(this.links, (item: Shortcut) => {
          if (this.inline) {
            Row({ space: 5 }) {
              glyph({ icon: item.icon, color: shortcutColor(item.key), size: 19 })
              Text(item.label).fontSize(13).fontWeight(500).fontColor(r.p.ink).maxLines(1)
            }.layoutWeight(1).constraintSize({ minHeight: 46 }).padding({ left: 4, right: 4, top: 5, bottom: 5 })
              .justifyContent(FlexAlign.Center).accessibilityGroup(true)
              .accessibilityDescription('长按编辑首页快捷方式').attributeModifier(new Glass(r.p, 25))
              .gesture(GestureGroup(GestureMode.Exclusive,
                LongPressGesture({ repeat: false }).onAction(() => { r.panel = 'homeActions'; }),
                TapGesture().onAction(() => openShortcut(item.key))))
          } else {
            Column({ space: 6 }) {
              Stack() {
                glyph({ icon: item.icon, color: shortcutColor(item.key), size: 24 })
              }.width(r.p.glass ? 47 : 43).height(r.p.glass ? 47 : 43)
                .attributeModifier(new Glass(r.p, 24, r.p.glass ? '' : r.p.selected))
              Text(item.label).fontSize(13).fontWeight(500).fontColor(r.p.ink).lineHeight(21).maxLines(1)
            }.layoutWeight(1).constraintSize({ maxWidth: 116 }).padding(5).accessibilityGroup(true)
              .accessibilityDescription('长按编辑首页快捷方式')
              .gesture(GestureGroup(GestureMode.Exclusive,
                LongPressGesture({ repeat: false }).onAction(() => { r.panel = 'homeActions'; }),
                TapGesture().onAction(() => openShortcut(item.key))))
          }
        }, (item: Shortcut) => item.key)
      }.width('100%').justifyContent(this.inline ? FlexAlign.Start : FlexAlign.SpaceEvenly)
        .padding({ top: 13, bottom: 4 }).onAreaChange((_old: Area, area: Area) => { this.availableWidth = Number(area.width); })
    }
  }
}

@ComponentV2
export struct ActionEditor {
  @Local names: string[] = selected().map((item: Shortcut) => item.key);

  private allowed(key: string): boolean {
    return this.names.length < 4 || this.names.includes(key);
  }

  private select(key: string): void {
    if (this.names.includes(key)) this.names = this.names.filter((value: string) => value !== key);
    else if (this.names.length < 4) this.names = this.names.concat([key]);
  }

  build() {
    ReaderSheet({ title: '首页快捷方式', scroll: false }) {
      Column() {
        caption({ text: '按选择顺序排列，最多 4 个。', color: r.p.muted, size: 14 })
        Row() {
          Text('已选 ' + this.names.length + ' / 4').fontColor(r.p.ink).fontWeight(500).fontSize(16).layoutWeight(1)
          link({ label: '清空', tap: () => { this.names = []; } })
          link({ label: '恢复默认', tap: () => { this.names = preset.slice(); } })
        }.width('100%')
        List() {
          ForEach(choices(), (item: Shortcut) => {
            ListItem() {
              Row({ space: 15 }) {
                glyph({ icon: item.icon, color: this.allowed(item.key) ? r.p.primary : alpha(r.p.muted, 0.48) })
                Text(item.label).fontSize(16).fontColor(this.allowed(item.key) ? r.p.ink : r.p.muted).layoutWeight(1)
                if (this.names.includes(item.key)) {
                  Text(String(this.names.indexOf(item.key) + 1)).fontWeight(700).fontSize(15).textAlign(TextAlign.Center)
                    .width(28).height(28).borderRadius(14).backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
                } else {
                  glyph({ icon: $r('app.media.ic_add_circle'), color: this.allowed(item.key) ? r.p.primary : r.p.hairline })
                }
              }.width('100%').height(53).padding({ left: 11, right: 11 }).borderRadius(14).accessibilityGroup(true)
                .enabled(this.allowed(item.key)).onClick(() => this.select(item.key))
            }
          }, (item: Shortcut) => item.key)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
        Button('保存').fontSize(16).height(48).width('100%').backgroundColor(r.p.primary).fontColor(r.p.onPrimary)
          .margin({ top: 10 }).onClick(() => {
            r.settings(p => { p.homeActions = this.names.slice(); });
            r.panel = '';
          })
      }.width('100%').height(Math.min(690, r.height - r.top - 105))
        .alignItems(HorizontalAlign.Start).padding({ left: 19, right: 19, bottom: r.bottom + 12 })
    }
  }
}

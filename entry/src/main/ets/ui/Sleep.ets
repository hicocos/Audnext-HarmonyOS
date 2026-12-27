import { SleepRecord, earlier } from '../core/Practice';
import { clock } from '../core/Timeline';
import { stamp } from '../core/History';
import { r } from '../model/Reader';
import { caption, glyph } from './Theme';
import { link, switchRow } from './Common';

@Builder
export function sleepSetting() {
  switchRow({ title: '记住睡前位置', note: '关闭将清除记录。', checked: r.rememberSleep,
    toggle: (enabled: boolean) => r.bedtime(enabled) })
}

@ComponentV2
export struct SleepHistory {
  @Param @Require record: SleepRecord;
  @Local opened: boolean = false;

  private listen(at: number): void {
    const p = this.record;
    const local = r.local(p.item);
    if (!r.connected && (!local || local.version !== p.version || !r.playableCopy(local.item))) {
      r.message('请联网后回听，或下载相同版本');
      return;
    }
    r.play({ item_id: p.item, title: p.title, media_version_id: p.version }, at);
  }

  @Computed
  get choices(): number[] {
    return [5, 10, 15, 30].filter((n: number) => earlier(this.record, n) !== undefined);
  }

  build() {
    Column() {
      Row({ space: 12 }) {
        glyph({ icon: $r('app.media.ic_bedtime'), color: r.p.primary, size: 23 })
        Column({ space: 4 }) {
          Text('睡前回听').fontWeight(700).fontSize(16).fontColor(r.p.ink)
          caption({ text: this.record.title + ' · ' + clock(this.record.from), color: r.p.muted })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        glyph({ icon: this.opened ? $r('app.media.ic_expand_less') : $r('app.media.ic_expand_more'), color: r.p.muted })
      }.width('100%').padding({ top: 10, bottom: 10 }).accessibilityGroup(true)
        .onClick(() => { this.opened = !this.opened; })
      if (this.opened) {
        caption({ text: stamp(this.record.created) + ' 设定' + (this.record.until ? ' · 在 ' + clock(this.record.until) + ' 停止' : ''),
          color: r.p.muted, size: 13 })
        if (this.choices.length) {
          Text('从停止前多久开始听').fontSize(14).fontColor(r.p.muted).margin({ top: 12, bottom: 6 })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.choices, (minutes: number) => {
              Button(minutes + ' 分钟').fontColor(r.p.primary).fontSize(14).height(40).backgroundColor(r.p.selected)
                .padding({ left: 13, right: 13 }).margin({ right: 7, bottom: 6 })
                .onClick(() => this.listen(earlier(this.record, minutes)!))
            }, (minutes: number) => String(minutes))
          }.width('100%')
        }
        Row({ space: 10 }) {
          Button('从定时起点听').fontColor(r.p.onPrimary).backgroundColor(r.p.primary).fontSize(15)
            .layoutWeight(1).height(44).onClick(() => this.listen(this.record.from))
          link({ label: '清除', tap: () => r.clearSleepRecord() })
        }.width('100%').padding({ top: 6, bottom: 8 })
      }
    }.width('100%').padding({ left: 12, right: 12, top: 4, bottom: 4 })
      .alignItems(HorizontalAlign.Start).backgroundColor(r.p.light).borderRadius(18).margin({ top: 8, bottom: 8 })
  }
}

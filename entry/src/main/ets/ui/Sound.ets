import { effectLabel, effects, ORIGINAL, SoundPreset } from '../core/AudioSettings';
import { r } from '../model/Reader';
import { action, alpha, caption, glyph } from './Theme';
import { link, switchRow } from './Common';
import { ReaderSheet } from './Drawer';

@ComponentV2
export struct SpeedOptions {
  @Param current: boolean = false;
  @Local preview: number = 0;

  @Computed
  get rate(): number {
    return this.preview || (this.current ? r.individualSpeed ?? r.prefs.speed : r.prefs.speed);
  }

  private select(value: number): void {
    this.preview = 0;
    r.changeSpeed(Math.round(value * 20) / 20, this.current);
  }

  build() {
    Column() {
      Row() {
        Stack() {
          action({ icon: $r('app.media.ic_remove'), label: '减速 0.05', color: r.p.primary, tap: () => this.select(this.rate - 0.05) })
        }.width(44).height(44).backgroundColor(r.p.selected).borderRadius(24)
          .opacity(this.rate > 0.5 ? 1 : 0.38).enabled(this.rate > 0.5)
        Text(this.rate + '×').fontWeight(600).fontSize(33).fontColor(r.p.primary).textAlign(TextAlign.Center)
          .constraintSize({ minWidth: 116 })
        Stack() {
          action({ icon: $r('app.media.ic_add'), label: '加速 0.05', color: r.p.primary, tap: () => this.select(this.rate + 0.05) })
        }.width(44).height(44).backgroundColor(r.p.selected).borderRadius(24)
          .opacity(this.rate < 3 ? 1 : 0.38).enabled(this.rate < 3)
      }.width('100%').justifyContent(FlexAlign.SpaceEvenly).padding({ top: 13, bottom: 13 })
      Slider({ value: this.rate, min: 0.5, max: 3, step: 0.05 })
        .accessibilityText('播放倍速').selectedColor(r.p.primary).blockColor(r.p.primary).showSteps(true)
        .onChange((v: number, mode: SliderChangeMode) => {
          this.preview = Math.round(v * 20) / 20;
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.select(this.preview);
        })
      if (this.current && r.audio.book) {
        switchRow({ title: '这本书单独记倍速', checked: r.individualSpeed !== undefined,
          note: '关闭时使用默认倍速 ' + r.prefs.speed + '×，调整会影响其他书',
          toggle: (v: boolean) => r.titleSpeed(v, this.rate) })
        if (r.audio.soundIssue) {
          caption({ text: r.audio.soundIssue, color: r.p.danger, size: 14 })
        }
      }
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        ForEach([0.75, 1, 1.25, 1.5, 2, 3], (rate: number) => {
          Button(rate + '×').height(45).width('31%').fontSize(16).margin({ top: 7 })
            .fontColor(rate === this.rate ? r.p.primary : r.p.ink)
            .backgroundColor(rate === this.rate ? r.p.selected : r.p.light)
            .onClick(() => this.select(rate))
        }, (rate: number) => String(rate))
      }.width('100%')
    }.width('100%')
  }
}

@ComponentV2
export struct SoundPanel {
  @Local volume: number = r.prefs.volume;

  @Builder
  option($$: SoundPreset) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text($$.label).fontWeight(600).fontSize(16).fontColor(r.prefs.effect === $$.key ? r.p.primary : r.p.ink)
        caption({ text: $$.tip, color: r.prefs.effect === $$.key ? r.p.word : r.p.muted, size: 13 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Row({ space: 3 }) {
        if (r.prefs.effect === $$.key) {
          glyph({ icon: $r('app.media.ic_check'), color: r.p.onPrimary, size: 16 })
        }
        Text(r.prefs.effect === $$.key ? '使用中' : '使用').fontSize(13).fontWeight(500)
          .fontColor(r.prefs.effect === $$.key ? r.p.onPrimary : r.p.ink)
      }.constraintSize({ minWidth: 64 }).justifyContent(FlexAlign.Center).padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .backgroundColor(r.prefs.effect === $$.key ? r.p.primary : Color.Transparent).borderRadius(22)
        .border({ width: r.prefs.effect === $$.key ? 0 : 1, color: alpha(r.p.muted, 0.52) })
    }.width('100%').constraintSize({ minHeight: 76 }).padding({ left: 16, right: 16, top: 13, bottom: 13 })
      .backgroundColor(r.prefs.effect === $$.key ? r.p.selected : r.p.light).borderRadius(16)
      .accessibilityGroup(true).onClick(() => r.settings(p => { p.effect = $$.key; }))
  }

  @Builder
  quiet() {
    switchRow({ title: '快节奏', note: '跳过静音，可与音效同时开启', checked: r.prefs.skipSilence,
      toggle: (v: boolean) => r.settings(p => { p.skipSilence = v; }) })
  }

  build() {
    ReaderSheet({ title: '音效', scroll: false }) {
      Column() {
        Row({ space: 8 }) {
          glyph({ icon: $r('app.media.ic_equalizer'), color: r.p.primary })
          Text('当前 · ' + effectLabel(r.prefs.effect)).fontColor(r.p.primary).fontWeight(600).fontSize(16).layoutWeight(1)
          link({ label: '恢复原声', tap: () => r.settings(p => { p.effect = ORIGINAL; }) })
        }.width('100%').padding({ left: 6, bottom: 5 })
        if (r.audio.soundIssue) {
          caption({ text: r.audio.soundIssue, color: r.p.danger, size: 13 })
        }
        List({ space: 10 }) {
          ForEach(effects, (preset: SoundPreset) => {
            ListItem() {
              this.option({ key: preset.key, label: preset.label, tip: preset.tip })
            }
          }, (preset: SoundPreset) => preset.key)
          ListItem() {
            Row() {
              Text('应用音量').fontColor(r.p.ink).fontSize(15)
              Slider({ value: this.volume, min: 0, max: 100, step: 1 }).layoutWeight(1)
                .selectedColor(r.p.primary).blockColor(r.p.primary).accessibilityText('应用内音量')
                .onChange((value: number, mode: SliderChangeMode) => {
                  this.volume = Math.round(value);
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) r.settings(p => { p.volume = this.volume; });
                })
              Text(this.volume + '%').fontColor(r.p.primary).fontSize(15)
            }.width('100%').padding(10)
          }
          if (r.height < 500) {
            ListItem() { this.quiet() }
          }
        }.width('100%').layoutWeight(1).lanes({ minLength: 264, maxLength: 560 }, 10)
          .scrollBar(BarState.Auto).padding({ bottom: 8 })
        if (r.height >= 500) {
          Divider().color(r.p.hairline)
          this.quiet()
        }
      }.height(Math.min(795, r.height - r.top - 112)).width('100%')
        .padding({ left: 19, right: 19, bottom: r.bottom + 10 })
    }
  }
}

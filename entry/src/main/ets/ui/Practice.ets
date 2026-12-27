import { NowPlaying } from '../core/Player';
import { Chapter } from '../core/Models';
import { Clip, adjustClip, clipFromTouch, initialClip, previousClip } from '../core/Practice';
import { clock } from '../core/Timeline';
import { r } from '../model/Reader';
import { action, caption } from './Theme';
import { hint, link, section, Segments } from './Common';

@ComponentV2
export struct Practice {
  @Param @Require state: NowPlaying;
  @Local times: number = 3;
  @Local span: number = 0;
  @Local rangeChoice: Clip = { left: 0, right: 0, whole: false };
  @Local part?: Chapter;
  private first = false;
  private item: string = '';

  aboutToAppear(): void {
    this.update();
  }

  @Monitor('state')
  update(): void {
    const c = this.state.chapter;
    if (!c || !this.state.book) return;
    const item = this.state.book.item_id + '/' + this.state.book.media_version_id + '/' + this.state.queueIndex;
    if (this.item === item) return;
    this.item = item;
    this.part = c;
    this.times = this.state.repeatB >= 0 ? this.state.repeatCount : r.prefs.repeatCount;
    this.rangeChoice = initialClip(c, this.state.duration, this.state.repeatA, this.state.repeatB);
  }

  @Computed
  get startMs(): number { return this.rangeChoice.whole ? 0 : this.part?.start_ms ?? 0; }

  @Computed
  get endMs(): number { return this.rangeChoice.whole ? this.state.duration : this.part?.end_ms ?? 0; }

  private x(time: number): number {
    return Math.max(0, this.span - 24) * (time - this.startMs) / Math.max(1, this.endMs - this.startMs);
  }

  private change(start: boolean, time: number): void {
    if (this.part) this.rangeChoice = adjustClip(this.part, this.state.duration, this.rangeChoice, start, time);
  }

  private drag(x: number, pick: boolean): void {
    if (this.span < 24 || !this.part) return;
    if (pick) this.first = x - 12 <= (this.x(this.rangeChoice.left) + this.x(this.rangeChoice.right)) / 2;
    this.rangeChoice = clipFromTouch(this.part, this.state.duration, this.rangeChoice, this.first, (x - 12) / (this.span - 24));
  }

  private startLoop(): void {
    const player = r.player;
    if (!player || this.state.error || this.state.loading || this.state.message === '已听完') return;
    try {
      player.repeat(this.rangeChoice.left, this.rangeChoice.right, this.times);
      r.settings(p => { p.repeatCount = this.times; });
      player.seek(this.rangeChoice.left);
      player.play();
      r.panel = '';
    } catch {
      r.message('请把终点设置在起点至少两秒之后');
    }
  }

  @Builder
  slider() {
    Stack({ alignContent: Alignment.Start }) {
      Row().width(Math.max(0, this.span - 24)).height(7).borderRadius(4).backgroundColor(r.p.light).translate({ x: 12 })
      Row().width(Math.max(0, this.x(this.rangeChoice.right) - this.x(this.rangeChoice.left))).height(7)
        .backgroundColor(r.p.primary).translate({ x: 12 + this.x(this.rangeChoice.left) })
      Circle().width(22).height(22).fill(r.p.primary).translate({ x: this.x(this.rangeChoice.left) })
      Circle().width(22).height(22).fill(r.p.primary).translate({ x: this.x(this.rangeChoice.right) })
    }.height(48).width('100%').onAreaChange((_old: Area, area: Area) => { this.span = Number(area.width); })
      .accessibilityText('复听范围 ' + clock(this.rangeChoice.left) + ' 到 ' + clock(this.rangeChoice.right))
      .gesture(GestureGroup(GestureMode.Exclusive,
        PanGesture({ direction: PanDirection.Horizontal, distance: 2 })
          .onActionStart((e: GestureEvent) => { if (e.fingerList.length) this.drag(e.fingerList[0].localX, true); })
          .onActionUpdate((e: GestureEvent) => { if (e.fingerList.length) this.drag(e.fingerList[0].localX, false); }),
        TapGesture().onAction((e: GestureEvent) => { if (e.fingerList.length) this.drag(e.fingerList[0].localX, true); })))
    Row() {
      caption({ text: clock(this.startMs), color: r.p.muted, size: 13 })
      caption({ text: this.rangeChoice.whole ? '全书' : '当前章', color: r.p.primary, size: 13 })
      caption({ text: clock(this.endMs), color: r.p.muted, size: 13 })
    }.width('100%').justifyContent(FlexAlign.SpaceBetween)
  }

  @Builder
  endpoint(start: boolean) {
    Row() {
      Column({ space: 2 }) {
        caption({ text: start ? '起点 A' : '终点 B', color: r.p.muted, size: 13 })
        Text(clock(start ? this.rangeChoice.left : this.rangeChoice.right)).fontSize(18).fontWeight(700)
          .fontColor(r.p.ink).maxLines(1).minFontSize(13).maxFontSize(18)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      action({ icon: $r('app.media.ic_remove'), label: start ? '起点减一秒' : '终点减一秒', color: r.p.primary,
        tap: () => this.change(start, (start ? this.rangeChoice.left : this.rangeChoice.right) - 1000) })
      action({ icon: $r('app.media.ic_add'), label: start ? '起点加一秒' : '终点加一秒', color: r.p.primary,
        tap: () => this.change(start, (start ? this.rangeChoice.left : this.rangeChoice.right) + 1000) })
      Button('当前位置').fontSize(14).fontColor(r.p.primary).backgroundColor(Color.Transparent).padding(6)
        .height(46).enabled(start ? this.state.position <= this.rangeChoice.right - 2000 : this.state.position >= this.rangeChoice.left + 2000)
        .onClick(() => this.change(start, this.state.position))
    }.width('100%').margin({ top: 9 })
  }

  build() {
    Column() {
      if (this.part && this.state.duration >= 2000) {
        if (this.state.repeatB >= 0) {
          Row() {
            caption({ text: '正在第 ' + this.state.repeatPass + ' 遍', color: r.p.primary })
            Blank()
            link({ label: '结束复听', tap: () => { r.player?.repeat(); r.panel = ''; } })
          }.width('100%')
        }
        Text(this.part.title).fontSize(17).fontWeight(600).fontColor(r.p.ink).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('使用全书时间选择片段，至少两秒。').fontSize(14).fontColor(r.p.muted).margin({ top: 8, bottom: 9 })
        Row({ space: 7 }) {
          Button('本章').fontSize(14).fontColor(r.p.primary).backgroundColor(r.p.selected).layoutWeight(1).height(44)
            .enabled(this.part.end_ms - this.part.start_ms >= 2000)
            .onClick(() => { this.rangeChoice = initialClip(this.part!, this.state.duration); })
          Button('刚才 30 秒').fontSize(14).fontColor(r.p.primary).backgroundColor(r.p.selected).layoutWeight(1).height(44)
            .padding({ left: 3, right: 3 }).enabled(this.state.position >= 2000)
            .onClick(() => { this.rangeChoice = previousClip(this.part!, this.state.position); })
          Button('全书范围').fontSize(14).fontColor(r.p.primary).backgroundColor(Color.Transparent)
            .border({ width: 1, color: r.p.muted, radius: 22 }).padding({ left: 3, right: 3 }).layoutWeight(1).height(44)
            .onClick(() => { this.rangeChoice = { left: this.rangeChoice.left, right: this.rangeChoice.right, whole: true }; })
        }.width('100%').margin({ bottom: 8 })
        this.slider()
        this.endpoint(true)
        this.endpoint(false)
        section({ title: '播放次数' })
        Segments({ labels: ['2 遍', '3 遍', '5 遍', '10 遍', '循环'], index: [2, 3, 5, 10, 0].indexOf(this.times),
          choose: (i: number) => { this.times = [2, 3, 5, 10, 0][i]; } })
        Text(this.state.timerEnd || this.state.timerItems ? '开始复听将取消按章节设置的睡眠定时。' :
          !this.times ? '手动跳出片段或结束复听后恢复顺序播放。' : '最后一遍结束后，将从终点继续播放。')
          .fontSize(14).fontColor(r.p.muted).margin({ top: 12, bottom: 12 })
        Button('开始复听  ·  ' + clock(this.rangeChoice.right - this.rangeChoice.left +
          this.rangeChoice.left % 1000)).width('100%').height(49)
          .backgroundColor(r.p.primary).fontColor(r.p.onPrimary).fontSize(16)
          .enabled(!this.state.error && !this.state.loading && this.state.message !== '已听完')
          .onClick(() => this.startLoop())
      } else {
        hint({ title: '音频太短，无法选择片段' })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 10 })
  }
}

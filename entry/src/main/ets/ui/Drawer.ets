import { r } from '../model/Reader';
import { action, alpha, glyph } from './Theme';

interface OptionArgs {
  text: string;
  selected: boolean;
  choose: () => void;
  detail?: string;
}

@ComponentV2
export struct ReaderSheet {
  @Param @Require title: string;
  @Param scroll: boolean = true;
  @Param startSignal: number = 0;
  private contentScroll = new Scroller();

  @Monitor('startSignal')
  startPanel(): void {
    if (this.scroll) this.contentScroll.scrollTo({ xOffset: 0, yOffset: 0 });
  }
  @BuilderParam content: () => void;
  @Event dismiss: () => void = () => { r.panel = ''; };
  private opened = '';
  private back = (): boolean => {
    if (r.panel !== this.opened) return false;
    this.dismiss();
    return true;
  };

  aboutToAppear(): void {
    this.opened = r.panel;
    r.sheetBack = this.back;
  }

  aboutToDisappear(): void {
    if (r.sheetBack === this.back) r.sheetBack = undefined;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column().width('100%').height('100%').backgroundColor('#57051517').onClick(() => this.dismiss())
      Column() {
        Row().width(35).height(4).borderRadius(3).backgroundColor(alpha(r.p.muted, 0.42)).margin({ top: 9 })
        Row() {
          Text(this.title).fontSize(20).fontWeight(FontWeight.Bold).fontColor(r.p.ink).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          action({ icon: $r('app.media.ic_close'), label: '关闭', color: r.p.ink, tap: () => this.dismiss() })
        }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: 21, right: 7 })
          .gesture(PanGesture({ direction: PanDirection.Down, distance: 30 }).onActionEnd(() => this.dismiss()))
        if (this.scroll) {
          Scroll(this.contentScroll) {
            Column() {
              this.content()
            }.width('100%').padding({ bottom: r.bottom + 19, left: 19, right: 19 })
          }.width('100%').constraintSize({ maxHeight: Math.max(160, Math.min(r.height * 0.78, r.height - 104 - r.top)) })
            .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
        } else {
          this.content()
        }
      }.width('100%').constraintSize({ maxWidth: 610 }).backgroundColor(r.p.surface)
        .borderRadius({ topLeft: 29, topRight: 29 }).clip(true)
        .transition(TransitionEffect.translate({ y: r.p.move ? 140 : 0 }).combine(TransitionEffect.OPACITY)
          .animation({ duration: r.p.move ? 200 : 0, curve: Curve.EaseOut }))
    }.width('100%').height('100%')
  }
}

@Builder
export function option($$: OptionArgs) {
  Row({ space: 12 }) {
    Column({ space: 4 }) {
      Text($$.text).fontSize(16).fontColor($$.selected ? r.p.primary : r.p.ink).fontWeight($$.selected ? 600 : FontWeight.Normal)
      if (($$.detail ?? '')) {
        Text(($$.detail ?? '')).fontSize(13).fontColor(r.p.muted)
      }
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    if ($$.selected) {
      glyph({ icon: $r('app.media.ic_check_circle_filled'), color: r.p.primary, size: 23 })
    } else {
      glyph({ icon: $r('app.media.ic_radio_button_unchecked'), color: r.p.muted, size: 21 })
    }
  }.width('100%').padding({ left: 4, right: 4, top: 11, bottom: 11 }).constraintSize({ minHeight: 53 })
    .accessibilityGroup(true).onClick($$.choose)
}

@ComponentV2
export struct ConfirmSheet {
  @Param @Require title: string;
  @Param @Require description: string;
  @Param label: string = '确定';
  @Param danger: boolean = true;
  @Param busy: boolean = false;
  @Event confirm: () => void = () => {};
  @Event dismiss: () => void = () => { r.panel = ''; };

  build() {
    ReaderSheet({ title: this.title, dismiss: () => { if (!this.busy) this.dismiss(); } }) {
      Text(this.description).width('100%').lineHeight(23).fontSize(15).fontColor(r.p.muted)
        .padding({ left: 4, right: 4 })
      Row({ space: 12 }) {
        Button('取消').layoutWeight(1).height(46).backgroundColor(r.p.light).fontColor(r.p.ink)
          .onClick(() => this.dismiss())
        Button(this.busy ? '正在处理' : this.label).layoutWeight(1).height(46)
          .backgroundColor(this.danger ? r.p.danger : r.p.primary).fontColor(r.p.onPrimary)
          .enabled(!this.busy).onClick(() => this.confirm())
      }.width('100%').margin({ top: 20 })
    }
  }
}

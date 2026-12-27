import { tabAfterDrag, tabPull } from '../core/Navigation';
import { r } from '../model/Reader';

@ComponentV2
export struct TabBody {
  @Param @Require index: number;
  @Param @Require count: number;
  @Param motion: boolean = true;
  @BuilderParam content: () => void;
  @Event choose: (index: number) => void = () => {};
  @Local shift: number = 0;
  @Local opacityValue: number = 1;
  private span = 0;
  private previous = 0;
  private gesturePage = -1;

  aboutToAppear(): void {
    this.previous = this.index;
  }

  private center(): void {
    this.gesturePage = -1;
    this.getUIContext().animateTo({ duration: this.motion && r.p.move ? 230 : 0, curve: Curve.EaseOut }, () => {
      this.shift = 0;
      this.opacityValue = 1;
    });
  }

  @Monitor('index', 'count')
  changed(): void {
    if (this.motion && r.p.move && this.previous !== this.index) {
      this.shift = Math.sign(this.index - this.previous) * Math.min(54, this.span * 0.14);
      this.opacityValue = 0.72;
    }
    this.previous = this.index;
    this.center();
  }

  private finish(e: GestureEvent): void {
    const next = tabAfterDrag(this.index, this.count, this.span, e.offsetX, e.offsetY);
    if (this.gesturePage === this.index && next !== this.index && !r.panel) this.choose(next);
    this.center();
  }

  build() {
    Stack() {
      Column() {
        this.content()
      }.width('100%').height('100%').translate({ x: this.shift }).opacity(this.opacityValue)
    }.width('100%').height('100%').clip(true)
      .onAreaChange((_old: Area, area: Area) => { this.span = Number(area.width); })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 16 })
        .onActionStart(() => { this.gesturePage = this.index; })
        .onActionUpdate((e: GestureEvent) => {
          if (this.motion && r.p.move && this.gesturePage === this.index) this.shift = tabPull(this.span, e.offsetX);
        })
        .onActionEnd((e: GestureEvent) => this.finish(e))
        .onActionCancel(() => this.center()))
  }
}

// Scroll positions last for one signed-in reader. The reader keeps the main
// section mounted behind a detail route, so only a second tap can reset it.
@ComponentV2
export struct SectionScroll {
  @Param @Require index: number;
  @BuilderParam content: () => void;
  private page = new Scroller();

  @Computed
  get reset(): number { return r.reselected; }

  @Computed
  get library(): string { return r.books?.library ?? ''; }

  @Monitor('reset', 'library')
  top(): void {
    if (r.tab !== this.index || r.routes.length) return;
    const short = (this.page.currentOffset()?.yOffset ?? 0) < r.height * 2;
    this.page.scrollTo({ xOffset: 0, yOffset: 0, animation: r.p.move && short });
    r.books?.positions.delete(this.index);
  }

  build() {
    Scroll(this.page) {
      this.content()
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
      .initialOffset({ yOffset: r.books?.positions.get(this.index) ?? 0 })
      .onDidScroll((_x: number, y: number) => {
        if (y && r.tab === this.index && r.books) {
          r.books.positions.set(this.index, Math.max(0, this.page.currentOffset().yOffset));
        }
      })
  }
}

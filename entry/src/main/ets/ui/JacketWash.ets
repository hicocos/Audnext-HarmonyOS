import { dye, JacketLight } from '../core/Jacket';
import { alpha } from './Theme';

@ComponentV2
export struct JacketWash {
  @Param @Require tones: JacketLight;
  @Param dark: boolean = false;
  @Param dock: boolean = false;
  @Local span: number = 0;
  @Local depth: number = 0;

  @Computed
  get side(): number { return Math.max(1, Math.min(this.span, this.depth)); }

  @Computed
  get left(): number { return this.span * (this.span > this.depth && !this.dock ? 0.24 : 0.5); }

  @Computed
  get top(): number { return this.depth * (this.span > this.depth ? 0.44 : 0.29); }

  @Builder
  pool(ink: string, x: number, y: number, spread: number, strength: number) {
    Column().width('100%').height('100%').radialGradient({
      center: [x, y], radius: this.side * spread, colors: [
        [alpha(dye(ink, this.dark), strength), 0], [alpha(dye(ink, this.dark), 0), 1]
      ]
    })
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').linearGradient({ angle: this.dock ? 135 : 161, colors: [
        [alpha(dye(this.tones.upper, this.dark), this.dock ? 0.32 : 0.28), 0],
        [alpha(dye(this.tones.lower, this.dark), this.dock ? 0.32 : 0.28), 1]
      ] })
      this.pool(this.tones.upper, this.left - 0.28 * this.side, this.top - 0.24 * this.side, 0.86, 0.64)
      this.pool(this.tones.accent, this.left + 0.30 * this.side, this.top, 0.68, 0.47)
      this.pool(this.tones.lower, this.left, this.top + this.side * 0.37, 0.76, 0.59)
    }.width('100%').height('100%').borderRadius(this.dock ? 38 : 0).clip(true)
      .onAreaChange((_: Area, area: Area) => {
        this.span = Number(area.width);
        this.depth = Number(area.height);
      }).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}

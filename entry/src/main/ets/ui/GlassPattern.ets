// Only the generated pattern responds to a touch. No screen capture or
// sampling of forms is needed. A stationary finger produces no extra frames.
@ObservedV2
class PatternTouch {
  @Trace x: number = 0;
  @Trace y: number = 0;
  @Trace down: boolean = false;

  clear(): void {
    this.down = false;
    this.x = 0;
    this.y = 0;
  }

  move(event: TouchEvent, active: boolean): void {
    const finger = event.touches[0];
    if (!active || !finger || event.type === TouchType.Cancel || event.type === TouchType.Up ||
      event.touches.length !== 1) {
      this.clear();
      return;
    }
    this.x = Math.round(finger.windowX);
    this.y = Math.round(finger.windowY);
    this.down = true;
  }
}

export const patternTouch = new PatternTouch();

const RADIUS = 105;
const DIAMETER = RADIUS * 2;

@ComponentV2
export struct GlassPattern {
  @Param dots: boolean = false;
  @Param dark: boolean = false;
  @Param moving: boolean = false;
  @Param accent: string = '#0A6B67';
  private field = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private lens = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  @Local sizeX: number = 0;
  @Local sizeY: number = 0;

  @Computed
  get following(): boolean { return this.moving && patternTouch.down; }

  @Computed
  get centerX(): number { return this.following ? patternTouch.x : -DIAMETER; }

  @Computed
  get centerY(): number { return this.following ? patternTouch.y : -DIAMETER; }

  private pool(ctx: CanvasRenderingContext2D, x: number, y: number, radius: number,
    color: string, opacity: number): void {
    const fill = ctx.createRadialGradient(x, y, 0, x, y, radius);
    fill.addColorStop(0, color);
    fill.addColorStop(1, '#00' + color.slice(1));
    ctx.fillStyle = fill;
    ctx.globalAlpha = opacity;
    ctx.fillRect(0, 0, this.sizeX, this.sizeY);
    ctx.globalAlpha = 1;
  }

  private wash(ctx: CanvasRenderingContext2D): void {
    const w = this.sizeX;
    const h = this.sizeY;
    const longest = Math.max(w, h);
    const base = ctx.createLinearGradient(0, 0, w, h);
    base.addColorStop(0, this.dark ? '#101D36' : '#DBEBFF');
    base.addColorStop(0.5, this.dark ? '#102032' : '#F6FBFF');
    base.addColorStop(1, this.dark ? '#0B152B' : '#E5EDFF');
    ctx.fillStyle = base;
    ctx.fillRect(0, 0, w, h);
    if (this.dark) {
      this.pool(ctx, w * 0.91, h * 0.05, longest * 0.54, '#03615F', 0.72);
      this.pool(ctx, -w * 0.08, h * 0.74, longest * 0.56, '#0A516F', 0.65);
      this.pool(ctx, w, h * 0.95, longest * 0.43, '#3E337C', 0.50);
    } else {
      this.pool(ctx, w * 0.86, h * 0.06, longest * 0.54, '#8CEBDD', 0.88);
      this.pool(ctx, w * 0.04, h * 0.38, longest * 0.32, '#FFF1E5', 0.73);
      this.pool(ctx, -w * 0.08, h * 0.86, longest * 0.49, '#92E5F0', 0.8);
      this.pool(ctx, w, h * 0.84, longest * 0.38, '#C9BAFF', 0.58);
    }
    this.pool(ctx, w * 0.12, 0, longest * 0.3, this.accent, 0.09);
  }

  private line(ctx: CanvasRenderingContext2D, x: number, y: number, horizontal: boolean, lens: boolean): void {
    const end = horizontal ? this.sizeX : this.sizeY;
    if (!lens) {
      ctx.moveTo(x, y);
      ctx.lineTo(horizontal ? end : x, horizontal ? y : end);
      return;
    }
    const anchor = horizontal ? this.centerX : this.centerY;
    const stop = anchor + RADIUS + 8;
    for (let i = anchor - RADIUS - 8; i <= stop; i += 7) {
      const dx = (horizontal ? i : x) - this.centerX;
      const dy = (horizontal ? y : i) - this.centerY;
      const power = Math.max(0, 1 - (dx * dx + dy * dy) / (RADIUS * RADIUS));
      const factor = 1 + 0.23 * power * power;
      if (i < anchor - RADIUS) ctx.moveTo(this.centerX + dx, this.centerY + dy);
      else ctx.lineTo(this.centerX + dx * factor, this.centerY + dy * factor);
    }
  }

  private mesh(ctx: CanvasRenderingContext2D, lens: boolean): void {
    const step = this.dots ? 16 : 27;
    const w = this.sizeX;
    const h = this.sizeY;
    const startX = (w / 2) % step;
    const startY = (h / 2) % step;
    const xmin = lens ? this.centerX - RADIUS - step : 0;
    const ymin = lens ? this.centerY - RADIUS - step : 0;
    const xmax = lens ? this.centerX + RADIUS + step : w;
    const ymax = lens ? this.centerY + RADIUS + step : h;
    const first = Math.max(0, Math.floor(xmin / step));
    const top = Math.max(0, Math.floor(ymin / step));
    const ink = this.dark ? '#B6EBFA' : '#295C80';
    if (!this.dots) {
      ctx.beginPath();
      for (let i = first; i * step <= xmax; i++) this.line(ctx, startX + i * step, 0, false, lens);
      for (let j = top; j * step <= ymax; j++) this.line(ctx, 0, startY + j * step, true, lens);
      ctx.strokeStyle = ink;
      ctx.lineWidth = 0.7;
      ctx.globalAlpha = this.dark ? 0.13 : 0.15;
      ctx.stroke();
    }
    ctx.beginPath();
    const radius = this.dots ? 1.05 : 0.84;
    for (let j = top; j * step <= ymax; j++) {
      if (!this.dots && j % 3 !== 0) continue;
      for (let i = first; i * step <= xmax; i++) {
        if (!this.dots && i % 3 !== 0) continue;
        let x = startX + i * step;
        let y = startY + j * step;
        if (lens) {
          const dx = x - this.centerX;
          const dy = y - this.centerY;
          const power = Math.max(0, 1 - (dx * dx + dy * dy) / (RADIUS * RADIUS));
          x += dx * 0.23 * power * power;
          y += dy * 0.23 * power * power;
        }
        ctx.moveTo(x + radius, y);
        ctx.arc(x, y, radius, 0, Math.PI * 2);
      }
    }
    ctx.fillStyle = ink;
    ctx.globalAlpha = this.dots ? 0.34 : 0.25;
    ctx.fill();
    ctx.globalAlpha = 1;
  }

  @Monitor('dots', 'dark', 'accent', 'sizeX', 'sizeY')
  paint(): void {
    if (this.sizeX < 1 || this.sizeY < 1 || !this.field.width) return;
    this.wash(this.field);
    this.mesh(this.field, false);
    this.bend();
  }

  @Monitor('centerX', 'centerY')
  bend(): void {
    if (!this.following || !this.lens.width || !this.sizeX || !this.sizeY) return;
    const ctx = this.lens;
    ctx.clearRect(0, 0, DIAMETER, DIAMETER);
    ctx.save();
    ctx.beginPath();
    ctx.arc(RADIUS, RADIUS, RADIUS, 0, 2 * Math.PI);
    ctx.clip();
    ctx.translate(RADIUS - this.centerX, RADIUS - this.centerY);
    this.wash(ctx);
    this.mesh(ctx, true);
    this.pool(ctx, this.centerX, this.centerY, RADIUS, '#FFFFFF', this.dark ? 0.08 : 0.31);
    ctx.restore();
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Canvas(this.field).width('100%').height('100%').onReady(() => this.paint())
        .onAreaChange((_old: Area, area: Area) => {
          this.sizeX = Number(area.width);
          this.sizeY = Number(area.height);
        })
      if (this.moving) {
        Canvas(this.lens).width(DIAMETER).height(DIAMETER).onReady(() => this.bend())
          .translate({ x: this.centerX - RADIUS, y: this.centerY - RADIUS })
      }
    }.width('100%').height('100%').clip(true).hitTestBehavior(HitTestMode.None)
  }
}

import { AnimatorResult } from '@kit.ArkUI';
import { alpha, glyph, mix, Palette } from './Theme';

function enamel(ink: string, dark: boolean): string {
  if (!dark) return ink;
  const channels = [1, 3, 5].map((p: number) => parseInt(ink.slice(p, p + 2), 16));
  const floor = Math.min(channels[0], channels[1], channels[2]) * 0.82;
  return '#' + channels.map((c: number) => Math.round((c - floor) * 0.78).toString(16).padStart(2, '0')).join('');
}

@ComponentV2
export struct TransportSymbol {
  @Param @Require palette: Palette;
  @Param pause: boolean = false;
  @Param replay: boolean = false;
  @Param main: boolean = false;
  @Param diameter: number = 44;
  private canvas = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private motion?: AnimatorResult;
  private phase = 0;
  private active = false;

  aboutToAppear(): void {
    this.phase = this.pause ? 1 : 0;
    this.active = true;
  }

  aboutToDisappear(): void {
    this.active = false;
    this.motion?.cancel();
    this.motion = undefined;
  }

  @Monitor('pause', 'replay', 'palette')
  change(): void {
    this.motion?.cancel();
    this.motion = undefined;
    const from = this.phase;
    const to = this.pause ? 1 : 0;
    if (!this.palette.clear || !this.palette.move || this.replay || from === to || !this.active) {
      this.phase = to;
      this.draw(1);
      return;
    }
    const animation = this.getUIContext().createAnimator({ duration: 485, easing: 'linear', delay: 0,
      fill: 'forwards', direction: 'normal', iterations: 1, begin: 0, end: 1 });
    this.motion = animation;
    animation.onFrame = (value: number) => {
      if (this.motion !== animation) return;
      const f = Math.min(1, value * 485 / 225);
      this.phase = from + (to - from) * f * f * (3 - 2 * f);
      this.draw(value);
    };
    animation.onFinish = () => {
      if (this.motion !== animation) return;
      this.motion = undefined;
      this.phase = to;
      this.draw(1);
    };
    animation.play();
  }

  private button(ctx: CanvasRenderingContext2D, radius: number): void {
    const color = enamel(this.palette.primary, this.palette.dark);
    const body = ctx.createRadialGradient(-0.22 * radius, -0.38 * radius, 0, -0.22 * radius, -0.38 * radius, radius * 1.42);
    body.addColorStop(0, mix(color, '#FFFFFF', 0.24));
    body.addColorStop(0.39, color);
    body.addColorStop(0.77, mix(color, '#000000', 0.26));
    body.addColorStop(0.94, mix(color, '#FFFFFF', 0.16));
    body.addColorStop(1, '#B0FFFFFF');
    const edge = ctx.createRadialGradient(0, 0, 0, 0, 0, radius);
    edge.addColorStop(0.65, '#00FFFFFF');
    edge.addColorStop(0.87, '#13FFFFFF');
    edge.addColorStop(0.95, '#3BFFFFFF');
    edge.addColorStop(1, '#C2FFFFFF');
    ctx.beginPath();
    ctx.arc(0, 0, radius, 0, 2 * Math.PI);
    ctx.fillStyle = body;
    ctx.fill();
    ctx.fillStyle = edge;
    ctx.fill();
  }

  // The halves meet at rest and separate into two pause bars. Keep a single
  // accessible control throughout the transition, including rapid toggles.
  private half(left: number, right: number, high: number, low: number, center: number): void {
    const p = this.phase;
    const x = left * (1 - p) + (center - 0.48) * p;
    const y = right * (1 - p) + (center + 0.48) * p;
    const a = high * (1 - p) + 6.35 * p;
    const b = low * (1 - p) + 6.35 * p;
    const ctx = this.canvas;
    ctx.beginPath();
    ctx.moveTo(x, -a);
    ctx.lineTo(y, -b);
    ctx.lineTo(y, b);
    ctx.lineTo(x, a);
    ctx.closePath();
    ctx.fill();
    ctx.stroke();
  }

  private draw(progress: number): void {
    const ctx = this.canvas;
    const radius = Math.min(ctx.width, ctx.height) / 2;
    if (!this.active || !this.palette.clear || radius <= 0) return;
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.save();
    ctx.translate(ctx.width * 0.5, ctx.height * 0.5);
    if (this.main) this.button(ctx, radius);
    if (progress < 1) {
      const start = (-110 + 245 * (1 - Math.pow(1 - progress, 2))) * Math.PI / 180;
      ctx.lineWidth = 1.6;
      for (let i = 0; i < 16; i++) {
        ctx.strokeStyle = alpha('#FFFFFF', 0.84 * Math.sin(Math.PI * progress) * Math.sin(Math.PI * i / 16));
        ctx.beginPath();
        ctx.arc(0, 0, radius - 1.5, start + i * 0.075, start + (i + 1) * 0.075);
        ctx.stroke();
      }
    }
    if (!this.replay) {
      const scale = (this.main ? 34 : 25) / 23 * (1 - 0.424 * this.phase * (1 - this.phase));
      ctx.scale(scale, scale);
      ctx.fillStyle = '#FFFFFF';
      ctx.strokeStyle = '#FFFFFF';
      ctx.lineWidth = 3.72 + 1.2 * this.phase;
      ctx.lineJoin = 'round';
      this.half(-5.35, 0.55, 7.15, 3.88, -5.03);
      this.half(0.55, 7.5, 3.88, 0.02, 5.03);
    }
    ctx.restore();
  }

  build() {
    Stack() {
      if (this.palette.clear) {
        Canvas(this.canvas).width('100%').height('100%').onReady(() => this.draw(1))
      }
      if (!this.palette.clear || this.replay) {
        glyph({ icon: this.replay ? $r('app.media.ic_replay') : this.pause ? $r('app.media.ic_pause') :
          $r('app.media.ic_play_arrow'), color: !this.main || this.palette.clear ? '#FFFFFF' : this.palette.onPrimary,
          size: this.main ? this.palette.glass ? 34 : 38 : this.palette.glass ? 25 : 28 })
      }
    }.width(this.diameter).height(this.diameter).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}

import { r } from '../model/Reader';
import { alpha } from './Theme';

const wave = [3, 7, 10, 6, 12, 17, 14, 22, 14, 9, 6, 11, 14, 9, 7, 6, 9, 13, 16, 9, 5, 8, 4];

// Draw only the bundled sample twice. The movable lens neither snapshots the
// screen nor changes playback, and never reads text inputs behind the sheet.
@ComponentV2
export struct GlassSample {
  @Param liquid: boolean = false;
  private focusAt: number = 0.46;
  private canvas = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  @Computed
  get clearGlass(): boolean { return this.liquid && !r.prefs.solid; }

  @Computed
  get paletteKey(): string { return r.p.primary + r.p.muted + this.clearGlass; }

  private track(): void {
    const ctx = this.canvas;
    const left = ctx.width * 0.045 + 7;
    const right = ctx.width - left;
    const y = ctx.height / 2;
    ctx.fillStyle = r.p.primary;
    ctx.beginPath();
    ctx.arc(left + 11, y, 11, 0, Math.PI * 2);
    ctx.fill();
    ctx.fillStyle = r.p.onPrimary;
    ctx.beginPath();
    ctx.moveTo(left + 8.5, y - 5);
    ctx.lineTo(left + 16, y);
    ctx.lineTo(left + 8.5, y + 5);
    ctx.closePath();
    ctx.fill();
    ctx.fillStyle = r.p.ink;
    ctx.beginPath();
    ctx.moveTo(right - 12, y - 5);
    ctx.lineTo(right - 5, y);
    ctx.lineTo(right - 12, y + 5);
    ctx.closePath();
    ctx.fill();
    ctx.fillRect(right - 4, y - 5, 1.8, 10);
    const pitch = (right - left - 47) / wave.length;
    if (pitch <= 0) return;
    ctx.lineCap = 'round';
    ctx.lineWidth = Math.min(2.5, pitch * 0.68);
    for (let i = 0; i < wave.length; i++) {
      const x = left + 27 + (i + 0.5) * pitch;
      const half = wave[i] * 0.47;
      ctx.strokeStyle = i < 12 ? r.p.primary : alpha(r.p.muted, 0.57);
      ctx.beginPath();
      ctx.moveTo(x, y - half);
      ctx.lineTo(x, y + half);
      ctx.stroke();
    }
  }

  @Monitor('paletteKey')
  renderWave(): void {
    const ctx = this.canvas;
    if (!ctx.width || !ctx.height) return;
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    this.track();
    if (!this.clearGlass) return;
    const x = ctx.width * this.focusAt;
    const y = ctx.height / 2;
    ctx.save();
    ctx.beginPath();
    ctx.arc(x, y, 17, 0, Math.PI * 2);
    ctx.clip();
    ctx.clearRect(x - 18, y - 18, 36, 36);
    ctx.fillStyle = alpha(r.p.surface, 0.32);
    ctx.fillRect(x - 18, y - 18, 36, 36);
    ctx.translate(x, y);
    ctx.scale(1.42, 1.42);
    ctx.translate(-x, -y);
    this.track();
    ctx.restore();
    const glare = ctx.createLinearGradient(x - 14, y - 14, x + 14, y + 14);
    glare.addColorStop(0, '#FFFFFFFF');
    glare.addColorStop(0.4, '#56FFFFFF');
    glare.addColorStop(0.78, alpha(r.p.primary, 0.3));
    glare.addColorStop(1, '#FAFFFFFF');
    ctx.strokeStyle = glare;
    ctx.lineWidth = 2.2;
    ctx.beginPath();
    ctx.arc(x, y, 16, 0, Math.PI * 2);
    ctx.stroke();
  }

  private drag(e: GestureEvent): void {
    if (!this.clearGlass || !r.p.move || !this.canvas.width || !e.fingerList[0]) return;
    this.focusAt = Math.min(0.84, Math.max(0.16, e.fingerList[0].localX / this.canvas.width));
    this.renderWave();
  }

  build() {
    Stack() {
      if (this.clearGlass) {
        Image(r.p.dark ? $r('app.media.tide_night') : $r('app.media.tide_day'))
          .width('100%').height('100%').objectFit(ImageFit.Cover).draggable(false)
      }
      Row().width('91%').height(40).borderRadius(this.liquid ? 20 : 10)
        .backgroundColor(this.clearGlass ? alpha(r.p.surface, 0.54) : r.p.surface)
        .border({ width: this.clearGlass ? 1 : 0, color: '#A6FFFFFF' })
      Canvas(this.canvas).width('100%').height('100%').onReady(() => this.renderWave())
        .onAreaChange(() => this.renderWave())
    }.width('100%').height(76).borderRadius(12).clip(true).backgroundColor(r.p.light)
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: this.clearGlass && r.p.move ? 4 : 10000 })
        .onActionStart((event: GestureEvent) => this.drag(event))
        .onActionUpdate((event: GestureEvent) => this.drag(event)))
  }
}

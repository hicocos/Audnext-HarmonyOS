import { Book } from '../core/Models';
import { Artwork } from '../platform/Artwork';
import { r } from '../model/Reader';
import { mix } from './Theme';

export function artSeed(title: string): number {
  let raw = 0;
  for (let i = 0; i < title.length; ++i) raw = (Math.imul(31, raw) + title.charCodeAt(i)) | 0;
  return (raw ^ (raw >>> 16)) >>> 0;
}

const skies: string[] = ['#355580', '#147072', '#AC553A', '#6E4773', '#456099', '#8D713E', '#424A86', '#236271'];
const sea: string[] = ['#152842', '#103739', '#472827', '#32243A', '#1A2943', '#3C352B', '#232841', '#163239'];

export function coverTint(title: string): string {
  return skies[artSeed(title) % skies.length];
}

// A locally drawn jacket for books without artwork, stable across page sizes and devices.
@ComponentV2
struct Illustration {
  @Param @Require title: string;
  @Param showTitle: boolean = true;
  @Local side: number = 0;
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private draw(): void {
    const ctx = this.canvas;
    if (ctx.width <= 0 || ctx.height <= 0) return;
    const seed = artSeed(this.title);
    const sky = coverTint(this.title);
    const ink = sea[seed % sea.length];
    ctx.clearRect(0, 0, ctx.width, ctx.height);
    ctx.save();
    ctx.scale(ctx.width / 200, ctx.height / 200);
    const wash = ctx.createLinearGradient(0, 0, 0, 200);
    wash.addColorStop(0, sky);
    wash.addColorStop(0.72, mix(sky, '#EAC596', 0.4));
    wash.addColorStop(1, ink);
    ctx.fillStyle = wash;
    ctx.fillRect(0, 0, 200, 200);
    if (/星|夜|月|银河/.test(this.title)) {
      for (let i = 1; i <= 34; ++i) {
        ctx.fillStyle = i % 3 === 0 ? '#A8FFEFD6' : '#69FFEFD6';
        ctx.fillRect((seed + i * 37) % 195, 3 + (seed % 137 + i * i * 23) % 98, 1.2, 1.2);
      }
    }
    ctx.fillStyle = '#FFDC99';
    ctx.beginPath();
    ctx.arc(142 + seed % 12, 66 + seed % 17, 24 + seed % 8, 0, Math.PI * 2);
    ctx.fill();
    for (let layer = 0; layer < 4; layer++) {
      const base = 88 + layer * 21;
      ctx.fillStyle = mix(sky, ink, (layer + 1) / 4);
      ctx.globalAlpha = layer === 3 ? 1 : 0.73;
      ctx.beginPath();
      ctx.moveTo(-1, 201);
      ctx.lineTo(-1, base + 7);
      if ((seed % 3) === 0) {
        ctx.lineTo(31 + layer * 14, base - 8);
        ctx.lineTo(88, base + 16);
        ctx.lineTo(150 - layer * 7, base - 21);
        ctx.lineTo(201, base + 10);
      } else {
        ctx.bezierCurveTo(41, base - 21, 67, base + 32, 116, base - 2);
        ctx.bezierCurveTo(151, base - 27, 177, base - 16, 201, base + 15);
      }
      ctx.lineTo(201, 201);
      ctx.closePath();
      ctx.fill();
    }
    ctx.restore();
  }

  @Monitor('title')
  repaint(): void {
    this.draw();
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Canvas(this.canvas).width('100%').height('100%').onReady(() => this.draw())
      if (this.showTitle && this.side >= 46) {
        Text(this.title).width('100%').padding({ left: '8%', right: '7%', top: '9%' })
          .fontColor('#FFF6D9').fontWeight(FontWeight.Bold).fontFamily('serif')
          .fontSize(Math.max(7, Math.min(this.side / (this.title.length <= 5 ? 7.7 : 10), 36)) + 'vp')
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }.width('100%').height('100%').backgroundColor(coverTint(this.title))
      .onAreaChange((_old: Area, area: Area) => { this.side = Number(area.width); this.draw(); })
  }
}

@ComponentV2
export struct Cover {
  @Param @Require book: Book;
  @Param large: boolean = false;
  @Param contain: boolean = false;
  @Param radius: number = 11;
  @Param lettering: boolean = true;
  @Event onInk: (color: string) => void = () => {};
  @Local art?: Artwork;
  private generation: number = 0;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.generation++;
  }

  @Computed
  get connected(): boolean { return r.connected; }

  @Monitor('book', 'large', 'connected')
  changed(): void {
    this.load();
  }

  private async load(): Promise<void> {
    const generation = ++this.generation;
    const path = this.book.cover?.url;
    const cache = r.art;
    this.art = undefined;
    if (path && cache) {
      const image = await cache.load(path, this.large, !this.connected);
      if (generation !== this.generation || cache !== r.art) return;
      this.art = image;
    }
    this.onInk(this.art?.tint ?? coverTint(this.book.title));
  }

  build() {
    Stack() {
      if (this.art) {
        Image(this.art.pixels).width('100%').height('100%').objectFit(this.contain ? ImageFit.Contain : ImageFit.Cover).draggable(false)
      } else {
        Illustration({ title: this.book.title, showTitle: this.lettering })
      }
    }.width('100%').height('100%').backgroundColor(this.contain ? Color.Transparent : r.p.light)
      .borderRadius(this.radius).clip(true).accessibilityText(this.book.title)
  }
}

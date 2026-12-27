import { CoverHalo } from './SoundLight';
import { JacketLight } from '../core/Jacket';
import { Book } from '../core/Models';
import { Artwork } from '../platform/Artwork';
import { r } from '../model/Reader';
import { alpha, mix } from './Theme';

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

export function illustrationLight(title: string): JacketLight {
  const lower = sea[artSeed(title) % sea.length];
  return { upper: coverTint(title), lower: mix(lower, '#6099B3', 0.32), accent: '#FFD88A' };
}

// Extend only the first and last pixels of a print to fill a fixed shelf
// cell. The central image uses its real proportions, including edge text.
@ComponentV2
struct CoverMargin {
  @Param @Require art: Artwork;
  private brush = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  @Monitor('art')
  paint(): void {
    const ctx = this.brush;
    const w = ctx.width;
    const h = ctx.height;
    const size = this.art;
    if (!w || !h || !size.width || !size.height) return;
    const scale = Math.min(w / size.width, h / size.height);
    const x = (w - size.width * scale) / 2;
    const y = (h - size.height * scale) / 2;
    ctx.clearRect(0, 0, w, h);
    if (y > 0.5) {
      ctx.drawImage(size.pixels, 0, 0, size.width, 1, 0, 0, w, y + 1);
      ctx.drawImage(size.pixels, 0, size.height - 1, size.width, 1, 0, h - y - 1, w, y + 1);
    } else if (x > 0.5) {
      ctx.drawImage(size.pixels, 0, 0, 1, size.height, 0, 0, x + 1, h);
      ctx.drawImage(size.pixels, size.width - 1, 0, 1, size.height, w - x - 1, 0, x + 1, h);
    }
  }

  build() {
    Canvas(this.brush).width('100%').height('100%').onReady(() => this.paint())
      .onAreaChange(() => this.paint()).accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
  }
}

@ComponentV2
export struct Cover {
  @Param @Require book: Book;
  @Param large: boolean = false;
  @Param contain: boolean = false;
  @Param fitted: boolean = false;
  @Param shelf: boolean = false;
  @Local span: number = 0;
  @Local depth: number = 0;
  @Event onLight: (tones: JacketLight) => void = () => {};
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
    if (this.art) {
      const tint = this.art.tint;
      this.onLight(this.art.light ?? { upper: tint, lower: mix(tint, '#102E43', 0.3), accent: mix(tint, '#B9E2E3', 0.3) });
    } else this.onLight(illustrationLight(this.book.title));
  }

  @Computed
  get ratio(): number {
    return this.art ? Math.max(0.25, Math.min(4, this.art.width / this.art.height)) : 1;
  }

  @Computed
  get printWidth(): number {
    return this.fitted && this.span ? Math.min(this.span, this.depth * this.ratio) : this.span;
  }

  @Computed
  get printHeight(): number {
    return this.fitted && this.depth ? Math.min(this.depth, this.span / this.ratio) : this.depth;
  }

  @Computed
  get corner(): number {
    return this.fitted || this.shelf ? Math.max(3, Math.min(this.printWidth, this.printHeight) * (this.large ? 0.07 : 0.09)) :
      this.radius;
  }

  @Builder
  edge() {
    Row().width('100%').height('100%')
      .linearGradient({ angle: 180, colors: [['#4AFFFFFF', 0], ['#09FFFFFF', 0.038], ['#00FFFFFF', 0.08],
        ['#00FFFFFF', 0.926], ['#20051830', 0.985], ['#2EFFFFFF', 1]] })
      .border({ color: { top: '#D6FFFFFF', right: '#73FFFFFF', bottom: '#A6FFFFFF', left: '#66FFFFFF' },
        width: this.large ? 1.3 : 0.85, radius: this.corner })
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
  }

  build() {
    Stack() {
      Stack() {
        if (this.art) {
          if (this.shelf) { CoverMargin({ art: this.art }) }
          if (r.p.clear && this.fitted && !this.shelf) {
            Image(this.art.pixels).width('100%').height('100%').objectFit(ImageFit.Cover)
              .scale({ x: 1.059, y: 1.059 }).draggable(false).accessibilityLevel('no')
          }
          Image(this.art.pixels).width('100%').height('100%')
            .objectFit(this.contain || this.shelf ? ImageFit.Contain : ImageFit.Cover)
            .borderRadius(this.corner).draggable(false)
            .padding(this.fitted && r.p.clear ? Math.min(5.4, Math.max(1.4, Math.min(this.printHeight, this.printWidth) * 0.022)) : 0)
        } else {
          Illustration({ title: this.book.title, showTitle: this.lettering })
        }
        if ((this.fitted || this.shelf) && r.p.clear) { this.edge() }
        if (this.fitted && this.large && r.p.clear && !(r.prefs.bedtime && r.expanded)) {
          CoverHalo({ ink: this.art?.light?.upper ?? this.art?.tint ?? coverTint(this.book.title),
            corner: this.corner, live: this.book.item_id === r.audio.book?.item_id })
        }
      }.width(this.fitted && this.printWidth ? this.printWidth : '100%')
        .height(this.fitted && this.printHeight ? this.printHeight : '100%')
        .backgroundColor(this.contain ? Color.Transparent : r.p.light).borderRadius(this.corner).clip(true)
        .shadow({ radius: r.p.clear && (this.fitted || this.shelf) ? this.large ? 10 : 3 : 0,
          color: alpha('#06223E', this.large ? 0.39 : 0.22), offsetY: this.fitted ? 3 : 0 })
    }.width('100%').height('100%').accessibilityText(this.book.title).onAreaChange((_: Area, area: Area) => {
      if (this.fitted || this.shelf) {
        this.span = Number(area.width);
        this.depth = Number(area.height);
      }
    })
  }
}

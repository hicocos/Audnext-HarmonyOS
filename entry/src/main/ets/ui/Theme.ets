import { GlassPattern } from './GlassPattern';
import { Preferences } from '../core/Preferences';

import { adaptiveColor } from '../core/Colors';

interface GlyphArgs {
  icon: Resource;
  color: string;
  size?: number;
}

interface ActionArgs {
  icon: Resource;
  label: string;
  color: string;
  tap: () => void;
  size?: number;
  liked?: boolean;
}

interface LogoArgs {
  p: Palette;
  size?: number;
}

interface CaptionArgs {
  text: string;
  color: string;
  size?: number;
}

interface PillArgs {
  text: string;
  icon: Resource;
  p: Palette;
  tap: () => void;
}
export const swatches: string[] = ['#00695C', '#175E95', '#6950A3', '#944927'];
const moonlight: string[] = ['#83DCC6', '#92CAFF', '#CDBAFF', '#FFB58F'];
export const accents: string[] = ['松绿', '海蓝', '紫藤', '秋枫', '系统'];

export function alpha(color: string, opacity: number): string {
  return '#' + Math.round(255 * Math.max(0, Math.min(1, opacity))).toString(16).padStart(2, '0') + color.slice(-6);
}

export function mix(a: string, b: string, ratio: number): string {
  let s = '#';
  for (let i = 1; i < 7; i += 2) {
    const start = parseInt(a.slice(i, i + 2), 16);
    const end = parseInt(b.slice(i, i + 2), 16);
    s += Math.round(start + (end - start) * ratio).toString(16).padStart(2, '0');
  }
  return s;
}

export class Palette {
  static animateIcons = true;
  dark: boolean;
  glass: boolean;
  background: number;
  clear: boolean;
  move: boolean;
  ink: string;
  muted: string;
  primary: string;
  onPrimary: string;
  word: string;
  paper: string;
  surface: string;
  card: string;
  light: string;
  selected: string;
  hairline: string;
  danger: string;
  orange: string;
  night: boolean;

  constructor(p: Preferences = new Preferences(), systemDark: boolean = false, player: boolean = false,
    systemColor: number = 0x366CA8) {
    const bed = p.bedtime && player;
    const dark = bed || p.mode === 2 || (p.mode === 0 && systemDark);
    this.night = bed || (dark && p.black);
    this.dark = dark;
    this.glass = p.liquid;
    this.background = p.background;
    this.clear = p.liquid && !p.solid;
    this.move = !p.reduce;
    this.ink = bed ? '#DFD4C9' : dark ? '#E5F2EC' : '#162D28';
    this.muted = bed ? '#B7AB9F' : dark ? (p.liquid ? '#BCD5CC' : '#A7BEB6') : (p.liquid ? '#3C514B' : '#596D67');
    const accent = p.accent === 4 ? adaptiveColor(systemColor, dark) :
      (dark ? moonlight : swatches)[p.accent] ?? swatches[0];
    this.primary = bed ? '#E1B483' : p.liquid && !dark ? mix(accent, this.ink, 0.12) : accent;
    this.onPrimary = bed ? '#30200F' : dark ? '#00382F' : '#FFFFFF';
    this.word = mix(this.primary, this.muted, 0.25);
    this.paper = this.night ? '#000000' : dark ? '#0F1917' : '#F9FBF8';
    this.surface = bed ? '#1E1B18' : dark ? '#192A25' : '#FFFFFF';
    this.card = this.clear ? (dark ? '#AD192A28' : '#A9FFFFFF') : this.surface;
    this.light = bed ? '#30271F' : dark ? '#263C36' : '#E9F0EC';
    this.selected = mix(this.surface, this.primary, dark ? 0.24 : 0.17);
    this.hairline = dark ? '#314740' : '#DAE5DF';
    this.danger = dark ? '#FFB4AB' : '#A92F2E';
    this.orange = dark ? '#FFAE7B' : '#A44922';
    if (p.liquid && p.accent === 0 && !bed) {
      this.ink = dark ? '#F0F8FF' : '#112D3C';
      this.muted = mix(dark ? '#A8C4D6' : '#49677B', this.ink, dark ? 0.32 : 0.44);
      this.primary = dark ? '#6BE5CF' : mix('#007569', this.ink, 0.15);
      this.onPrimary = dark ? '#003932' : '#FFFFFF';
      this.word = mix(this.primary, this.muted, 0.25);
      this.paper = this.night ? '#000000' : dark ? '#0B1C2D' : '#F2F9FC';
      this.surface = this.night ? '#101619' : dark ? '#102134' : '#FFFFFF';
      this.light = this.night ? '#192125' : dark ? '#192F43' : '#E7F2F7';
      this.selected = dark ? '#124D4B' : '#B1F4E5';
      this.hairline = dark ? '#36566C' : '#C5DDE4';
      this.card = this.clear ? dark ? '#AD102134' : '#AAFFFFFF' : this.surface;
    }
  }
}

// A translucent edge around a live ArkUI backdrop. The opaque path avoids sampling the wallpaper.
export class Glass implements AttributeModifier<CommonAttribute> {
  private colors: Palette;
  private radius: number;
  private fill: string;
  private blur: number;

  constructor(p: Palette, radius: number = 24, fill: string = '', blur: number = 12) {
    this.colors = p;
    this.radius = radius;
    this.fill = fill;
    this.blur = blur;
  }

  applyNormalAttribute(attr: CommonAttribute): void {
    const p = this.colors;
    const ring = p.clear ? (p.dark ? '#48FFFFFF' : '#BCFFFFFF') : p.hairline;
    const base = p.clear ? (p.dark ? '#54283636' : '#43FFFFFF') : p.surface;
    const glow = p.clear ? (p.dark ? '#20FFFFFF' : '#48FFFFFF') : '#00FFFFFF';
    attr.borderRadius(this.radius)
      .backgroundColor(this.fill || base)
      .backdropBlur(p.clear ? this.blur : 0)
      .linearGradient({ angle: 180, colors: [[glow, 0], ['#00FFFFFF', 0.23],
        ['#00FFFFFF', 0.68], [p.clear ? '#11184E4C' : '#00000000', 0.89], [glow, 1]] })
      .border({ width: p.clear ? 1.05 : 0.6, color: ring, radius: this.radius })
      .shadow({ radius: p.clear ? 10 : 0, offsetY: 2.5, color: p.clear ? '#20244F52' : '#00000000' })
  }

  applyPressedAttribute(attr: CommonAttribute): void {
    const p = this.colors;
    if (!p.move || !p.glass) return;
    attr.linearGradient({ angle: 160, colors: [[p.dark ? '#32FFFFFF' : '#74FFFFFF', 0],
      [alpha(p.primary, 0.09), 0.64], [p.dark ? '#20FFFFFF' : '#60FFFFFF', 1]] })
      .shadow({ radius: 5, offsetY: 1, color: '#18244F52' })
  }
}

@ComponentV2
export struct Backdrop {
  @Param p: Palette = new Palette();
  @Param wash: number = 0;
  @Param login: boolean = false;
  @Param active: boolean = true;
  @Local span: number = 0;
  @Local depth: number = 0;

  @Computed
  get wide(): boolean { return this.span > this.depth; }

  @Computed
  get paintingWidth(): number {
    return Math.max(this.span, this.depth * (this.wide ? 1.5 : 3 / 7));
  }

  @Computed
  get paintingHeight(): number {
    return this.paintingWidth / (this.wide ? 1.5 : 3 / 7);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.p.clear && !this.p.night) {
        if (this.login) {
          Image(this.wide ? $r('app.media.harbor_wide') : $r('app.media.harbor'))
            .width(this.paintingWidth).height(this.paintingHeight).objectFit(ImageFit.Fill).draggable(false)
            .position({ x: (this.span - this.paintingWidth) * (this.wide ? 0.28 : 0.5),
              y: this.wide ? (this.depth - this.paintingHeight) * 0.41 : 0 })
          if (this.p.dark) { Column().width('100%').height('100%').backgroundColor('#5504172C') }
        } else if (this.p.background === 0 || this.p.background === 1) {
          // Keep scroll state on background pages, but allocate a pattern
          // canvas only for the visible route.
          if (this.active) {
            GlassPattern({ dots: this.p.background === 1, dark: this.p.dark, moving: this.p.move, accent: this.p.primary })
          }
        } else {
          Image(this.p.dark ? this.wide ? $r('app.media.tide_night_wide') : $r('app.media.tide_night') :
            this.wide ? $r('app.media.tide_day_wide') : $r('app.media.tide_day'))
            .width('100%').height('100%').objectFit(ImageFit.Fill).draggable(false)
        }
      }
      if (this.wash > 0) {
        Column().width('100%').height('100%').backgroundColor(alpha(this.p.paper, this.wash))
      }
    }.width('100%').height('100%').backgroundColor(this.login && this.p.clear ? '#081E2C' : this.p.paper)
      .onAreaChange((_prior: Area, next: Area) => {
        this.span = Number(next.width);
        this.depth = Number(next.height);
      }).clip(true).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}

const colors = new Map<string, ColorFilter>();

function inkFilter(color: string): ColorFilter {
  const cached = colors.get(color);
  if (cached) return cached;
  const rgb = color.slice(-6);
  const ink = new ColorFilter([
    0, 0, 0, 0, parseInt(rgb.slice(0, 2), 16) / 255,
    0, 0, 0, 0, parseInt(rgb.slice(2, 4), 16) / 255,
    0, 0, 0, 0, parseInt(rgb.slice(4), 16) / 255,
    0, 0, 0, color.length === 9 ? parseInt(color.slice(1, 3), 16) / 255 : 1, 0
  ]);
  if (colors.size < 64) colors.set(color, ink);
  return ink;
}

@Builder
export function glyph($$: GlyphArgs) {
  Image($$.icon).width(($$.size ?? 24)).height(($$.size ?? 24)).objectFit(ImageFit.Contain).fillColor($$.color).colorFilter(inkFilter($$.color))
    .draggable(false).focusable(false).accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
}

@ComponentV2
struct IconAction {
  @Param @Require symbol: Resource;
  @Param @Require ink: string;
  @Param @Require label: string;
  @Param extent: number = 24;
  @Event trigger: () => void = () => {};
  @Local pressing: boolean = false;
  @Param liked: boolean = false;
  @Local pulse: number = 1;

  @Monitor('liked')
  accepted(): void {
    if (!this.liked || !Palette.animateIcons) {
      this.pulse = 1;
      return;
    }
    this.pulse = 1.23;
    this.getUIContext().animateTo({ duration: 320, curve: Curve.EaseOut }, () => { this.pulse = 1; });
  }

  build() {
    Button({ type: ButtonType.Circle }) {
      glyph({ icon: this.symbol, color: this.ink, size: this.extent * this.pulse })
    }.width(46).height(46).padding(0).backgroundColor(Color.Transparent)
      .scale({ x: this.pressing ? 0.88 : 1, y: this.pressing ? 0.88 : 1 })
      .animation({ duration: Palette.animateIcons ? this.pressing ? 90 : 155 : 0, curve: Curve.EaseOut })
      .accessibilityText(this.label).onClick(() => this.trigger())
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Down) this.pressing = Palette.animateIcons;
        if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.pressing = false;
      })
  }
}

@Builder
export function action($$: ActionArgs) {
  IconAction({ symbol: $$.icon, label: $$.label, ink: $$.color, extent: ($$.size ?? 24), liked: $$.liked ?? false, trigger: $$.tap })
}

@Builder
export function logo($$: LogoArgs) {
  Row({ space: 6 }) {
    Image($r('app.media.brand')).width(($$.size ?? 35)).height(($$.size ?? 35)).draggable(false)
    Text('Audnext').fontSize(($$.size ?? 35) < 33 ? 20 : 23).fontWeight(600).letterSpacing(-1.0)
      .fontColor($$.p.word).maxLines(1)
  }
}

@Builder
export function caption($$: CaptionArgs) {
  Text($$.text).fontSize(($$.size ?? 14)).fontColor($$.color).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
}

@Builder
export function pill($$: PillArgs) {
  Button({ type: ButtonType.Capsule }) {
    Row({ space: 5 }) {
      glyph({ icon: $$.icon, color: $$.p.onPrimary, size: 18 })
      Text($$.text).fontSize(14).fontWeight(FontWeight.Medium).fontColor($$.p.onPrimary).maxLines(1)
    }.padding({ left: 13, right: 13 })
  }.height(47).padding(0).backgroundColor($$.p.clear ? alpha($$.p.primary, 0.89) : $$.p.primary)
    .shadow({ radius: 6, offsetY: 3, color: '#2808322C' }).accessibilityText($$.text).onClick($$.tap)
}

import { TransportSymbol } from './TransportSymbol';
import { JacketLight } from '../core/Jacket';
import { JacketWash } from './JacketWash';
import { DockReflection } from './SoundLight';
import { Book } from '../core/Models';
import { r } from '../model/Reader';
import { alpha, Glass, glyph } from './Theme';
import { Cover } from './Cover';
import { bookPosition } from './Common';

interface CenterArgs {
  book?: Book;
}

@ComponentV2
export struct Dock {
  @Local span: number = 0;
  @Local light?: JacketLight;
  @Local lit: string = '';
  @Local held: number = -1;

  private open(play: boolean): void {
    if (r.lead() || r.audio.error || r.player?.requestedItem) r.expand(play && !r.audio.error);
    else r.select(1);
  }

  private description(book?: Book): string {
    if (r.audio.error) return '查看播放问题';
    if (!book) return '去发现';
    const action = r.audio.message === '已听完' ? '重新收听并展开播放器' : r.audio.requested ? '展开播放器' :
      r.audio.book || r.books?.continued.length ? '继续收听并展开播放器' : '开始收听并展开播放器';
    return action + '《' + book.title + '》';
  }

  @Builder
  tab(index: number, label: string, icon: Resource, solid: Resource) {
    Column({ space: 3 }) {
      glyph({ icon: r.tab === index ? solid : icon, color: r.tab === index ? r.p.primary : r.p.ink, size: r.p.glass ? 24 : 26 })
      Text(label).fontSize(r.p.glass ? 12 : 13).fontWeight(r.tab === index ? FontWeight.Bold : FontWeight.Medium)
        .maxLines(1).fontColor(r.tab === index ? r.p.primary : r.p.ink)
    }.height('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      .accessibilityText((r.tab === index ? '已选择，' : '') + label)
      .accessibilityGroup(true).onClick(() => r.select(index, index === 3 ? r.shelf : 0))
  }

  @Builder
  center($$: CenterArgs) {
    Stack() {
      Stack() {
        if ($$.book) {
          Cover({ book: $$.book, radius: 23, lettering: false, onLight: (tones: JacketLight) => {
            this.light = tones;
            this.lit = $$.book?.item_id ?? '';
          } }).width(44).height(44)
        }
        Circle().width(44).height(44).fill('#52000000')
        if (r.audio.error) {
          glyph({ icon: $r('app.media.ic_priority_high'), color: '#FFFFFF', size: 28 })
        } else {
          TransportSymbol({ palette: r.p, pause: r.audio.requested, replay: r.audio.message === '已听完' })
        }
      }.width(44).height(44).borderRadius(23).backgroundColor(r.p.primary)
        .shadow({ radius: 4, offsetY: 2, color: '#49223B31' })
      if (r.audio.loading) {
        LoadingProgress().width(51).height(51).color(r.p.primary)
      } else {
        Progress({ value: $$.book ? bookPosition($$.book) : 0, total: $$.book?.duration_ms || 1, type: ProgressType.Ring })
          .width(51).height(51).style({ strokeWidth: 2, enableSmoothEffect: r.p.move })
          .color(r.p.primary).backgroundColor(alpha(r.p.primary, 0.09))
      }
    }.layoutWeight(1).height('100%').accessibilityGroup(true)
      .accessibilityText(this.description($$.book))
      .gesture(GestureGroup(GestureMode.Exclusive,
        PanGesture({ direction: PanDirection.Up, distance: 12 }).onActionEnd(() => this.open(false)),
        LongPressGesture({ repeat: false, duration: 460 }).onAction(() => this.open(false)),
        TapGesture().onAction(() => this.open(true))
      ))
  }

  private get split(): boolean { return r.verticalFold && !r.beside; }

  private get left(): number { return this.split ? r.fold!.start - (r.p.glass ? 18 : 5) - 9 : 0; }
  private get gap(): number { return this.split ? r.fold!.gap + 18 : 0; }
  private get right(): number { return Math.max(0, this.span - this.left - this.gap); }
  private get selectedWidth(): number {
    if (!this.split) return this.span * 0.196;
    return Math.min(100, r.tab <= 1 ? this.left / 2 : this.right / 3);
  }

  private get selectedX(): number {
    if (!this.split) return this.span / 5 * (this.held >= 0 ? this.held : r.tab);
    const center = r.tab <= 1 ? this.left / 2 * (r.tab + 0.5) :
      this.left + this.gap + this.right / 3 * (r.tab - 1.5);
    return center - this.selectedWidth / 2;
  }

  @Builder
  leading() {
    this.tab(0, '首页', $r('app.media.ic_home'), $r('app.media.ic_home_filled'))
    this.tab(1, '发现', $r('app.media.ic_explore'), $r('app.media.ic_explore_filled'))
  }

  @Builder
  trailing() {
    this.center({ book: r.lead() })
    this.tab(3, '书架', $r('app.media.ic_library_books'), $r('app.media.ic_library_books_filled'))
    this.tab(4, '我的', $r('app.media.ic_person'), $r('app.media.ic_person_filled'))
  }

  private dragIndex(x: number): number {
    return Math.min(4, Math.max(0, Math.floor((x - 5) * 5 / this.span)));
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.Start }) {
        if (this.light && this.lit === r.lead()?.item_id && r.p.clear && !r.p.night) {
          JacketWash({ tones: this.light, dark: r.p.dark, dock: true })
        }
        Row().width(this.selectedWidth).height('100%')
          .backgroundColor(r.p.clear ? alpha(r.p.primary, 0.16) : r.p.selected)
          .linearGradient({ angle: 180, colors: [['#10072027', 0], ['#00FFFFFF', 0.36],
            ['#00FFFFFF', 0.68], ['#120D3636', 1]] })
          .borderRadius(38)
          .translate({ x: this.selectedX })
          .animation({ duration: r.p.move && !this.split ? 245 : 0, curve: Curve.EaseOut })
        Row() {
          if (this.split) {
            Row() { this.leading() }.width(this.left).height('100%')
            Row().width(this.gap)
            Row() { this.trailing() }.layoutWeight(1).height('100%')
          } else {
            this.leading()
            this.trailing()
          }
        }.width('100%').height('100%').onAreaChange((_a: Area, b: Area) => { this.span = Number(b.width); })
        if (r.p.clear && r.p.move && r.prefs.soundLight && r.audio.playing) {
          DockReflection()
        }
      }.width('100%').constraintSize({ maxWidth: this.split ? r.width : r.p.glass ? 600 : 720 }).height(r.p.glass ? 65 : 68)
        .padding(5).attributeModifier(new Glass(r.p, r.p.glass ? 38 : 0,
          r.p.clear ? (r.p.dark ? '#A0162D2C' : '#70FFFFFF') : r.p.surface, 24))
        .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 13 })
          .onActionUpdate((event: GestureEvent) => {
            if (!this.split && event.fingerList.length) {
              const i = this.dragIndex(event.fingerList[0].localX);
              if (i !== 2) this.held = i;
            }
          })
          .onActionEnd(() => {
            if (!this.split && this.held >= 0) r.select(this.held, this.held === 3 ? r.shelf : 0);
            this.held = -1;
          })
          .onActionCancel(() => { this.held = -1; }))
    }.width('100%').padding({ top: 8, bottom: r.bottom + (r.p.glass ? 11 : 0),
      left: r.p.glass ? 13 : 0, right: r.p.glass ? 13 : 0 })
      .linearGradient({ angle: 180, colors: [[alpha(r.p.paper, 0), 0],
        [alpha(r.p.paper, 0.12), 0.52], [alpha(r.p.paper, 0.84), 0.92], [r.p.paper, 1]] })
      .hitTestBehavior(HitTestMode.Transparent)
  }
}

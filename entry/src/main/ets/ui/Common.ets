import { curves, LengthMetrics } from "@kit.ArkUI";
import { Book, people, statusText } from '../core/Models';
import { volumeLabel } from '../core/Works';
import { clock, percent } from '../core/Timeline';
import { r } from '../model/Reader';
import { Cover } from './Cover';
import { action, alpha, caption, Glass, glyph, Palette } from './Theme';

interface SectionArgs {
  title: string;
  label?: string;
  more?: () => void;
}

interface ProgressLineArgs {
  at: number;
  total: number;
  p: Palette;
}

interface BackTitleArgs {
  title: string;
}

interface HeaderArgs {
  title: string;
}

interface LinkArgs {
  label: string;
  tap: () => void;
  color?: string;
}

interface HintArgs {
  title: string;
  message?: string;
  icon?: Resource;
}

interface FailureArgs {
  message: string;
  retry: () => void;
}

interface LoadingArgs {
  label?: string;
}

interface NavRowArgs {
  icon: Resource;
  name: string;
  tap: () => void;
  detail?: string;
  tint?: string;
  arrow?: boolean;
}

interface SwitchRowArgs {
  title: string;
  checked: boolean;
  toggle: (value: boolean) => void;
  note?: string;
}

interface StripArgs {
  books: Book[];
}

interface TilesArgs {
  books: Book[];
  open?: (book: Book) => void;
}

export function columns(): number {
  return Math.max(r.contentWidth < 335 ? 2 : 3, Math.min(6, Math.floor((r.contentWidth - 38) / 109)));
}

export function tileWidth(): number {
  return (r.contentWidth - 38 - (columns() - 1) * 12) / columns();
}

export function reach(): number {
  return r.bottom + 92;
}

// The album menu is hosted by the root stack. Both its anchor and the
// overview have to use the width of the left pane, including in split screen.
export function albumPaneWidth(book?: Book): number {
  const width = r.contentWidth;
  if (!book?.timeline) return width;
  if (!r.beside && r.verticalFold && width >= 570) return r.fold!.start - 9;
  return width >= 720 ? Math.min(480, Math.round(width * 0.45)) : width;
}

export function active(book: Book): boolean {
  return r.audio.playing && r.audio.book?.item_id === book.item_id;
}

export function bookPosition(book: Book): number {
  return r.audio.book?.item_id === book.item_id ? r.audio.position : r.books?.position(book) ?? 0;
}

export function bookLabel(book: Book): string {
  const problem = statusText(book);
  if (problem) return problem;
  const at = bookPosition(book);
  if (!at) return people(book) || people(book, true) || (book.duration_ms ? clock(book.duration_ms) : '有声书');
  return '听至 ' + clock(at) + (book.duration_ms ? '  ·  已听 ' + percent(at, book.duration_ms) : '');
}

@Builder
export function section($$: SectionArgs) {
  Row() {
    Text($$.title).fontSize(18).fontWeight(FontWeight.Bold).fontColor(r.p.ink).layoutWeight(1)
    if (($$.label ?? '')) {
      Row({ space: 2 }) {
        Text(($$.label ?? '')).fontSize(13).fontColor(r.p.muted)
        glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 17 })
      }.height(44).accessibilityGroup(true).onClick(() => $$.more?.())
    }
  }.width('100%').constraintSize({ minHeight: 48 })
}

@Builder
export function progressLine($$: ProgressLineArgs) {
  Stack({ alignContent: Alignment.Start }) {
    Column().width('100%').height(4).backgroundColor(alpha($$.p.primary, 0.15)).borderRadius(4)
    Column().height(4).width(($$.total ? Math.max(0, Math.min(100, $$.at / $$.total * 100)) : 0) + '%')
      .backgroundColor($$.p.primary).borderRadius(4)
  }.width('100%').height(9).accessibilityText('已听 ' + percent($$.at, $$.total))
}

@Builder
export function backTitle($$: BackTitleArgs) {
  Row() {
    action({ icon: $r('app.media.ic_arrow_back'), label: '返回', color: r.p.ink, tap: () => r.back() })
    Text($$.title).fontSize(20).fontWeight(FontWeight.Bold).fontColor(r.p.ink).margin({ left: 3 })
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
  }.layoutWeight(1).height(62)
}

@Builder
export function header($$: HeaderArgs) {
  Row() {
    backTitle({ title: $$.title })
  }.width('100%').padding({ left: 6, right: 9 })
}

@Builder
export function link($$: LinkArgs) {
  Button($$.label).fontColor(($$.color ?? '') || r.p.primary).fontSize(14).fontWeight(FontWeight.Medium)
    .backgroundColor(Color.Transparent).height(44).padding({ left: 8, right: 8 }).onClick($$.tap)
}

@Builder
export function hint($$: HintArgs) {
  Column({ space: 9 }) {
    glyph({ icon: ($$.icon ?? $r('app.media.ic_headphones')), color: r.p.muted, size: 37 })
    Text($$.title).fontColor(r.p.ink).fontWeight(600).fontSize(17).textAlign(TextAlign.Center)
    if (($$.message ?? '')) {
      Text(($$.message ?? '')).fontColor(r.p.muted).fontSize(14).lineHeight(21).textAlign(TextAlign.Center)
    }
  }.padding({ left: 18, right: 18, top: 36, bottom: 18 }).width('100%')
}

@Builder
export function failure($$: FailureArgs) {
  Column() {
    hint({ title: '加载失败', message: $$.message, icon: $r('app.media.ic_cloud_off') })
    link({ label: '重试', tap: $$.retry })
  }.width('100%')
}

@Builder
export function loading($$: LoadingArgs) {
  Row({ space: 8 }) {
    LoadingProgress().color(r.p.primary).width(23).height(23)
    caption({ text: ($$.label ?? '正在加载'), color: r.p.muted })
  }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 40, bottom: 36 })
}

@Builder
export function navRow($$: NavRowArgs) {
  Row({ space: 12 }) {
    glyph({ icon: $$.icon, color: ($$.tint ?? '') || r.p.primary, size: 22 })
    Text($$.name).fontSize(16).fontColor(($$.tint ?? '') || r.p.ink).layoutWeight(1)
    if (($$.detail ?? '')) {
      Text(($$.detail ?? '')).fontSize(13).fontColor(r.p.muted).constraintSize({ maxWidth: '45%' })
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    if (($$.arrow ?? true)) {
      glyph({ icon: $r('app.media.ic_chevron_right'), color: r.p.muted, size: 18 })
    }
  }.width('100%').constraintSize({ minHeight: 56 }).padding({ top: 6, bottom: 6, left: 14, right: 12 })
    .borderRadius(16).accessibilityGroup(true).onClick($$.tap)
}

@ComponentV2
struct SettingSwitch {
  @Param label: string = '';
  @Param checked: boolean = false;
  @Param note: string = '';
  @Event toggle: (value: boolean) => void = () => {};
  @Local pressing: boolean = false;

  build() {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(this.label).fontSize(15).fontColor(r.p.ink).fontWeight(500)
        if (this.note) { caption({ text: this.note, color: r.p.muted, size: 13 }) }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).constraintSize({ minHeight: 44 })
        .justifyContent(FlexAlign.Center).onClick(() => this.toggle(!this.checked))
      Toggle({ type: ToggleType.Switch, isOn: this.checked }).selectedColor(r.p.primary)
        .accessibilityText(this.label).onChange((value: boolean) => {
          if (value !== this.checked) this.toggle(value);
        })
        .scale({ x: this.pressing ? 1.09 : 1, y: this.pressing ? 0.92 : 1 })
        .animation({ duration: r.p.move ? 190 : 0, curve: this.pressing || !r.p.move ? Curve.EaseOut : curves.interpolatingSpring(0, 1, 600, 30) })
    }.width('100%').constraintSize({ minHeight: 58 }).padding({ left: 8, right: 6, top: 7, bottom: 7 })
      .onTouch((event: TouchEvent) => {
        if (!r.p.move || event.type !== TouchType.Down && event.type !== TouchType.Move) this.pressing = false;
        else if (event.type === TouchType.Down) this.pressing = true;
      })
  }
}

@Builder
export function switchRow($$: SwitchRowArgs) {
  SettingSwitch({ label: $$.title, checked: $$.checked, note: ($$.note ?? ''), toggle: $$.toggle })
}

@ComponentV2
export struct ReadingEdges {
  @Param above: boolean = false;
  @Param below: boolean = false;

  build() {
    Column() {
      Row().width('100%').height(17)
        .linearGradient({ angle: 180, colors: [[alpha(r.p.surface, 0.85), 0], [alpha(r.p.surface, 0), 1]] })
        .opacity(this.above ? 1 : 0).animation({ duration: r.p.move ? 140 : 0 })
      Blank()
      Row().width('100%').height(17)
        .linearGradient({ angle: 180, colors: [[alpha(r.p.surface, 0), 0], [alpha(r.p.surface, 0.85), 1]] })
        .opacity(this.below ? 1 : 0).animation({ duration: r.p.move ? 140 : 0 })
    }.width('100%').height('100%').hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }
}

@ComponentV2
export struct Segments {
  @Param @Require labels: string[];
  @Param index: number = 0;
  @Event choose: (index: number) => void = () => {};
  @Local span: number = 0;

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Row().width(Math.max(0, this.span / this.labels.length)).height('100%')
        .borderRadius(32).backgroundColor(r.p.clear ? alpha(r.p.primary, r.p.dark ? 0.23 : 0.14) : r.p.selected)
        .linearGradient({ angle: 180, colors: [['#11022527', 0], ['#00FFFFFF', 0.3], ['#00FFFFFF', 0.7], ['#13042527', 1]] })
        .translate({ x: this.span * this.index / this.labels.length })
        .animation({ duration: r.p.move ? 235 : 0, curve: Curve.EaseOut })
      Row() {
        ForEach(this.labels, (label: string, i: number) => {
          Text(label).fontSize(14).fontColor(this.index === i ? r.p.primary : r.p.ink)
            .fontWeight(this.index === i ? FontWeight.Bold : FontWeight.Medium)
            .maxLines(1).textAlign(TextAlign.Center).height('100%').layoutWeight(1)
            .accessibilityText((this.index === i ? '已选择，' : '') + label).onClick(() => this.choose(i))
        }, (label: string) => label)
      }.width('100%').height('100%').onAreaChange((_a: Area, b: Area) => { this.span = Number(b.width); })
    }.width('100%').height(48).padding(4).attributeModifier(new Glass(r.p, 25))
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 12 }).onActionEnd((event: GestureEvent) => {
        if (!event.fingerList.length || this.span <= 0) return;
        const index = Math.floor((event.fingerList[0].localX - 4) * this.labels.length / this.span);
        if (index >= 0 && index < this.labels.length) this.choose(index);
      }))
  }
}

@ComponentV2
export struct BookRow {
  @Param @Require book: Book;
  @Param subtitle: string = '';
  @Param title: string = '';
  @Param play: boolean = true;
  @Param trackId: string = '';

  @Computed
  get playing(): boolean {
    return active(this.book) && (!this.trackId || this.trackId === r.player?.clock?.track(r.audio.position).track_id);
  }

  @Event open: () => void = () => r.go('detail', this.book.item_id);
  @Event listen: () => void = () => r.play(this.book);

  build() {
    Row() {
      Row({ space: 13 }) {
        Cover({ book: this.book }).width(58).height(58)
        Column({ space: 5 }) {
          Text(this.title || this.book.title).fontSize(15).fontWeight(600).maxLines(1)
            .fontColor(r.p.ink).textOverflow({ overflow: TextOverflow.Ellipsis })
          caption({ text: this.subtitle || bookLabel(this.book), color: r.p.muted, size: 13 })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).padding({ top: 5, bottom: 5 }).onClick(() => this.open())
        .gesture(LongPressGesture().onAction(() => { r.bookPanel(this.book); }))
      if (this.play) {
        Button({ type: ButtonType.Circle }) {
          glyph({ icon: this.playing ? $r('app.media.ic_pause') : $r('app.media.ic_play_arrow'), color: r.p.primary, size: 24 })
        }.width(48).height(48).padding(0).backgroundColor(alpha(r.p.light, 0.92))
          .accessibilityText((this.playing ? '暂停' : '收听') + this.book.title)
          .onClick(() => {
            if (this.playing) r.player?.pause();
            else this.listen();
          })
      }
    }.width('100%').padding({ top: 3, bottom: 3 })
  }
}

@ComponentV2
export struct Tile {
  @Param @Require book: Book;
  @Param side: number = 102;
  @Event open: () => void = () => r.go('detail', this.book.item_id);

  private get bookHeight(): number { return r.p.clear ? this.side / 0.82 : this.side; }

  build() {
    Column() {
      Stack({ alignContent: Alignment.Bottom }) {
        Cover({ book: this.book, shelf: r.p.clear }).width(this.side).height(this.bookHeight)
        Row() {
          if (this.book.card?.completed || r.playableCopy(this.book)) {
            Stack() {
              glyph({ icon: this.book.card?.completed ? $r('app.media.ic_check') : $r('app.media.ic_offline_pin_filled'),
                color: '#FFFFFF', size: 16 })
            }.width(23).height(23).backgroundColor('#8C000000').borderRadius(13)
              .accessibilityText(this.book.card?.completed ? '已听完' : '可离线收听')
          }
          Blank()
          if (active(this.book)) {
            Stack() {
              glyph({ icon: $r('app.media.ic_graphic_eq'), color: r.p.onPrimary, size: 18 })
            }.width(28).height(28).backgroundColor(r.p.primary).borderRadius(14).accessibilityText('正在播放')
          }
        }.width('100%').padding(6).alignItems(VerticalAlign.Bottom)
        if (bookPosition(this.book) > 0 && this.book.duration_ms && !this.book.card?.completed) {
          Row() {
            Row().height(3).width(Math.min(1, bookPosition(this.book) / this.book.duration_ms!) * (this.side - 18))
              .borderRadius(2).backgroundColor('#FFFFFF')
          }.height(3).width(this.side - 18).backgroundColor('#5C000000').borderRadius(2).margin({ bottom: 3 })
            .accessibilityText('已听 ' + percent(bookPosition(this.book), this.book.duration_ms!))
        }
      }.width(this.side).height(this.bookHeight).borderRadius(11).clip(true)
      Text(this.book.title).fontColor(r.p.ink).fontWeight(600).fontSize(14)
        .lineHeight(20).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 7 })
      Text(volumeLabel(this.book) || people(this.book) || people(this.book, true) || (this.book.duration_ms ? clock(this.book.duration_ms) : ''))
        .fontColor(r.p.muted).fontSize(13).lineHeight(19).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.alignItems(HorizontalAlign.Start).width(this.side).onClick(() => this.open())
      .gesture(LongPressGesture().onAction(() => {
        r.bookPanel(this.book);
      }))
  }
}

@Builder
export function strip($$: StripArgs) {
  Scroll() {
    Row({ space: 12 }) {
      ForEach($$.books, (book: Book) => {
        Tile({ book: book, side: tileWidth() })
      }, (book: Book) => book.item_id + '/' + (book.media_version_id ?? ''))
    }.alignItems(VerticalAlign.Top)
  }.width('100%').align(Alignment.Start).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
}

@Builder
export function tiles($$: TilesArgs) {
  Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Start, space: { main: LengthMetrics.vp(12), cross: LengthMetrics.vp(16) } }) {
    ForEach($$.books, (book: Book) => {
      Tile({ book: book, side: tileWidth(), open: () => {
        if ($$.open) $$.open(book);
        else r.go('detail', book.item_id);
      } })
    }, (book: Book) => book.item_id + '/' + (book.media_version_id ?? ''))
  }.width('100%')
}

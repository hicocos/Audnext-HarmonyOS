import { emailDigits, pasteEmailCode } from '../core/Verification';
import { r } from '../model/Reader';
import { alpha } from './Theme';

// Keep one native editor for selection, IME, paste and accessibility.
@ComponentV2
export struct EmailCode {
  @Param @Require value: string;
  @Param editable: boolean = true;
  @Event change: (value: string) => void = () => {};
  @Local focus: boolean = false;
  @Local start: number = 0;
  @Local end: number = 0;
  @Local spacing: number = 48;
  @Local pasted: boolean = false;
  private input: TextInputController = new TextInputController();

  private selected(index: number): boolean {
    return this.focus && this.editable && (this.start === this.end ? Math.min(5, this.start) === index :
      index >= Math.min(this.start, this.end) && index < Math.max(this.start, this.end));
  }

  private paste(text: string, event: PasteEvent): void {
    if (!event.preventDefault) return;
    event.preventDefault();
    const incoming = emailDigits(text);
    const next = pasteEmailCode(this.value, this.start, this.end, text);
    if (!incoming) return;
    this.pasted = incoming.length > 1;
    this.change(next);
    const cursor = incoming.length === 6 ? 6 : Math.min(next.length, Math.min(this.start, this.end) + incoming.length);
    this.start = this.end = cursor;
    setTimeout(() => { if (this.focus) this.input.setTextSelection(cursor, cursor); }, 0);
  }

  @Builder
  digit(index: number) {
    Stack() {
      if (this.selected(index) && !this.value[index]) {
        Column().width(2).height(19).backgroundColor(r.p.primary)
      }
      Text(this.value[index] ?? '').fontSize(22).fontFamily('monospace').fontWeight(600).fontColor(r.p.ink)
        .scale({ x: this.value[index] || !r.p.move ? 1 : 0.8, y: this.value[index] || !r.p.move ? 1 : 0.8 })
        .animation({ duration: r.p.move ? 165 : 0, delay: this.pasted && r.p.move ? index * 22 : 0, curve: Curve.EaseOut })
    }.layoutWeight(1).height(50).margin({ left: 2, right: 2 })
      .backgroundColor(this.selected(index) ? r.p.selected : r.p.light)
      .border({ width: this.selected(index) ? 2 : 1, radius: 12, color: this.selected(index) ? r.p.primary :
        this.value[index] ? alpha(r.p.primary, 0.48) : r.p.hairline })
      .animation({ duration: r.p.move ? 125 : 0 })
  }

  build() {
    Column({ space: 7 }) {
      Text('6 位邮箱验证码').fontSize(14).fontColor(this.focus ? r.p.primary : r.p.muted).accessibilityLevel('no')
      Stack() {
        Row() {
          this.digit(0)
          this.digit(1)
          this.digit(2)
          this.digit(3)
          this.digit(4)
          this.digit(5)
        }.width('100%').accessibilityLevel('no-hide-descendants').hitTestBehavior(HitTestMode.None)
        TextInput({ text: this.value, controller: this.input }).height(50).width('100%')
          .type(InputType.Number).maxLength(6).enableAutoFill(false).fontFamily('monospace').fontSize(22)
          .backgroundColor(Color.Transparent).fontColor(Color.Transparent).caretColor(Color.Transparent)
          .padding(0).letterSpacing(Math.max(1, this.spacing - 13)).accessibilityText('6 位邮箱验证码')
          .enabled(this.editable).onFocus(() => { this.focus = true; }).onBlur(() => { this.focus = false; })
          .onTextSelectionChange((start: number, end: number) => { this.start = start; this.end = end; })
          .onPaste((text: string, event: PasteEvent) => this.paste(text, event))
          .onChange((text: string) => { this.pasted = false; this.change(emailDigits(text)); })
      }.width('100%').onAreaChange((_: Area, area: Area) => { this.spacing = Number(area.width) / 6; })
    }.width('100%').constraintSize({ maxWidth: 360 }).alignItems(HorizontalAlign.Start).padding({ top: 7, bottom: 7 })
  }
}

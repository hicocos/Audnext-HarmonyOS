import { clamp } from './Timeline';

// Keep space for the beacon when the text fits. On a narrow screen, the
// reserved image area yields to the play controls and accessibility font.
export class BannerLayout {
  narrow: boolean;
  inset: number;
  gap: number;
  cover: number;
  end: number;
  textWidth: number;
  height: number;
  artWidth: number;
  artHeight: number;
  left: number;
  top: number;
  start: number;
  fade: number;
  reach: number;
  showBadge: boolean;

  constructor(width: number, font: number, lines: number = 1, count: number = 1) {
    const w = Math.max(180, width);
    this.narrow = w < 500;
    this.inset = this.narrow ? 14 : 20;
    this.gap = this.narrow ? 12 : 18;
    this.cover = clamp(w * (this.narrow ? 0.24 : 0.19), 58, 125);
    const free = w - this.inset * 2 - this.cover - this.gap;
    this.end = Math.max(0, Math.min(w * (this.narrow ? 0.265 : 0.38), free - 136 * clamp(font, 1, 1.3)));
    this.textWidth = free - this.end;
    this.height = 32 + Math.max(this.cover * 1.25, 77 + (20 + 27 * lines + (font > 1.18 ? 40 : 20)) * font);
    const ratio = this.narrow ? 600 / 756 : 1240 / 460;
    this.artWidth = Math.max(this.narrow ? w * 0.57 : 0, this.height * ratio);
    this.artHeight = this.artWidth / ratio;
    this.left = this.narrow ? w * 0.94 - this.artWidth * 0.7 : w - this.artWidth * 0.96;
    this.top = (this.height - this.artHeight) * 0.51;
    const fade = clamp(1 - (this.end + this.inset) / w - (this.narrow ? 0.035 : 0.07), 0.39, 0.9);
    this.start = clamp(Math.max(this.left / w, fade - 0.15), 0, 0.91);
    this.fade = Math.max(this.start, fade);
    this.reach = Math.min(this.narrow ? 0.132 : 0.205, 1 - this.fade);
    this.showBadge = count > 1 && this.end + this.inset >= 51 + (count < 10 ? 26 : 42) * font;
  }
}

export function bayInk(pigment: string, dark: boolean): string {
  const base = '#103C48';
  if (!/^#[0-9a-fA-F]{6}$/.test(pigment)) return base;
  let color = '#';
  for (let i = 1; i < 7; i += 2) {
    const b = parseInt(base.slice(i, i + 2), 16);
    const c = parseInt(pigment.slice(i, i + 2), 16);
    const n = (b + (10.2 + c * 0.28 - b) * 0.81) * (dark ? 0.82 : 1);
    color += Math.round(n).toString(16).padStart(2, '0');
  }
  return color;
}

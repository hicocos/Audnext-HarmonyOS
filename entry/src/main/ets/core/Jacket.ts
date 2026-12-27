import { clamp } from './Timeline';

export interface JacketLight {
  upper: string;
  lower: string;
  accent: string;
}

class Pigment {
  private red = 0;
  private green = 0;
  private blue = 0;
  private weight = 0;

  add(red: number, green: number, blue: number, weight: number): void {
    this.red += red * weight;
    this.green += green * weight;
    this.blue += blue * weight;
    this.weight += weight;
  }

  color(fallback: string): string {
    if (this.weight < 0.0001) return fallback;
    const y = (0.213 * this.red + 0.715 * this.green + 0.072 * this.blue) / this.weight;
    const gain = 1.72 * 148 / Math.max(70, y * 255);
    return '#' + [this.red, this.green, this.blue].map(value => {
      const n = clamp(0.48 * y + 72 / 255 + (value / this.weight - y) * gain, 0, 1);
      return Math.round(n * 255).toString(16).padStart(2, '0');
    }).join('');
  }
}

// A 7 by 9 RGBA sample of the printed area. Weight chromatic regions above
// white lettering so title text doesn't wash out the player's background.
export function jacketLight(pixels: Uint8Array): JacketLight {
  const top = new Pigment();
  const bottom = new Pigment();
  const accent = new Pigment();
  for (let i = 0; i < 63 && i * 4 + 3 < pixels.length; i++) {
    const red = pixels[i * 4] / 255;
    const green = pixels[i * 4 + 1] / 255;
    const blue = pixels[i * 4 + 2] / 255;
    const alpha = pixels[i * 4 + 3] / 255;
    const chroma = Math.max(red, green, blue) - Math.min(red, green, blue);
    const y = 0.213 * red + 0.715 * green + 0.072 * blue;
    const weight = (0.13 + 1.9 * chroma + y * (1 - y)) * alpha;
    const v = (Math.floor(i / 7) + 0.5) / 9;
    top.add(red, green, blue, weight * Math.pow(1 - v, 3));
    bottom.add(red, green, blue, weight * Math.pow(v, 3));
    accent.add(red, green, blue, (0.01 + chroma) * Math.pow(y, 4) * alpha);
  }
  const upper = top.color('#6997AC');
  return { upper, lower: bottom.color(upper), accent: accent.color(upper) };
}

export function dye(color: string, dark: boolean): string {
  let result = '#';
  for (let i = 1; i < 7; i += 2) {
    const n = parseInt(color.slice(i, i + 2), 16);
    result += Math.round(dark ? 4.59 + n * 0.26 : 175.95 + n * 0.31).toString(16).padStart(2, '0');
  }
  return result;
}

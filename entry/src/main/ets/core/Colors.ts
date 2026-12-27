// Fit the system accent to the same foreground contrast as the four fixed palettes.
function luminance(values: number[]): number {
  const rgb = values.map(n => {
    const v = n / 255;
    return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
}

export function adaptiveColor(rgb: number, dark: boolean): string {
  if (!Number.isSafeInteger(rgb)) return dark ? '#92CAFF' : '#175E95';
  let values = [(rgb >>> 16) & 255, (rgb >>> 8) & 255, rgb & 255];
  const target = dark ? 0.57 : 0.115;
  const toward = luminance(values) < target ? 255 : 0;
  const input = values;
  let low = 0;
  let high = 1;
  for (let i = 0; i < 10; i++) {
    const ratio = (low + high) / 2;
    values = input.map(n => Math.round(n * (1 - ratio) + toward * ratio));
    if ((luminance(values) < target) === (toward === 255)) low = ratio;
    else high = ratio;
  }
  return '#' + values.map(v => v.toString(16).padStart(2, '0')).join('');
}

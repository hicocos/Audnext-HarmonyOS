import { clamp } from './Timeline';

export interface SoundLight {
  levels: number[];
  intensity: number;
}

// Decode two native unsigned words without passing a lossy 64-bit JS number.
export function unpackLevels(older: number, newer: number): number[] {
  const result: number[] = [];
  for (const word of [older, newer]) {
    for (let shift = 24; shift >= 0; shift -= 8) result.push(((word >>> shift) & 255) / 255);
  }
  return result;
}

// Seven past windows and the newest one control the reflection. Keep a
// single peak from flashing the full rim, even with very dynamic narration.
export function soundLight(prior: SoundLight | undefined, input: number[], volume: number, pcm: boolean): SoundLight {
  const levels = prior?.levels.slice() ?? [];
  for (const raw of input.slice(-8)) {
    const sample = Number.isFinite(raw) ? Math.abs(raw) : 0;
    const unit = sample > 1 ? sample / 32768 : sample;
    levels.push(clamp(unit * volume * (pcm ? 3.2 : 1.6), 0, 1));
  }
  const recent = levels.slice(-8);
  while (recent.length < 8) recent.unshift(0);
  let sum = 0;
  let peak = 0;
  for (let i = 0; i < 8; i++) {
    sum += recent[i] * (i + 1);
    peak = Math.max(peak, recent[i]);
  }
  const level = clamp((0.82 * sum / 36 + 0.18 * peak - 0.04) / 0.84, 0, 1);
  return { levels: recent, intensity: level * (1.24 - 0.24 * level) };
}

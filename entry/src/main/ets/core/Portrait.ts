import { clamp } from './Timeline';

export interface Frame {
  left: number;
  top: number;
  edge: number;
  zoom: number;
}

// Pixel coordinates are shared by the on-screen preview and the ImageKit JPEG encoder.
export function frame(width: number, height: number, zoom: number = 1, centerX: number = width / 2,
  centerY: number = height / 2): Frame {
  if (![width, height].every(n => Number.isInteger(n) && n > 0) ||
    ![zoom, centerX, centerY].every(n => Number.isFinite(n))) throw new Error('图片尺寸无效');
  const scale = clamp(zoom, 1, 4);
  const edge = Math.max(1, Math.round(Math.min(width, height) / scale));
  return { edge, zoom: scale, left: clamp(Math.round(centerX - edge / 2), 0, width - edge),
    top: clamp(Math.round(centerY - edge / 2), 0, height - edge) };
}

export function moveFrame(width: number, height: number, source: Frame, zoom: number, dx: number = 0,
  dy: number = 0): Frame {
  return frame(width, height, zoom, source.left + source.edge / 2 - dx, source.top + source.edge / 2 - dy);
}

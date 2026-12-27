import { image } from '@kit.ImageKit';
import { effectKit } from '@kit.ArkGraphics2D';
import { Client } from '../core/Site';

export interface Artwork {
  pixels: image.PixelMap;
  tint: string;
}

async function colorOf(pixels: image.PixelMap): Promise<string> {
  try {
    const picker = await effectKit.createColorPicker(pixels);
    const c = await picker.getMainColor();
    return '#' + [c.red, c.green, c.blue].map((channel: number) =>
      Math.round(channel).toString(16).padStart(2, '0')).join('');
  } catch {
    return '#1A5852';
  }
}

export class Artworks {
  private client: Client;
  private cache = new Map<string, Artwork>();
  private jobs = new Map<string, Promise<Artwork | undefined>>();
  private waiters: Array<() => void> = [];
  private free = 4;
  private closed: boolean = false;

  constructor(client: Client) {
    this.client = client;
  }

  async load(path: string, large: boolean, offline: boolean = false): Promise<Artwork | undefined> {
    if (!path || this.closed) return undefined;
    const key = path + (large ? '/480' : '/240');
    const hit = this.cache.get(key);
    if (hit) {
      this.cache.delete(key);
      this.cache.set(key, hit);
      return hit;
    }
    if (offline) return this.cache.get(path + (large ? '/240' : '/480'));
    const pending = this.jobs.get(key);
    if (pending) return pending;
    const job = this.read(path, key, large);
    this.jobs.set(key, job);
    try {
      return await job;
    } finally {
      this.jobs.delete(key);
    }
  }

  private async read(path: string, key: string, large: boolean): Promise<Artwork | undefined> {
    if (this.free > 0) this.free--;
    else await new Promise<void>((resolve: () => void) => { this.waiters.push(resolve); });
    try {
      if (this.closed) return undefined;
      const response = await this.client.artwork(path, large);
      if (this.closed || response.status !== 200) return undefined;
      const source = image.createImageSource(response.data);
      try {
        const info = await source.getImageInfo(0);
        const size = large ? 480 : 240;
        const scale = Math.min(size / Math.min(info.size.width, info.size.height), 1);
        if (info.size.width * info.size.height > 32000000 || Math.max(info.size.width, info.size.height) * scale > 2400) {
          return undefined;
        }
        const pixels = await source.createPixelMap({
          desiredSize: {
            width: Math.max(1, Math.round(info.size.width * scale)),
            height: Math.max(1, Math.round(info.size.height * scale))
          }
        });
        const art: Artwork = { pixels, tint: await colorOf(pixels) };
        if (this.closed) return undefined;
        if (!response.headers['cache-control']?.toLowerCase().includes('no-store')) {
          this.cache.set(key, art);
          if (this.cache.size > 60) this.cache.delete(Array.from(this.cache.keys())[0]);
        }
        return art;
      } finally {
        await source.release();
      }
    } catch {
      return undefined;
    } finally {
      const next = this.waiters.shift();
      if (next) next();
      else this.free++;
    }
  }

  clear(): void {
    this.cache.clear();
  }

  close(): void {
    this.closed = true;
    this.cache.clear();
  }
}

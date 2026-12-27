import { image } from '@kit.ImageKit';
import { JacketLight, jacketLight } from '../core/Jacket';
import { drawing, effectKit } from '@kit.ArkGraphics2D';
import { util } from '@kit.ArkTS';
import { CoverCache, usableTag } from '../core/CoverCache';
import { Store } from '../core/Store';
import { ApiError, Client } from '../core/Site';

export interface Artwork {
  pixels: image.PixelMap;
  tint: string;
  bytes?: number;
  width: number;
  height: number;
  light?: JacketLight;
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

async function sampleLight(pixels: image.PixelMap, width: number, height: number): Promise<JacketLight | undefined> {
  const tiny = image.createPixelMapSync({ size: { width: 7, height: 9 }, editable: true,
    pixelFormat: image.PixelMapFormat.RGBA_8888 });
  try {
    const canvas = new drawing.Canvas(tiny);
    canvas.drawImageRectWithSrc(pixels, { left: width * 0.05, top: height * 0.05, right: width * 0.95, bottom: height * 0.95 },
      { left: 0, top: 0, right: 7, bottom: 9 }, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    const buffer = new ArrayBuffer(7 * 9 * 4);
    await tiny.readPixelsToBuffer(buffer);
    return jacketLight(new Uint8Array(buffer));
  } finally {
    await tiny.release();
  }
}

export class Artworks {
  private client: Client;
  private cache = new Map<string, Artwork>();
  private jobs = new Map<string, Promise<Artwork | undefined>>();
  private waiters: Array<() => void> = [];
  private free = 4;
  private closed: boolean = false;
  private generation = 0;
  private memory = 0;
  private disk: CoverCache;
  onSize?: (bytes: number) => void;


  constructor(client: Client, db: Store) {
    this.client = client;
    this.disk = new CoverCache(db, client.owner);
  }

  get stored(): number { return this.disk.size; }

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
    const job = this.read(path, key, large, this.generation);
    this.jobs.set(key, job);
    try {
      return await job;
    } finally {
      if (this.jobs.get(key) === job) this.jobs.delete(key);
    }
  }

  private async read(path: string, key: string, large: boolean, generation: number): Promise<Artwork | undefined> {
    if (this.free > 0) this.free--;
    else await new Promise<void>((resolve: () => void) => { this.waiters.push(resolve); });
    try {
      if (this.closed || generation !== this.generation) return undefined;
      const tag = this.disk.tag(key);
      let response = await this.client.artwork(path, large, tag);
      if (this.closed || generation !== this.generation) return undefined;
      let data = response.data;
      if (response.status === 304 && tag) {
        const cached = this.disk.read(key, tag);
        if (cached) {
          try { data = new util.Base64Helper().decodeSync(cached).buffer as ArrayBuffer; } catch {}
        }
        if (!data.byteLength) {
          this.disk.remove(key);
          response = await this.client.artwork(path, large);
          data = response.data;
        }
      }
      if (this.closed || generation !== this.generation || !data.byteLength) return undefined;
      const notStored = response.headers['cache-control']?.toLowerCase().includes('no-store') ?? false;
      if (notStored || (tag && response.status === 200)) this.disk.remove(key);
      const source = image.createImageSource(data);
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
        const decoded = (await pixels.getImageInfo()).size;
        const art: Artwork = { pixels, tint: await colorOf(pixels), bytes: pixels.getPixelBytesNumber(),
          width: decoded.width, height: decoded.height };
        if (large && path.startsWith('/api/v1/media/')) {
          try { art.light = await sampleLight(pixels, decoded.width, decoded.height); } catch {}
        }
        if (this.closed || generation !== this.generation) return undefined;
        if (!notStored) {
          this.cache.set(key, art);
          this.memory += art.bytes ?? 0;
          while (this.cache.size > 60 || (this.cache.size > 1 && this.memory > 32 * 1024 * 1024)) {
            const oldest = Array.from(this.cache.keys())[0];
            this.memory -= this.cache.get(oldest)?.bytes ?? 0;
            this.cache.delete(oldest);
          }
          const fresh = response.headers['etag'];
          if (response.status === 200 && usableTag(fresh) && data.byteLength <= 524288 && path.startsWith('/api/v1/media/')) {
            try {
              const encoded = new util.Base64Helper().encodeToStringSync(new Uint8Array(data));
              this.disk.put(key, fresh, data.byteLength, encoded);
            } catch {}
          }
        }
        this.onSize?.(this.stored);
        return art;
      } finally {
        await source.release();
      }
    } catch (e) {
      if (!this.closed && this.generation === generation && e instanceof ApiError && [401, 403, 404, 410].includes(e.status)) {
        this.disk.remove(key);
        this.onSize?.(this.stored);
      }
      return undefined;
    } finally {
      const next = this.waiters.shift();
      if (next) next();
      else this.free++;
    }
  }

  clear(): void {
    this.generation++;
    this.cache.clear();
    this.memory = 0;
    this.jobs.clear();
    this.disk.clear();
    this.onSize?.(0);
  }

  close(keep: boolean): void {
    this.closed = true;
    this.onSize = undefined;
    this.cache.clear();
    if (!keep) {
      try { this.clear(); } catch {}
    }
  }
}

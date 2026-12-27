import { Cancellation } from './Cancel';
import { MediaResource } from './Models';
import { Client, mediaPath, NetworkError, ResponseData } from './Site';

export interface ByteRange {
  start: number;
  end: number;
}

export interface LocalRequest {
  method: string;
  path: string;
  range?: string;
}

export interface MediaSink {
  headers(status: number, mime: string, length: number, range?: string): Promise<void>;
  write(data: ArrayBuffer): Promise<void>;
  active(): boolean;
}

export function readRequest(head: string, host: string): LocalRequest {
  const lines = head.split('\r\n');
  const req = /^(GET|HEAD) (\/[A-Za-z0-9_./-]+) HTTP\/1\.[01]$/.exec(lines[0]);
  if (!req || head.length > 8192) throw new Error('无效的媒体请求');
  let range: string | undefined;
  let seenHost = false;
  for (const line of lines.slice(1)) {
    const index = line.indexOf(':');
    if (index < 0) continue;
    const key = line.slice(0, index).trim().toLowerCase();
    const value = line.slice(index + 1).trim();
    if (key === 'host') {
      if (seenHost || value !== host) throw new Error('媒体服务地址无效');
      seenHost = true;
    } else if (key === 'range') {
      if (range !== undefined || !/^bytes=\d*-\d*$/.test(value)) throw new Error('无效的媒体范围');
      range = value;
    }
  }
  if (!seenHost) throw new Error('缺少媒体服务地址');
  return { method: req[1], path: req[2], range };
}

export function byteRange(size: number, header?: string): ByteRange | undefined {
  if (!Number.isSafeInteger(size) || size < 1) return undefined;
  if (!header) return { start: 0, end: size - 1 };
  const match = /^bytes=(\d*)-(\d*)$/.exec(header);
  if (!match || (!match[1] && !match[2])) return undefined;
  const start = match[1] ? Number(match[1]) : Math.max(0, size - Number(match[2]));
  const end = match[1] && match[2] ? Math.min(size - 1, Number(match[2])) : size - 1;
  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start > end) return undefined;
  return { start, end };
}

export function validateChunk(res: ResponseData, range: ByteRange, total: number, etag?: string): ArrayBuffer {
  const expected = 'bytes ' + range.start + '-' + range.end + '/' + total;
  const full = range.start === 0 && range.end === total - 1 && res.status === 200;
  if (!full && (res.status !== 206 || res.headers['content-range'] !== expected)) throw new Error('音频分段范围不匹配');
  if (etag && etag !== res.headers['etag']) throw new Error('音频版本已发生变化');
  if (res.data.byteLength !== range.end - range.start + 1) throw new Error('音频分段长度不匹配');
  return res.data;
}

export interface Playlist {
  text: string;
  urls: string[];
  final: boolean;
}

// Audnext emits fMP4 EVENT playlists. Only the server's known tag grammar may reach AVPlayer.
// In particular, alternative playlists, key URLs and unvalidated URI attributes are rejected.
export function rewriteManifest(text: string, version: string, localBase: string): Playlist {
  const lines = text.trim().split(/\r?\n/);
  const urls: string[] = [];
  const output: string[] = [];
  let segment = false;
  let final = false;
  let init = false;
  if (lines[0] !== '#EXTM3U') throw new Error('音频清单格式不正确');
  output.push(lines[0]);
  for (const line of lines.slice(1)) {
    if (line.length === 0) continue;
    if (final) throw new Error('音频清单结束位置不正确');
    if (segment) {
      mediaPath(line, version, 'segments');
      output.push(localBase + urls.length + '.m4s');
      urls.push(line);
      segment = false;
      continue;
    }
    const map = /^#EXT-X-MAP:URI="([^"]+)"$/.exec(line);
    if (map && !init && !urls.length) {
      mediaPath(map[1], version, 'segments');
      output.push('#EXT-X-MAP:URI="' + localBase + '0.mp4"');
      urls.push(map[1]);
      init = true;
      continue;
    }
    if (/^#EXTINF:\d+(?:\.\d+)?,?$/.test(line) && init) segment = true;
    else if (line === '#EXT-X-ENDLIST') final = true;
    else if (!/^#EXT-X-(VERSION|TARGETDURATION|MEDIA-SEQUENCE):\d+$/.test(line) &&
      !/^#EXT-X-PLAYLIST-TYPE:(EVENT|VOD)$/.test(line) &&
      !/^#EXT-X-START:TIME-OFFSET=0(?:\.0+)?,PRECISE=YES$/.test(line) &&
      line !== '#EXT-X-INDEPENDENT-SEGMENTS') throw new Error('站点返回了不支持的媒体清单');
    output.push(line);
  }
  if (segment || urls.length < 2) throw new Error('音频清单缺少分片');
  return { text: output.join('\n') + '\n', urls, final };
}

function safeMime(value: string): string {
  const type = (value || '').split(';')[0].trim().toLowerCase();
  return /^audio\/[a-z0-9.+-]+$/.test(type) ? type : 'application/octet-stream';
}

function extension(mime: string): string {
  switch (mime) {
    case 'audio/mpeg': case 'audio/mp3': return 'mp3';
    case 'audio/flac': case 'audio/x-flac': return 'flac';
    case 'audio/wav': case 'audio/x-wav': return 'wav';
    case 'audio/ogg': return 'ogg';
    default: return 'm4a';
  }
}

export class MediaStream {
  readonly path: string;
  private root: string;
  private host: string;
  private source: MediaResource;
  private client: Client;
  private version: string;
  private encode: (text: string) => ArrayBuffer;
  private playlist?: Playlist;
  private delivered = new Set<number>();
  private contiguous: number = 0;
  private cacheIndex: number = -1;
  private cached?: ArrayBuffer;
  private prefix?: ArrayBuffer;
  private init?: ArrayBuffer;
  private prepared?: Playlist;
  private warmup?: Cancellation;
  private stopped: boolean = false;
  private readonly signal = new Cancellation();

  constructor(source: MediaResource, version: string, client: Client, host: string, nonce: string,
    encode: (text: string) => ArrayBuffer) {
    mediaPath(source.url, version, source.kind);
    this.source = source;
    this.client = client;
    this.version = version;
    this.host = host;
    this.encode = encode;
    this.root = '/' + nonce + '/';
    this.path = this.root + (source.kind === 'manifests' ? 'audio.m3u8' : 'audio.' + extension(safeMime(source.content_type)));
  }

  // A speculative stream has its own nonce, but isn't exposed to the decoder
  // until it wins the handoff. Downloaded bytes do not count as delivered.
  async warm(): Promise<void> {
    if (this.warmup || this.stopped) return;
    const signal = new Cancellation();
    this.warmup = signal;
    const path = this.source.url;
    if (this.source.kind === 'manifests') {
      const response = await this.client.media(path, 512 * 1024, undefined, undefined, signal);
      signal.check();
      const list = rewriteManifest(this.client.decode(response.data), this.version, 'http://' + this.host + this.root);
      this.prepared = list;
      const init = await this.client.media(list.urls[0], 256 * 1024, undefined, undefined, signal);
      signal.check();
      this.init = init.data;
      const data = await this.client.media(list.urls[1], 1024 * 1024, undefined, undefined, signal);
      signal.check();
      this.cached = data.data;
      this.cacheIndex = 1;
      return;
    }
    const total = this.source.length_bytes ?? 0;
    if (!Number.isSafeInteger(total) || total <= 0) return;
    const end = Math.min(256 * 1024, total) - 1;
    const result = await this.client.media(path, Math.max(16384, end + 1), 'bytes=0-' + end, undefined, signal);
    signal.check();
    this.prefix = validateChunk(result, { start: 0, end }, total, this.source.etag);
  }

  activate(): void {
    // Never make a user-initiated transition wait for a speculative download.
    this.warmup?.cancel();
  }

  stop(): void {
    this.stopped = true;
    this.signal.cancel();
    this.warmup?.cancel();
    this.prefix = undefined;
    this.init = undefined;
    this.prepared = undefined;
    this.cached = undefined;
  }

  complete(): boolean {
    if (this.source.kind === 'manifests') {
      return this.playlist?.final === true && this.delivered.size === this.playlist.urls.length;
    }
    return this.contiguous === this.source.length_bytes;
  }

  private async fetch(path: string, size: number, range?: string): Promise<ResponseData> {
    try {
      return await this.client.media(path, size, range, undefined, this.signal);
    } catch (e) {
      if (this.stopped || !(e instanceof NetworkError)) throw e;
      return this.client.media(path, size, range, undefined, this.signal);
    }
  }

  private async buffer(req: LocalRequest, sink: MediaSink, data: ArrayBuffer, mime: string): Promise<boolean> {
    const range = byteRange(data.byteLength, req.range);
    if (!range) {
      await sink.headers(416, mime, 0, 'bytes */' + data.byteLength);
      return false;
    }
    const slice = 'bytes ' + range.start + '-' + range.end + '/' + data.byteLength;
    await sink.headers(req.range ? 206 : 200, mime, range.end - range.start + 1, req.range ? slice : undefined);
    if (req.method === 'HEAD' || this.stopped || !sink.active()) return false;
    await sink.write(data.slice(range.start, range.end + 1));
    return range.start === 0 && range.end + 1 === data.byteLength;
  }

  async serve(req: LocalRequest, sink: MediaSink): Promise<void> {
    if (this.stopped || !req.path.startsWith(this.root)) throw new Error('媒体请求已失效');
    if (req.path === this.path && this.source.kind !== 'manifests') {
      await this.direct(req, sink);
      return;
    }
    if (req.path === this.path) {
      if (this.prepared) {
        this.playlist = this.prepared;
        this.prepared = undefined;
      } else if (!this.playlist?.final) {
        const result = await this.fetch(this.source.url, 512 * 1024);
        const next = rewriteManifest(this.client.decode(result.data), this.version, 'http://' + this.host + this.root);
        const prior = this.playlist;
        if (prior && prior.urls.some((url: string, i: number) => next.urls[i] !== url)) {
          throw new Error('音频分片顺序发生变化');
        }
        this.playlist = next;
      }
      // A live EVENT playlist must be reloaded in full.
      await this.buffer({ method: req.method, path: req.path }, sink,
        this.encode(this.playlist.text), 'application/vnd.apple.mpegurl');
      return;
    }
    const name = req.path.slice(this.root.length);
    const index = Number(name.split('.')[0]);
    const segment = this.playlist?.urls[index];
    if (!segment || name !== index + (index === 0 ? '.mp4' : '.m4s')) throw new Error('未知的音频分片');
    let data = index === 0 && this.init ? this.init : this.cacheIndex === index ? this.cached : undefined;
    if (!data) {
      data = (await this.fetch(segment, 8 * 1024 * 1024)).data;
      this.cached = data;
      this.cacheIndex = index;
    }
    if (await this.buffer(req, sink, data, 'audio/mp4')) this.delivered.add(index);
  }

  private async direct(req: LocalRequest, sink: MediaSink): Promise<void> {
    const total = this.source.length_bytes ?? 0;
    const range = byteRange(total, req.range);
    const mime = safeMime(this.source.content_type);
    if (!range) {
      await sink.headers(416, mime, 0, 'bytes */' + total);
      return;
    }
    const label = 'bytes ' + range.start + '-' + range.end + '/' + total;
    let sent = false;
    if (req.method === 'HEAD') {
      await sink.headers(req.range ? 206 : 200, mime, range.end - range.start + 1, req.range ? label : undefined);
      return;
    }
    let start = range.start;
    while (start <= range.end && sink.active() && !this.stopped) {
      let end = Math.min(start + 512 * 1024 - 1, range.end);
      let data: ArrayBuffer;
      if (this.prefix && start < this.prefix.byteLength) {
        end = Math.min(end, this.prefix.byteLength - 1);
        data = this.prefix.slice(start, end + 1);
      } else {
        const res = await this.fetch(this.source.url, Math.max(16384, end - start + 1), 'bytes=' + start + '-' + end);
        data = validateChunk(res, { start, end }, total, this.source.etag);
      }
      if (!sink.active() || this.stopped) break;
      if (!sent) {
        await sink.headers(req.range ? 206 : 200, mime, range.end - range.start + 1, req.range ? label : undefined);
        sent = true;
      }
      await sink.write(data);
      if (start <= this.contiguous) this.contiguous = Math.max(this.contiguous, end + 1);
      start = end + 1;
    }
  }
}

import { LocalEndpoint, localEndpoint } from './Lan';
import { NetworkError, RequestSpec, ResponseData } from './Site';

// A single, non-persistent HTTP/1.1 exchange over a network-bound TCP socket.
// No redirects, name resolution, proxy discovery, cookie jar or automatic replay.
const BAD = '局域网站点返回的 HTTP 响应不完整或格式不正确';
const LIMIT = '站点返回的数据过大';
const SITE_HEADERS = ['Accept', 'Cache-Control', 'Content-Type', 'X-Avatar-Upload', 'Idempotency-Key',
  'Cookie', 'Origin', 'Range', 'If-Match', 'If-None-Match', 'Accept-Encoding'];

export interface LocalRequest {
  endpoint: LocalEndpoint;
  bytes: ArrayBuffer;
}

export function localRequest(spec: RequestSpec, encode: (value: string) => Uint8Array): LocalRequest {
  const split = spec.url.indexOf('/', 7);
  const endpoint = localEndpoint(spec.url.slice(0, split));
  const path = spec.url.slice(split);
  if (endpoint.origin !== spec.url.slice(0, split) || !/^\/api\/v1\/[a-zA-Z0-9_-]+(?:\/[a-zA-Z0-9_-]+)*(?:\?[\x21-\x7e]*)?$/.test(path) ||
    /[\\#]/.test(path) || !['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'HEAD'].includes(spec.method) ||
    (!['GET', 'HEAD'].includes(spec.method) && spec.headers.Origin !== endpoint.origin)) {
    throw new Error('请核对局域网站点地址');
  }
  const body = typeof spec.body === 'string' ? encode(spec.body) : new Uint8Array(spec.body ?? new ArrayBuffer(0));
  const lines = [spec.method + ' ' + path + ' HTTP/1.1', 'Host: ' + endpoint.origin.slice(7),
    'Connection: close', 'Accept-Encoding: identity', 'User-Agent: Audnext-HarmonyOS'];
  for (const key of Object.keys(spec.headers)) {
    const value = spec.headers[key];
    if (!SITE_HEADERS.includes(key) || !/^[\x20-\x7e]+$/.test(value) ||
      (key === 'Origin' && value !== endpoint.origin)) throw new Error('站点请求头无效');
    if (key !== 'Accept-Encoding') lines.push(key + ': ' + value);
  }
  if (body.byteLength || ['POST', 'PUT', 'PATCH'].includes(spec.method)) lines.push('Content-Length: ' + body.byteLength);
  const head = encode(lines.join('\r\n') + '\r\n\r\n');
  const data = new Uint8Array(head.byteLength + body.byteLength);
  data.set(head);
  data.set(body, head.byteLength);
  return { endpoint, bytes: data.buffer as ArrayBuffer };
}

export function matchesPeer(target: LocalEndpoint, address: string, port?: number): boolean {
  if (target.port !== port) return false;
  if (target.family === 1) return target.address === address;
  try {
    return localEndpoint('http://[' + address.toLowerCase() + ']').address === target.address;
  } catch {
    return false;
  }
}

type Stage = 'status' | 'headers' | 'fixed' | 'chunk' | 'data' | 'end' | 'trailers' | 'eof' | 'done';

export class LocalResponse {
  private stage: Stage = 'status';
  private line = '';
  private status = 0;
  private fields: Record<string, string> = {};
  private cookies: string[] = [];
  private metadataSize = 0;
  private overhead = 0;
  private remaining = 0;
  private count = 0;
  private max: number;
  private head: boolean;
  private buffer = new Uint8Array(0);

  constructor(maxBytes: number, head: boolean = false) {
    if (!Number.isSafeInteger(maxBytes) || maxBytes < 0) throw new Error(LIMIT);
    this.max = maxBytes;
    this.head = head;
  }

  private headersDone(): void {
    if (this.status < 200) {
      if (this.status === 101) throw new Error(BAD);
      this.stage = 'status';
      this.fields = {};
      this.cookies = [];
      return;
    }
    if (this.head || this.status === 204 || this.status === 304 || (this.status >= 300 && this.status < 400)) {
      this.stage = 'done';
      return;
    }
    const length = this.fields['content-length'];
    const coding = this.fields['transfer-encoding'];
    if (this.fields['content-encoding'] && this.fields['content-encoding'].toLowerCase() !== 'identity') {
      throw new Error('请检查局域网站点的 HTTP 响应压缩设置');
    }
    if (coding !== undefined) {
      if (length !== undefined || coding.toLowerCase() !== 'chunked') throw new Error(BAD);
      this.stage = 'chunk';
    } else if (length !== undefined) {
      if (!/^\d+$/.test(length)) throw new Error(BAD);
      this.remaining = Number(length);
      if (this.remaining > this.max) throw new Error(LIMIT);
      this.stage = this.remaining ? 'fixed' : 'done';
    } else this.stage = 'eof';
  }

  private consume(line: string): void {
    switch (this.stage) {
      case 'status': {
        const match = /^HTTP\/1\.[01] ([1-5]\d\d)(?: .*)?$/.exec(line);
        if (!match) throw new Error(BAD);
        this.status = Number(match[1]);
        this.stage = 'headers';
        break;
      }
      case 'headers': {
        if (!line) {
          this.headersDone();
          return;
        }
        const index = line.indexOf(':');
        if (index < 1 || !/^[\w!#$%&'*+.^|~-]+$/.test(line.slice(0, index))) throw new Error(BAD);
        const key = line.slice(0, index).toLowerCase();
        const value = line.slice(index + 1).trim();
        if (key === 'set-cookie') this.cookies.push(value);
        else if (['content-length', 'transfer-encoding', 'content-encoding', 'content-type', 'content-range', 'etag',
          'cache-control', 'retry-after', 'x-error-code', 'content-disposition'].includes(key)) {
          if (this.fields[key] !== undefined) {
            if (key !== 'cache-control') throw new Error(BAD);
            this.fields[key] += ', ' + value;
          } else this.fields[key] = value;
        }
        break;
      }
      case 'chunk': {
        const size = line.split(';')[0].trim();
        if (!/^[0-9a-fA-F]{1,12}$/.test(size)) throw new Error(BAD);
        this.remaining = parseInt(size, 16);
        if (this.count + this.remaining > this.max) throw new Error(LIMIT);
        this.stage = this.remaining ? 'data' : 'trailers';
        break;
      }
      case 'end':
        if (line.length) throw new Error(BAD);
        this.stage = 'chunk';
        break;
      case 'trailers':
        if (!line) this.stage = 'done';
        break;
      default: throw new Error(BAD);
    }
  }

  private append(bytes: Uint8Array): void {
    const size = this.count + bytes.byteLength;
    if (size > this.max) throw new Error(LIMIT);
    if (size > this.buffer.byteLength) {
      const desired = this.stage === 'fixed' ? this.count + this.remaining :
        Math.max(8192, size, this.buffer.byteLength * 2);
      const next = new Uint8Array(Math.min(this.max, desired));
      next.set(this.buffer);
      this.buffer = next;
    }
    this.buffer.set(bytes, this.count);
    this.count = size;
  }

  push(bytes: Uint8Array): boolean {
    let i = 0;
    while (i < bytes.byteLength && this.stage !== 'done') {
      if (this.stage === 'eof') {
        this.append(bytes.subarray(i));
        break;
      }
      if (this.stage === 'fixed' || this.stage === 'data') {
        const length = Math.min(bytes.byteLength - i, this.remaining);
        this.append(bytes.subarray(i, i + length));
        this.remaining -= length;
        i += length;
        if (!this.remaining) this.stage = this.stage === 'fixed' ? 'done' : 'end';
        continue;
      }
      if (this.stage === 'status' || this.stage === 'headers' || this.stage === 'trailers') {
        if (++this.metadataSize > 65536) throw new Error(BAD);
      } else if (++this.overhead > 4 * 1024 * 1024) throw new Error(BAD);
      const c = bytes[i++];
      if (c === 10 && this.line.endsWith('\r')) {
        this.consume(this.line.slice(0, -1));
        this.line = '';
      } else {
        if (this.line.length >= 16384 || this.line.endsWith('\r') || (c < 32 && c !== 9 && c !== 13) || c === 127) {
          throw new Error(BAD);
        }
        this.line += String.fromCharCode(c);
      }
    }
    return this.stage === 'done';
  }

  result(): ResponseData {
    if (this.stage !== 'done' && this.stage !== 'eof') throw new NetworkError(BAD);
    const data = this.buffer.byteLength === this.count ? this.buffer : this.buffer.slice(0, this.count);
    return { status: this.status, headers: this.fields, setCookies: this.cookies, data: data.buffer as ArrayBuffer };
  }
}

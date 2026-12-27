import { socket } from '@kit.NetworkKit';
import { MediaStream, MediaSink, readRequest } from '../core/Media';
import { Client } from '../core/Site';
import { Cancellation } from '../core/Cancel';
import { MediaResource } from '../core/Models';
import { decode, randomId, utf8 } from './Network';

class Connection implements MediaSink {
  private peer: socket.TCPSocketConnection;
  private live: boolean = true;
  private sent: boolean = false;
  private timer: number = -1;
  private text: string = '';
  private started: boolean = false;
  private owner: Loopback;

  constructor(peer: socket.TCPSocketConnection, owner: Loopback) {
    this.peer = peer;
    this.owner = owner;
    this.timer = setTimeout(() => this.finish(), 6000);
    peer.on('close', () => this.finish(false));
    peer.on('error', () => this.finish());
    peer.on('message', (info: socket.SocketMessageInfo) => {
      if (this.started || !this.live) return;
      if (info.message.byteLength > 8192 || info.remoteInfo.address !== '127.0.0.1') {
        this.finish();
        return;
      }
      this.text += decode(new Uint8Array(info.message));
      if (this.text.length > 8192) {
        this.finish();
      } else if (this.text.includes('\r\n\r\n')) {
        this.started = true;
        clearTimeout(this.timer);
        this.serve();
      }
    });
  }

  private async serve(): Promise<void> {
    const stream = this.owner.current;
    try {
      if (!stream) throw new Error('播放已停止');
      const req = readRequest(this.text.split('\r\n\r\n')[0], this.owner.host);
      if (!req.path.startsWith(stream.path.slice(0, stream.path.lastIndexOf('/') + 1))) {
        await this.headers(404, 'text/plain', 0);
        return;
      }
      try {
        await stream.serve(req, this);
      } catch (e) {
        if (this.live && stream === this.owner.current) this.owner.failure = e as Error;
        if (!this.sent) await this.headers(502, 'text/plain', 0);
      }
    } catch {
      // Peer closed, timed out or requested an unknown path.
    } finally {
      this.finish();
    }
  }

  active(): boolean {
    return this.live;
  }

  async headers(status: number, mime: string, length: number, range?: string): Promise<void> {
    const title = status === 200 ? 'OK' : status === 206 ? 'Partial Content' :
      status === 416 ? 'Range Not Satisfiable' : status === 404 ? 'Not Found' : 'Bad Gateway';
    this.sent = true;
    await this.peer.send({ data: 'HTTP/1.1 ' + status + ' ' + title + '\r\nContent-Type: ' + mime +
      '\r\nContent-Length: ' + length + '\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\n' +
      (range ? 'Content-Range: ' + range + '\r\n' : '') + 'Connection: close\r\n\r\n' });
  }

  async write(data: ArrayBuffer): Promise<void> {
    const part = 64 * 1024;
    for (let offset = 0; offset < data.byteLength && this.live; offset += part) {
      await this.peer.send({ data: data.slice(offset, Math.min(data.byteLength, offset + part)) });
    }
  }

  finish(close: boolean = true): void {
    if (!this.live) return;
    this.live = false;
    clearTimeout(this.timer);
    this.owner.release(this);
    if (close) this.peer.close().catch(() => {});
  }
}

interface PendingStream {
  source: MediaResource;
  version: string;
  client: Client;
  stream: MediaStream;
  detach: () => void;
}

/**
 * AVPlayer sees one short-lived opaque URL. No remote URL, cookie, redirect or server-supplied
 * HTTP header is given to the decoder. A new track revokes the previous capability.
 */
export class Loopback {
  private server?: socket.TCPSocketServer;
  private pending?: PendingStream;
  private opening?: Promise<void>;
  private peers = new Set<Connection>();
  host: string = '';
  current?: MediaStream;
  failure?: Error;

  private async bind(): Promise<void> {
    const server = socket.constructTCPSocketServerInstance();
    server.on('error', () => {
      this.failure = new Error('本机音频服务不可用');
    });
    server.on('connect', (peer: socket.TCPSocketConnection) => {
      if (!this.current || this.peers.size >= 12) {
        peer.close().catch(() => {});
        return;
      }
      this.peers.add(new Connection(peer, this));
    });
    await server.listen({ address: '127.0.0.1', family: 1, port: 0 });
    const local = await server.getLocalAddress();
    if (!local.port || local.address !== '127.0.0.1') throw new Error('无法建立本机音频连接');
    this.host = '127.0.0.1:' + local.port;
    this.server = server;
  }

  private discard(): void {
    this.pending?.detach();
    this.pending?.stream.stop();
    this.pending = undefined;
  }

  prefetch(source: MediaResource, version: string, client: Client, signal: Cancellation): void {
    if (!this.server || !this.host || signal.stopped) return;
    this.discard();
    const stream = new MediaStream(source, version, client, this.host, randomId(),
      (value: string): ArrayBuffer => utf8(value).buffer as ArrayBuffer);
    const detach = signal.listen(() => {
      if (this.pending?.stream === stream) this.discard();
    });
    this.pending = { source, version, client, stream, detach };
    // On a miss, the normal stream path will fetch the data on demand.
    stream.warm().catch(() => {});
  }

  async open(source: MediaResource, version: string, client: Client): Promise<string> {
    if (!this.server) {
      if (!this.opening) this.opening = this.bind();
      try {
        await this.opening;
      } finally {
        this.opening = undefined;
      }
    }
    this.stop();
    const next = this.pending;
    if (next && next.source === source && next.client === client && next.version === version) {
      next.detach();
      this.pending = undefined;
      this.current = next.stream;
      this.current.activate();
    } else {
      this.discard();
      this.current = new MediaStream(source, version, client, this.host, randomId(),
        (value: string): ArrayBuffer => utf8(value).buffer as ArrayBuffer);
    }
    return 'http://' + this.host + this.current.path;
  }

  release(peer: Connection): void {
    this.peers.delete(peer);
  }

  stop(): void {
    this.current?.stop();
    this.current = undefined;
    this.failure = undefined;
    this.peers.forEach((peer: Connection) => peer.finish());
  }

  destroy(): void {
    this.discard();
    this.stop();
    this.server?.off('connect');
    this.server?.off('error');
    this.server = undefined;
  }
}

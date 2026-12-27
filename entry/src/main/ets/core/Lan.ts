import { Cancellation } from './Cancel';
import { Store } from './Store';

export interface LocalEndpoint {
  origin: string;
  address: string;
  family: number;
  port: number;
}

export function localHttp(origin: string): boolean {
  return origin.startsWith('http://');
}

const INVALID = 'HTTP 仅支持局域网私有 IP 地址，域名和公网地址请使用 HTTPS';

function privateIPv4(host: string): boolean {
  const parts = host.split('.');
  if (parts.length !== 4 || parts.some(v => !/^(?:0|[1-9]\d{0,2})$/.test(v) || Number(v) > 255)) return false;
  const a = Number(parts[0]);
  const b = Number(parts[1]);
  return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
}

function privateIPv6(host: string): string {
  const parts = host.split('::');
  if (parts.length > 2) throw new Error(INVALID);
  const left = parts[0] ? parts[0].split(':') : [];
  const right = parts[1] ? parts[1].split(':') : [];
  const gap = 8 - left.length - right.length;
  if ((parts.length === 1 && gap !== 0) || (parts.length === 2 && gap < 1)) throw new Error(INVALID);
  const all = left.concat(new Array<string>(gap).fill('0'), right);
  if (all.some(v => !/^[0-9a-f]{1,4}$/.test(v)) || !/^f[cd][0-9a-f]{2}$/.test(all[0])) throw new Error(INVALID);
  const words = all.map(v => parseInt(v, 16).toString(16));
  let start = -1;
  let longest = 1;
  for (let i = 0; i < words.length;) {
    if (words[i] !== '0') { i++; continue; }
    const from = i;
    while (words[i] === '0') i++;
    if (i - from > longest) {
      start = from;
      longest = i - from;
    }
  }
  return start < 0 ? words.join(':') : words.slice(0, start).join(':') + '::' + words.slice(start + longest).join(':');
}

// The user must explicitly type http://. Neither DNS names nor alternate
// IPv4 representations are ever passed to a cleartext socket.
export function localEndpoint(input: string): LocalEndpoint {
  const match = /^http:\/\/(\[[0-9a-f:]+\]|[0-9.]+)(?::([0-9]{1,5}))?\/?$/.exec(input);
  if (!match || input.length > 80) throw new Error(INVALID);
  const port = Number(match[2] ?? '80');
  if (!port || port > 65535) throw new Error('端口应在 1 到 65535 之间');
  const v6 = match[1].startsWith('[');
  const address = v6 ? privateIPv6(match[1].slice(1, -1)) : match[1];
  if (!v6 && !privateIPv4(address)) throw new Error(INVALID);
  const host = v6 ? '[' + address + ']' : address;
  return { address, family: v6 ? 2 : 1, port, origin: 'http://' + host + (port === 80 ? '' : ':' + port) };
}

export interface LocalRoute {
  netId: number;
  wifi: boolean;
  boot: number;
}

export interface LocalPermit {
  origin: string;
  netId: number;
  stop: Cancellation;
}

const DEVICE = '@device';
const BOX = 'localHttpWifi';

// A permit lives only for a particular origin and physical connection.
// Only Wi-Fi with a valid boot counter and network handle can be restored.
export class LocalAccess {
  private store: Store;
  private route?: LocalRoute;
  private revision = 0;
  private permits = new Map<string, LocalPermit>();
  private checked = new Set<string>();

  constructor(store: Store) {
    this.store = store;
  }

  get token(): string {
    return this.route ? this.revision + '/' + this.route.netId : '';
  }

  private get key(): string {
    const r = this.route;
    return r && r.wifi && Number.isSafeInteger(r.boot) && r.boot > 0 ? r.boot + '/' + r.netId : '';
  }

  get canRemember(): boolean { return !!this.key; }

  change(next?: LocalRoute, lost: boolean = false): void {
    if (next && (!Number.isSafeInteger(next.netId) || next.netId < 100)) next = undefined;
    const old = this.route;
    if (!lost && old && next && old.netId === next.netId && old.wifi === next.wifi && old.boot === next.boot) return;
    if (!lost && !old && !next) return;
    if (old) {
      this.permits.forEach(p => p.stop.cancel());
      this.permits.clear();
      try { this.store.removeBox(DEVICE, BOX); } catch {}
    }
    this.route = next;
    this.revision++;
  }

  private grant(origin: string, route: LocalRoute): LocalPermit {
    const permit: LocalPermit = { origin, netId: route.netId, stop: new Cancellation() };
    this.permits.set(origin, permit);
    return permit;
  }

  approve(origin: string, candidate: string): void {
    if (!this.route || candidate !== this.token || localEndpoint(origin).origin !== origin) {
      throw new Error('网络已变化，请重新确认');
    }
    this.revoke(origin);
    if (this.key) {
      try { this.store.write(DEVICE, BOX, origin, this.key); } catch {}
    }
    this.grant(origin, this.route);
  }

  current(origin: string): LocalPermit | undefined {
    const active = this.permits.get(origin);
    if (active || this.checked.has(origin)) return active;
    this.checked.add(origin);
    try {
      const record = this.store.read<string>(DEVICE, BOX, origin);
      if (record && this.route && this.key === record && localEndpoint(origin).origin === origin) {
        return this.grant(origin, this.route);
      }
      if (record) this.store.remove(DEVICE, BOX, origin);
    } catch {}
    return undefined;
  }

  revoke(origin: string): void {
    const permit = this.permits.get(origin);
    this.permits.delete(origin);
    this.checked.add(origin);
    permit?.stop.cancel();
    try { this.store.remove(DEVICE, BOX, origin); } catch {}
  }

  close(): void {
    this.permits.forEach(p => p.stop.cancel());
    this.permits.clear();
    this.route = undefined;
  }
}

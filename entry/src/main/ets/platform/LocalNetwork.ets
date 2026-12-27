import { common } from '@kit.AbilityKit';
import { settings } from '@kit.BasicServicesKit';
import { connection, socket } from '@kit.NetworkKit';
import { LocalAccess, LocalPermit, LocalRoute } from '../core/Lan';
import { LocalRequest, LocalResponse, localRequest, matchesPeer } from '../core/LocalHttp';
import { NetworkError, RequestSpec, ResponseData } from '../core/Site';
import { Store } from '../core/Store';
import { utf8 } from './Network';

function paused(): NetworkError {
  return new NetworkError('局域网连接已暂停，请在可信网络上重新确认');
}

function bootNumber(context: common.UIAbilityContext): number {
  try {
    const value = Number(settings.getValueSync(context, settings.general.BOOT_COUNTING, '0'));
    if (Number.isSafeInteger(value) && value > 0) return value;
  } catch {}
  return 0;
}

function activeRoute(boot: number): LocalRoute | undefined {
  try {
    const handle = connection.getDefaultNetSync();
    if (!handle || handle.netId < 100) return undefined;
    const types = connection.getNetCapabilitiesSync(handle).bearerTypes;
    const wifi = types.includes(connection.NetBearType.BEARER_WIFI);
    if ((!wifi && !types.includes(connection.NetBearType.BEARER_ETHERNET)) ||
      types.includes(connection.NetBearType.BEARER_CELLULAR) || types.includes(connection.NetBearType.BEARER_VPN)) {
      return undefined;
    }
    return { netId: handle.netId, boot, wifi };
  } catch {
    return undefined;
  }
}

export class LocalNetwork {
  private boot: number;
  private listener?: connection.NetConnection;
  private closed = false;
  private current?: LocalRoute;
  readonly access: LocalAccess;
  onChange?: () => void;

  constructor(context: common.UIAbilityContext, store: Store) {
    this.boot = bootNumber(context);
    this.access = new LocalAccess(store);
    this.refresh();
    try {
      const listener = connection.createNetConnection();
      listener.on('netAvailable', () => this.refresh());
      listener.on('netCapabilitiesChange', () => this.refresh());
      listener.on('netUnavailable', () => this.refresh(true));
      listener.on('netLost', (net: connection.NetHandle) => this.refresh(net.netId === this.current?.netId));
      listener.register(() => {});
      this.listener = listener;
    } catch {
      // The network is also sampled before each request and in the controller.
    }
  }

  refresh(lost: boolean = false): void {
    if (this.closed) return;
    const prior = this.access.token;
    this.current = activeRoute(this.boot);
    this.access.change(this.current, lost);
    if (prior !== this.access.token) this.onChange?.();
  }

  private check(permit: LocalPermit): void {
    this.refresh();
    if (this.closed || permit.stop.stopped || this.access.current(permit.origin) !== permit) throw paused();
  }

  async send(spec: RequestSpec): Promise<ResponseData> {
    spec.signal?.check();
    this.refresh();
    const request = localRequest(spec, utf8);
    const permit = this.access.current(request.endpoint.origin);
    if (!permit || this.closed) throw paused();
    const channel = socket.constructTCPSocketInstance();
    const response = new LocalResponse(spec.maxBytes, spec.method === 'HEAD');
    return new Promise<ResponseData>((resolve, reject) => {
      let complete = false;
      let stop: (() => void) | undefined;
      let cancel: (() => void) | undefined;
      const timeout = setTimeout(() => finish(new NetworkError('连接超时，请检查局域网站点')), 45000);
      const finish = (error?: Error | NetworkError): void => {
        if (complete) return;
        complete = true;
        clearTimeout(timeout);
        cancel?.();
        stop?.();
        channel.close().catch(() => {});
        try {
          spec.signal?.check();
          if (error) throw error as Error;
          this.check(permit);
          resolve(response.result());
        } catch (e) {
          reject(e as Error);
        }
      };
      channel.on('error', () => finish(new NetworkError('无法连接局域网站点，请检查网络和端口')));
      channel.on('close', () => finish());
      channel.on('message', (info: socket.SocketMessageInfo) => {
        if (complete) return;
        try {
          if (response.push(new Uint8Array(info.message))) finish();
        } catch (e) {
          finish(e as Error);
        }
      });
      stop = permit.stop.listen(() => finish(paused()));
      cancel = spec.signal?.listen(() => finish(new NetworkError()));
      if (!complete) this.write(channel, permit, request, () => complete).catch((e: Error) => {
        finish(e instanceof NetworkError ? e : new NetworkError('无法连接局域网站点，请检查网络和站点设置'));
      });
    });
  }

  private async write(channel: socket.TCPSocket, permit: LocalPermit, request: LocalRequest,
    done: () => boolean): Promise<void> {
    const target = request.endpoint;
    const family = target.family;
    this.check(permit);
    const net = connection.getDefaultNetSync();
    if (net.netId !== permit.netId) throw paused();
    await channel.bind({ address: family === 1 ? '0.0.0.0' : '::', port: 0, family });
    if (done()) return;
    this.check(permit);
    await net.bindSocket(channel);
    if (done()) return;
    this.check(permit);
    await channel.connect({ address: { address: target.address, port: target.port, family }, timeout: 10000 });
    if (done()) return;
    const remote = await channel.getRemoteAddress();
    if (!matchesPeer(target, remote.address, remote.port)) throw paused();
    // Recheck immediately before writing any credentials, including on a resumed app.
    if (done()) return;
    this.check(permit);
    await channel.send({ data: request.bytes });
  }

  close(): void {
    this.closed = true;
    this.onChange = undefined;
    this.access.close();
    try { this.listener?.unregister(() => {}); } catch {}
    this.listener = undefined;
  }
}

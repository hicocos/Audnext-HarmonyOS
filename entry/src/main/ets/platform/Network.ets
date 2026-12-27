import { rcp } from '@kit.RemoteCommunicationKit';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { NetworkError, originOf, RequestSpec, ResponseData, Tokens, Transport, Vault } from '../core/Site';

export function utf8(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

export function decode(data: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(data);
}

export function randomId(): string {
  return util.generateRandomUUID(false);
}

export function hex(bytes: Uint8Array): string {
  let value = '';
  for (let i = 0; i < bytes.length; i++) value += bytes[i].toString(16).padStart(2, '0');
  return value;
}

export function digest(text: string): string {
  const md = cryptoFramework.createMd('SHA256');
  md.updateSync({ data: utf8(text) });
  return hex(md.digestSync().data);
}

export class SystemVault implements Vault {
  private selector(key: string): asset.AssetMap {
    const fields: asset.AssetMap = new Map();
    fields.set(asset.Tag.ALIAS, utf8('audnext.' + digest(key)));
    return fields;
  }

  async write(key: string, tokens: Tokens): Promise<void> {
    // One atomic replacement, no plaintext token files, no cross-device backup.
    const fields = this.selector(key);
    fields.set(asset.Tag.SECRET, utf8(JSON.stringify(tokens)));
    fields.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    fields.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    fields.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    try {
      await asset.add(fields);
    } catch {
      throw new Error('无法保存安全凭据，请解锁设备并检查存储空间');
    }
  }

  async read(key: string): Promise<Tokens | undefined> {
    const fields = this.selector(key);
    fields.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const list = await asset.query(fields);
      const value = list[0]?.get(asset.Tag.SECRET);
      return value instanceof Uint8Array ? JSON.parse(decode(value)) as Tokens : undefined;
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) return undefined;
      throw new Error('无法读取安全凭据，请解锁设备后重试');
    }
  }

  async remove(key: string): Promise<void> {
    try {
      await asset.remove(this.selector(key));
    } catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('未能移除登录凭据，请重试');
    }
  }
}

export class CertificateError extends Error {
  constructor() {
    super('无法建立安全连接，请检查 HTTPS 地址、证书和系统时间');
  }
}

export class HarmonyTransport implements Transport {
  private trustedOrigin = '';
  private validation: rcp.SecurityConfiguration = { remoteValidation: 'system' };

  constructor(origin?: string, ca?: string) {
    if (ca) {
      if (!origin || !origin.startsWith('https://') || originOf(origin) !== origin) {
        throw new Error('私有证书只能用于已选择的 HTTPS 站点');
      }
      this.trustedOrigin = origin;
      this.validation = { remoteValidation: { content: ca } };
    }
  }

  local?: (spec: RequestSpec) => Promise<ResponseData>;

  decode(data: ArrayBuffer): string {
    return decode(new Uint8Array(data));
  }

  async send(spec: RequestSpec): Promise<ResponseData> {
    if (this.trustedOrigin && !spec.url.startsWith(this.trustedOrigin + '/api/v1/')) {
      throw new Error('站点证书不能跨站点使用');
    }
    if (spec.url.startsWith('http://')) {
      if (!this.local) throw new NetworkError('请先确认局域网连接');
      return this.local(spec);
    }
    if (!spec.url.startsWith('https://')) throw new Error('不支持的站点协议');
    // A fresh session prevents implicit cookie state from crossing requests, accounts or origins.
    const session = rcp.createSession();
    const request = new rcp.Request(spec.url, spec.method, spec.headers, spec.body);
    request.configuration = {
      transfer: { autoRedirect: false, timeout: { connectMs: 10000, transferMs: spec.progress ? 180000 : 45000, inactivityMs: 20000 } },
      security: this.validation
    };
    const chunks: ArrayBuffer[] = [];
    let size = 0;
    request.destination = (part: ArrayBuffer): void => {
      size += part.byteLength;
      if (size > spec.maxBytes) {
        session.cancel(request);
        return;
      }
      chunks.push(part);
      spec.progress?.(size);
    };
    try {
      spec.signal?.check();
      const pending = session.fetch(request);
      const detach = spec.signal?.listen(() => session.cancel(request));
      const res = await pending.finally(() => detach?.());
      if (size > spec.maxBytes) throw new Error('响应超出大小限制');
      const headers: Record<string, string> = {};
      let cookies: string[] = [];
      for (const name of Object.keys(res.headers)) {
        const raw = res.headers[name];
        if (!raw) continue;
        const key = name.toLowerCase();
        const list: string[] = typeof raw === 'string' ? [raw] : raw;
        if (key === 'set-cookie') cookies = cookies.concat(list);
        else headers[key] = list.join(', ');
      }
      const bytes = new Uint8Array(size);
      let offset: number = 0;
      for (const part of chunks) {
        bytes.set(new Uint8Array(part), offset);
        offset += part.byteLength;
      }
      return { status: res.statusCode, headers, setCookies: cookies, data: bytes.buffer };
    } catch (e) {
      spec.signal?.check();
      if (size > spec.maxBytes) throw new Error('站点返回的数据过大');
      const code = (e as BusinessError).code;
      if ([1007900035, 1007900051, 1007900060, 1007900077, 2300035, 2300060].includes(code)) {
        throw new CertificateError();
      }
      if ([1007900028, 2300028].includes(code)) throw new NetworkError('连接超时，请检查网络后重试');
      throw new NetworkError();
    } finally {
      session.close();
    }
  }
}

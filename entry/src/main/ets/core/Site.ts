import { usableTag } from './CoverCache';
import { localEndpoint, localHttp } from './Lan';
import { Cancellation } from './Cancel';
import { Account, Device, Identity, ownerKey, Profile, Site } from './Models';

export const API = '/api/v1/';
function cookieName(origin: string, refresh: boolean): string {
  return (localHttp(origin) ? '' : '__Secure-') + (refresh ? 'audiobook-refresh' : 'audiobook-access');
}

function validIPv6(host: string): boolean {
  const sides = host.slice(1, -1).split('::');
  if (sides.length > 2) return false;
  let groups = 0;
  for (const side of sides) {
    if (!side) continue;
    for (const field of side.split(':')) {
      if (!/^[a-f0-9]{1,4}$/.test(field)) return false;
      groups++;
    }
  }
  return sides.length === 2 ? groups < 8 : groups === 8;
}

export function originOf(raw: string, scanned: boolean = false): string {
  const input = raw.trim().toLowerCase();
  if (!input) throw new Error('请输入站点地址，或轻点右侧图标扫码');
  if (scanned && !input.startsWith('https://')) throw new Error('请扫描只含 HTTPS 站点地址的二维码');
  if (localHttp(input)) return localEndpoint(input).origin;
  if (input.includes('://') && !input.startsWith('https://')) throw new Error('请使用 HTTPS 站点地址');
  const match = /^(?:https:\/\/)?(\[[a-f0-9:]+\]|[a-z0-9.-]+)(?::([0-9]{1,5}))?\/?$/.exec(input);
  if (!match || input.length > 768) throw new Error('请只填写站点地址和端口');
  const host = match[1];
  const port = Number(match[2] ?? '443');
  if (port < 1 || port > 65535) throw new Error('端口应在 1 到 65535 之间');
  if (host.startsWith('[')) {
    if (!validIPv6(host)) throw new Error('IPv6 站点地址无效');
  } else {
    const labels = host.split('.');
    if (host.length > 253 || labels.some((part: string) =>
      !/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(part))) throw new Error('站点域名无效');
    if (/^(?:0x[0-9a-f]+|\d+)$/.test(labels[labels.length - 1])) {
      if (labels.length !== 4 || labels.some((part: string) =>
        !/^(0|[1-9]\d{0,2})$/.test(part) || Number(part) > 255)) throw new Error('IPv4 站点地址无效');
    }
  }
  return 'https://' + host + (port === 443 ? '' : ':' + port);
}

export function bindingCode(raw: string): string {
  const compact = raw.replace(/[-\s]/g, '');
  if (!/^[2-9A-HJ-NP-Za-hj-np-z]{12}$/.test(compact)) throw new Error('请输入机器人提供的 12 位 Telegram 绑定码');
  return compact.toUpperCase();
}

export function safeId(value: string): string {
  if (!/^[a-zA-Z0-9_-]{1,128}$/.test(value) || typeof value !== 'string') throw new Error('站点返回的资源编号无效');
  return value;
}

function endpoint(origin: string, path: string): string {
  const route = path.split('?')[0];
  if (!/^[a-zA-Z0-9_-]+(?:\/[a-zA-Z0-9_-]+)*$/.test(route) || /[\\#\s\u0000-\u001f]/.test(path)) {
    throw new Error('站点接口地址无效');
  }
  return origin + API + path;
}

export function mediaPath(path: string, version?: string, kind?: string): string {
  const match = /^\/api\/v1\/media\/([\w-]+)\/(covers|tracks|artifacts|manifests|segments|downloads)\/([\w-]+)$/.exec(path);
  if (!match || (version && match[1] !== version) || (kind && match[2] !== kind)) {
    throw new Error('站点返回了不匹配的媒体地址');
  }
  return path.slice(API.length);
}

export interface RequestSpec {
  progress?: (received: number) => void;
  signal?: Cancellation;
  url: string;
  method: string;
  headers: Record<string, string>;
  body?: string | ArrayBuffer;
  maxBytes: number;
}

interface RequestOptions {
  body?: string | ArrayBuffer;
  key?: string;
  range?: string;
  limit?: number;
  ifMatch?: string;
  ifNoneMatch?: string;
  signal?: Cancellation;
  avatarToken?: string;
}

interface AvatarPermit {
  upload_token: string | null;
}

interface AvatarResult {
  avatar_id: string;
}

export interface ResponseData {
  status: number;
  headers: Record<string, string>;
  setCookies: string[];
  data: ArrayBuffer;
}

export interface Transport {
  send(request: RequestSpec): Promise<ResponseData>;
  decode(data: ArrayBuffer): string;
}

export interface Tokens extends Identity {
  access: string;
  refresh: string;
  accessUntil: number;
  refreshUntil: number;
}

export interface Vault {
  write(key: string, tokens: Tokens): Promise<void>;
  read(key: string): Promise<Tokens | undefined>;
  remove(key: string): Promise<void>;
}

export interface CaptchaProof {
  lot_number: string;
  captcha_output: string;
  pass_token: string;
  gen_time: string;
}

interface Login {
  device_name: string;
  username: string;
  password: string;
  transport: string;
  device_id?: string;
  telegram?: Record<string, string>;
  geetest?: CaptchaProof;
}

interface LoginResult {
  transport: string;
  user_id: string;
  device: Device;
  access_expires_at: string;
  refresh_expires_at: string;
}

interface ErrorBody {
  code?: string;
  message?: string;
  conflict_id?: string;
}

const messages: Record<string, string> = {
  GEETEST_REQUIRED: '需要完成人机验证',
  GEETEST_FAILED: '验证失败或已过期，请重新验证',
  MEMBERSHIP_EXPIRED: '账号已过期，请在站点续期或联系管理员',
  EMAIL_VERIFICATION_INVALID: '邮箱验证码不正确或已过期',
  TELEGRAM_BINDING_REQUIRED: '此账号需要首次绑定 Telegram',
  TELEGRAM_ALREADY_BOUND: '此账号已绑定，请再次点「登录」',
  TELEGRAM_PROOF_INVALID: '绑定码无效或已过期',
  APP_PLAYBACK_REQUIRED: '站点暂未开放此登录方式的播放权限，请联系管理员',
  MEDIA_CHANNEL_RESTRICTED: '站点未开放此音频功能',
  SESSION_SUSPENDED: '播放会话已暂停，点播放重新连接',
  SESSION_CLOSED: '播放会话已结束，点播放重新连接',
  PLAYBACK_TARGET_CHANGED: '播放目标已更新，请重试当前章节',
  MEDIA_UNAVAILABLE: '站点暂时无法提供这段音频',
  DIRECT_UNSUPPORTED: '此书无法直放，请在设置中选择自动播放',
  RESUME_POSITION_REQUIRED: '音频版本已变化，请从目录重新选择起点',
  MEDIA_VERSION_CHANGED: '音频版本已变化，请刷新专辑',
  CONFLICT_PENDING: '这本书有两处进度，请先选择续听位置',
  REVISION_MISMATCH: '内容已在其他设备更新，请刷新后重试',
  SYNC_WINDOW_EXPIRED: '这次收听的同步期限已过，记录已保留',
  SYNC_RECEIPT_EXPIRED: '回执已归档，未确认记录已保留',
  LOCAL_SIGN_IN: '登录已失效，请重新登录'
};

export class ApiError extends Error {
  status: number;
  code: string;
  retryAfter: number;
  conflictId?: string;
  constructor(status: number, code: string, detail: string = '', retryAfter: number = 0, conflictId?: string) {
    super(messages[code] || (status === 401 ? '登录已失效，请重新登录' :
      status === 404 ? '未找到对应内容，请核对站点和书库权限' :
      status >= 500 ? '站点暂时不可用（' + status + '）' :
      detail || (status === 429 ? '请求过于频繁或名额已满，请稍后重试' : '站点请求失败（' + status + '）')));
    this.status = status;
    this.code = code;
    this.retryAfter = retryAfter;
    this.conflictId = conflictId;
  }
}

export class NetworkError extends Error {
  constructor(message: string = '无法连接服务器，请检查网络和站点地址') {
    super(message);
  }
}

export function explain(err: Error): string {
  return err?.message && /[\u4e00-\u9fff]/.test(err.message) ? err.message.slice(0, 200) : '操作未完成，请稍后重试';
}

function sessionCookie(headers: string[], origin: string, refresh: boolean): string {
  const name = cookieName(origin, refresh);
  const path = refresh ? '/api/v1/auth/refresh' : '/api/v1';
  const rows: string[] = [];
  for (const header of headers) {
    for (const item of header.split(/,(?=\s*[!#$%&'*+.^_a-zA-Z0-9-]+=)/)) {
      if (item.trim().startsWith(name + '=')) rows.push(item.trim());
    }
  }
  const bad = '站点未返回匹配的安全登录信息，请检查协议和反向代理设置';
  if (rows.length !== 1) throw new Error(bad);
  const parts = rows[0].split(';').map((s: string) => s.trim());
  const token = parts[0].slice(name.length + 1);
  const attrs = new Map<string, string>();
  for (const attr of parts.slice(1)) {
    const eq = attr.indexOf('=');
    const key = (eq < 0 ? attr : attr.slice(0, eq)).trim().toLowerCase();
    if (attrs.has(key)) throw new Error(bad);
    attrs.set(key, eq < 0 ? '' : attr.slice(eq + 1).trim());
  }
  if (!/^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]+$/.test(token) ||
    (localHttp(origin) ? attrs.has('secure') : attrs.get('secure') !== '') || attrs.get('httponly') !== '' || attrs.get('path') !== path ||
    attrs.has('domain') || (attrs.has('max-age') && !(Number(attrs.get('max-age')) > 0)) ||
    (attrs.has('expires') && !(Date.parse(attrs.get('expires') ?? '') > Date.now()))) throw new Error(bad);
  return token;
}

export function credentials(origin: string, result: LoginResult, headers: string[]): Tokens {
  const accessUntil = Date.parse(result.access_expires_at);
  const refreshUntil = Date.parse(result.refresh_expires_at);
  if (originOf(origin) !== origin || result.transport !== 'web' || !result.device?.device_id || !result.user_id || result.device.revoked_at ||
    !(accessUntil > Date.now()) || !(refreshUntil > Date.now())) throw new Error('站点登录方式或有效期不兼容');
  return {
    origin, deviceId: safeId(result.device.device_id), userId: safeId(result.user_id),
    access: sessionCookie(headers, origin, false),
    refresh: sessionCookie(headers, origin, true),
    accessUntil, refreshUntil
  };
}

export function parse<T>(text: string): T {
  try {
    return JSON.parse(text) as T;
  } catch {
    throw new Error('站点返回的数据格式不兼容，请检查 Audnext 版本');
  }
}

const JSON_LIMIT = 24 * 1024 * 1024;

export class PublicSite {
  readonly origin: string;
  protected transport: Transport;
  protected vault: Vault;

  constructor(address: string, transport: Transport, vault: Vault) {
    this.origin = originOf(address);
    this.transport = transport;
    this.vault = vault;
  }

  protected async request(path: string, method: string, options: RequestOptions = {}, cookie?: string): Promise<ResponseData> {
    const { body, key, range, limit, ifMatch, signal, avatarToken } = options;
    const headers: Record<string, string> = { 'Accept': 'application/json', 'Cache-Control': 'no-store' };
    if (method !== 'GET' && method !== 'HEAD') headers['Origin'] = this.origin;
    if (body instanceof ArrayBuffer) {
      if (path !== 'me/avatar' || method !== 'PUT') throw new Error('不支持的图片上传地址');
      headers['Content-Type'] = 'image/jpeg';
      if (avatarToken) headers['X-Avatar-Upload'] = avatarToken;
    } else if (body !== undefined) headers['Content-Type'] = 'application/json';
    if (key) headers['Idempotency-Key'] = safeId(key);
    if (cookie) headers['Cookie'] = cookie;
    if (path.startsWith('media/') || path.startsWith('me/avatar/') || path.startsWith('discovery/avatars/')) {
      headers['Accept'] = '*/*';
      headers['Accept-Encoding'] = 'identity';
    }
    if (range) headers['Range'] = range;
    if (ifMatch) headers['If-Match'] = ifMatch;
    if (options.ifNoneMatch) {
      if (!usableTag(options.ifNoneMatch)) throw new Error('封面版本标记无效');
      headers['If-None-Match'] = options.ifNoneMatch;
      headers['Cache-Control'] = 'no-cache';
    }
    signal?.check();
    const sent = this.transport.send({ url: endpoint(this.origin, path), method, headers, body, maxBytes: limit ?? JSON_LIMIT, signal });
    const res = await (signal ? signal.watch(sent) : sent);
    signal?.check();
    if (res.status === 304 && options.ifNoneMatch && !res.data.byteLength &&
      res.headers['etag'] === options.ifNoneMatch) return res;
    if (res.status >= 300 && res.status < 400) throw new Error('站点要求重定向，请直接填写最终的站点地址');
    if (res.status < 200 || res.status >= 300) {
      let error: ErrorBody = {};
      if (res.data.byteLength <= 16384) {
        try {
          error = parse<ErrorBody>(this.transport.decode(res.data)) ?? {};
        } catch {
          // A proxy may return HTML. Never render the error document or the request.
        }
      }
      const message = typeof error.message === 'string' ? error.message.slice(0, 160) : '';
      throw new ApiError(res.status, error.code || res.headers['x-error-code'] || 'HTTP_' + res.status,
        message, Number(res.headers['retry-after'] ?? 0), error.conflict_id);
    }
    return res;
  }

  async site(signal?: Cancellation): Promise<Site> {
    const response = await this.request('site', 'GET', { signal });
    const site = parse<Site>(this.transport.decode(response.data));
    if (!site?.name || typeof site.name !== 'string') throw new Error('这个地址没有返回 Audnext 站点信息');
    if (site.setup_required) throw new Error('站点尚未初始化，请在网页完成初始设置');
    return site;
  }

  async submit<T>(path: string, body: string, key?: string): Promise<T> {
    const response = await this.request(path, 'POST', { body, key });
    return parse<T>(this.transport.decode(response.data) || '{}');
  }

  async login(name: string, password: string, device?: string, code?: string, proof?: CaptchaProof): Promise<Client> {
    const data: Login = {
      username: name.trim(), password, device_name: 'Audnext · HarmonyOS', transport: 'web',
      device_id: device, telegram: code === undefined ? undefined : { 'code': bindingCode(code) }, geetest: proof
    };
    const response = await this.request('auth/login', 'POST', { body: JSON.stringify(data) });
    const result = parse<LoginResult>(this.transport.decode(response.data));
    const tokens = credentials(this.origin, result, response.setCookies);
    const client = new Client(tokens, this.transport, this.vault);
    await this.vault.write(client.owner, tokens);
    return client;
  }

  async restore(profile: Profile): Promise<Client | undefined> {
    if (profile.origin !== this.origin) return undefined;
    const tokens = await this.vault.read(ownerKey(profile));
    if (!tokens || tokens.refreshUntil <= Date.now() || ownerKey(tokens) !== ownerKey(profile)) return undefined;
    return new Client(tokens, this.transport, this.vault);
  }
}

export class Client extends PublicSite {
  readonly owner: string;
  readonly deviceId: string;
  readonly userId: string;
  private tokens?: Tokens;
  private rotating?: Promise<void>;
  private closed: boolean = false;
  private detaching: boolean = false;
  onExpired?: () => void;

  constructor(tokens: Tokens, wire: Transport, vault: Vault) {
    super(tokens.origin, wire, vault);
    if (this.origin !== tokens.origin) throw new Error('登录信息与站点不匹配');
    this.owner = ownerKey(tokens);
    this.deviceId = tokens.deviceId;
    this.userId = tokens.userId;
    this.tokens = tokens;
  }

  async profile(site: Site): Promise<Profile> {
    const account = await this.get<Account>('me');
    if (!account.username || (account.user_id && account.user_id !== this.userId)) {
      throw new Error('账号信息与当前会话不匹配');
    }
    return { site, origin: this.origin, account, userId: this.userId, deviceId: this.deviceId, updated: Date.now() };
  }

  private active(): Tokens {
    if (!this.tokens || this.closed || this.detaching) throw new ApiError(401, 'LOCAL_SIGN_IN');
    return this.tokens;
  }

  private async expire(): Promise<void> {
    this.tokens = undefined;
    await this.vault.remove(this.owner);
    if (!this.closed && !this.detaching) this.onExpired?.();
  }

  private async rotate(old: Tokens): Promise<void> {
    try {
      if (old.refreshUntil <= Date.now()) throw new ApiError(401, 'LOCAL_SIGN_IN');
      const result = await this.request('auth/refresh', 'POST', {}, cookieName(this.origin, true) + '=' + old.refresh);
      const next = credentials(this.origin, parse<LoginResult>(this.transport.decode(result.data)), result.setCookies);
      if (ownerKey(next) !== this.owner) throw new ApiError(401, 'LOCAL_SIGN_IN');
      if (this.closed) return;
      await this.vault.write(this.owner, next);
      if (!this.closed) this.tokens = next;
    } catch (e) {
      if (e instanceof ApiError && e.status === 401) await this.expire();
      throw e;
    }
  }

  private async refresh(old: Tokens): Promise<void> {
    if (this.active() !== old) return;
    if (this.rotating) return this.rotating;
    this.rotating = this.rotate(old);
    try {
      await this.rotating;
    } finally {
      this.rotating = undefined;
    }
  }

  private async authorized(path: string, method: string, options: RequestOptions = {}): Promise<ResponseData> {
    const signal = options.signal;
    if (path.startsWith('auth/') && path !== 'auth/logout') throw new Error('此接口不能使用访问凭据');
    signal?.check();
    const first = this.active();
    if (first.accessUntil <= Date.now() + 30000) await this.refresh(first);
    for (let attempt = 0; attempt < 2; ++attempt) {
      const current = this.active();
      try {
        const response = await this.request(path, method, options, cookieName(this.origin, false) + '=' + current.access);
        this.active();
        return response;
      } catch (e) {
        if (!(e instanceof ApiError) || e.status !== 401 || this.closed) throw e;
        if (attempt === 1) {
          if (current === this.tokens) await this.expire();
          throw e;
        }
        await this.refresh(current);
      }
    }
    throw new ApiError(401, 'LOCAL_SIGN_IN');
  }

  async json<T>(method: string, path: string, body?: string, key?: string, signal?: Cancellation): Promise<T> {
    const res = await this.authorized(path, method, { body, key, signal });
    return parse<T>(res.data.byteLength ? this.transport.decode(res.data) : '{}');
  }

  get<T>(path: string, signal?: Cancellation): Promise<T> {
    return this.json<T>('GET', path, undefined, undefined, signal);
  }

  async records(id: string): Promise<string> {
    const res = await this.authorized('me/export/' + safeId(id), 'GET', { limit: 16 * 1024 * 1024 });
    if (!/^application\/json(?:;|$)/i.test(res.headers['content-type'] ?? '')) throw new Error('站点未返回 JSON 导出文件');
    return this.decode(res.data);
  }

  async saveAvatar(jpeg: ArrayBuffer, proof?: CaptchaProof, signal?: Cancellation): Promise<string> {
    if (jpeg.byteLength > 128 * 1024 || jpeg.byteLength < 4 || new DataView(jpeg).getUint16(0) !== 0xffd8) {
      throw new Error('请使用 128 KiB 以内的 JPEG 头像');
    }
    const permit = await this.json<AvatarPermit>('POST', 'me/avatar/authorize',
      JSON.stringify({ geetest: proof }), undefined, signal);
    const token = permit.upload_token;
    if (token !== null && (typeof token !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(token))) {
      throw new Error('无法确认头像上传权限，请重试');
    }
    const response = await this.authorized('me/avatar', 'PUT', {
      body: jpeg, avatarToken: token ?? undefined, limit: 65536, signal
    });
    return safeId(parse<AvatarResult>(this.decode(response.data)).avatar_id);
  }

  async artwork(url: string, large: boolean, ifNoneMatch?: string): Promise<ResponseData> {
    const route = /^\/api\/v1\/(me\/avatar|discovery\/avatars)\/[\w-]+$/.test(url) ? url.slice(API.length) :
      mediaPath(url, undefined, 'covers') + (large ? '/480' : '/240');
    return this.authorized(route, 'GET', { limit: 4 * 1024 * 1024, ifNoneMatch });
  }

  async media(path: string, limit: number, range?: string, etag?: string, signal?: Cancellation): Promise<ResponseData> {
    const api = mediaPath(path);
    if (range && !/^bytes=\d+-\d+$/.test(range)) throw new Error('媒体范围无效');
    if (etag && !/^"[\x21\x23-\x7e]+"$/.test(etag)) throw new Error('媒体版本标记无效');
    return this.authorized(api, 'GET', { range, limit, ifMatch: etag, signal });
  }

  decode(data: ArrayBuffer): string {
    return this.transport.decode(data);
  }

  async disconnect(logout: boolean): Promise<void> {
    let error: Error | undefined;
    if (logout && this.tokens) {
      try {
        await this.json<object>('POST', 'auth/logout');
      } catch (e) {
        error = e as Error;
      }
    }
    // Reject new reads immediately, but finish persisting a refresh already accepted by the server.
    // Dropping those cookies on an account switch would leave a spent refresh token in secure storage.
    this.detaching = true;
    try {
      await this.rotating;
    } catch {
      // Complete local logout even if the last credential rotation failed.
    }
    this.closed = true;
    this.tokens = undefined;
    if (logout) await this.vault.remove(this.owner);
    if (error) throw new Error('本机已退出，站点未确认注销，可在设备管理中撤销');
  }
}

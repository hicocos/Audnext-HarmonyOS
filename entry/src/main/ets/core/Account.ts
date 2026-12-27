import { Book } from './Models';
import { CaptchaProof, Client, parse, PublicSite, safeId } from './Site';
import { Feedback, Message, Notice, params } from './Library';

export interface SecurityEvent {
  event_id: number;
  action: string;
  occurred_at: string;
}

export interface Email {
  email?: string;
  pending_email?: string;
  enabled: boolean;
  delivery_available: boolean;
}

interface ReminderSchedule {
  lead_days: number;
  hour: number;
  end_hour: number;
}

export interface TelegramAccount {
  schedule?: ReminderSchedule;
  revision: number;
  subscribed: boolean;
  username?: string;
  registered_at: string;
}

export interface ExportStatus {
  state: string;
  export_id?: string;
  expires_at?: string;
  error?: string;
  page_number?: number;
  has_more?: boolean;
}

interface Envelope {
  format_version: number;
  user_id: string;
  page_number: number;
  has_more: boolean;
  progress: object[];
  bookmarks: object[];
  history: object[];
}

export function exportId(status: ExportStatus, now: number = Date.now()): string {
  if (status.state !== 'ready' || !status.export_id || !Number.isSafeInteger(status.page_number) ||
    (status.page_number ?? 0) < 1) throw new Error('导出卷尚未准备好');
  if (!(Date.parse(status.expires_at ?? '') > now)) throw new Error('导出卷已到期，请刷新');
  return safeId(status.export_id);
}

export function validateExport(body: string, status: ExportStatus, userId: string): string {
  exportId(status);
  const data = parse<Envelope>(body);
  if (!data || data.format_version !== 1 || Object.keys(data).length !== 7 ||
    data.page_number !== status.page_number || data.has_more !== !!status.has_more) {
    throw new Error('导出卷或文件格式已变化，请刷新后重试');
  }
  if (data.user_id !== userId) throw new Error('导出卷与当前账号不匹配');
  for (const rows of [data.progress, data.bookmarks, data.history]) {
    if (!Array.isArray(rows) || rows.length > 2000 || rows.some(r => !r || typeof r !== 'object' || Array.isArray(r))) {
      throw new Error('导出记录数量或格式有误');
    }
  }
  return '进度 ' + data.progress.length + ' 本 · 书签 ' + data.bookmarks.length + ' 条 · 历史 ' + data.history.length + ' 条';
}

export function passwordChange(before: string, next: string, confirm: string): string {
  if (!before) throw new Error('请填写当前密码');
  if (Array.from(next).length < 12) throw new Error('新密码至少 12 个字符');
  if (next !== confirm) throw new Error('两次输入的新密码不一致');
  if (next === before) throw new Error('请使用与当前密码不同的新密码');
  return JSON.stringify({ current_password: before, new_password: next });
}

export interface TaskProgress {
  day: string;
  checked_in: boolean;
  streak: number;
  listened_ms: number;
  listening_claimed: boolean;
}

export interface Rewards {
  checkin_points: number;
  listen_minutes: number;
  listen_points: number;
  week_discount: number;
  month_discount: number;
  year_discount: number;
}

export interface Wallet {
  enabled: boolean;
  balance: number;
  points_per_day: number;
  membership_status: string;
  membership_expires_at?: string;
  rewards: Rewards;
  progress?: TaskProgress;
}

export function cost(wallet: Wallet, days: number): number {
  const r = wallet.rewards;
  if (!r || !Number.isSafeInteger(wallet.points_per_day) || wallet.points_per_day <= 0) {
    throw new Error('站点的积分续期规则无效');
  }
  const discount = days === 7 ? r.week_discount : days === 30 ? r.month_discount : days === 365 ? r.year_discount : 0;
  const total = wallet.points_per_day * days * (100 - (discount ?? 0));
  if (![7, 30, 365].includes(days) || !Number.isSafeInteger(total) || total <= 0 || !Number.isInteger(discount ?? 0) || discount < 0 || discount >= 100) {
    throw new Error('站点的积分续期规则无效');
  }
  return Math.ceil(total / 100);
}

export interface Renewal {
  days: number;
  max_points: number;
}

interface RenewalReceipt {
  idempotency_key: string;
  kind: string;
  delta: number;
  days: number;
  membership_expires_at: string;
}

export async function expiredBalance(api: PublicSite, name: string, password: string,
  proof?: CaptchaProof): Promise<Wallet> {
  const wallet = await api.submit<Wallet>('auth/membership-points',
    JSON.stringify({ username: name.trim(), password, geetest: proof }));
  if (typeof wallet?.enabled !== 'boolean' || !Number.isSafeInteger(wallet.balance) || wallet.balance < 0) {
    throw new Error('站点返回的积分信息无效');
  }
  if (wallet.enabled) {
    for (const days of [7, 30, 365]) cost(wallet, days);
  }
  return wallet;
}

export async function renewExpired(api: PublicSite, name: string, password: string, wallet: Wallet, quote: Renewal,
  key: string, proof?: CaptchaProof): Promise<void> {
  if (!key || !wallet.enabled || wallet.membership_status === 'permanent' || quote.max_points !== cost(wallet, quote.days) ||
    quote.max_points > wallet.balance) throw new Error('续期信息已变化，请重新查看积分');
  const body = JSON.stringify({ username: name.trim(), password, days: quote.days, max_points: quote.max_points, geetest: proof });
  const receipt = await api.submit<RenewalReceipt>('auth/renew-membership', body, key);
  if (receipt?.idempotency_key !== key || receipt.kind !== 'renew' || receipt.days !== quote.days ||
    !Number.isSafeInteger(receipt.delta) || receipt.delta >= 0 || receipt.delta < -quote.max_points ||
    !Number.isFinite(Date.parse(receipt.membership_expires_at))) {
    throw new Error('未能核对续期结果，请重新登录查看会员状态');
  }
}

export const categoryLabels = ['一般建议', '播放问题', '书籍资料', '其他异议'];
export const categories = ['general', 'playback', 'metadata', 'dispute'];

export function feedbackBody(text: string, index: number, book?: Book, source: string = 'player'): string {
  const message = text.trim();
  if (!message || message.length > 2000 || !categories[index]) throw new Error('请填写 1 至 2000 个字符的反馈');
  return JSON.stringify({ message, category: categories[index], source: book ? source : 'personal',
    item_id: book ? safeId(book.item_id) : undefined, media_version_id: book?.media_version_id });
}

export function inboxPath(messages: boolean, unread: boolean, after?: string): string {
  return 'me/notifications' + params({ recent: 'true', after, unread: unread ? 'true' : undefined,
    include_messages: messages ? 'true' : undefined });
}

export function noticeTitle(n: Notice): string {
  if (n.kind === 'message') return n.title?.trim() || '站内消息';
  return n.status === 'resolved' ? '反馈已解决' : n.status === 'working' ? '管理员正在处理你的反馈' : '反馈有新进展';
}

export interface Content {
  title?: string;
  body: string;
  reply?: string;
  created: string;
}

export async function noticeContent(client: Client, notice: Notice): Promise<Content> {
  if (notice.kind === 'message') {
    const value = await client.get<Message>('me/messages/' + safeId(notice.notification_id));
    if (value.message_id !== notice.notification_id) throw new Error('站点返回的消息不匹配');
    return { title: value.title, body: value.body, created: value.created_at };
  }
  if (!notice.feedback_id) throw new Error('消息没有对应的反馈');
  const value = await client.get<Feedback>('me/feedback/' + safeId(notice.feedback_id));
  if (value.feedback_id !== notice.feedback_id) throw new Error('站点返回的反馈不匹配');
  return { body: value.message, reply: value.reply, created: value.created_at };
}

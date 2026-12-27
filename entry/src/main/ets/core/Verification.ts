import { CaptchaScene, Site } from './Models';
import { bindingCode, CaptchaProof, parse, PublicSite } from './Site';
import { clamp } from './Timeline';

interface Challenge extends CaptchaScene {
  risk_type?: string;
}

export function readProof(raw: string): CaptchaProof | undefined {
  if (!raw || raw === 'null' || raw === 'undefined') return undefined;
  if (raw.length > 16384) throw new Error('验证结果不正确');
  const value = parse<Record<string, string>>(raw);
  const keys = ['lot_number', 'captcha_output', 'pass_token', 'gen_time'];
  if (typeof value !== 'object' || !value || Object.keys(value).length !== 4 ||
    keys.some(key => typeof value[key] !== 'string' || !value[key].trim())) {
    throw new Error('验证未完成，请重试');
  }
  return { lot_number: value.lot_number, captcha_output: value.captcha_output,
    pass_token: value.pass_token, gen_time: value.gen_time };
}

export async function verificationPage(api: PublicSite, scene: string, template: string): Promise<string> {
  const config = (await api.site()).geetest;
  const rule = config?.scenes?.[scene];
  if (!rule || !config || !['smart', 'invisible', 'slide'].includes(rule.mode)) throw new Error('请检查站点人机验证设置');
  const result: Challenge = rule.mode === 'smart' ? rule :
    await api.submit<Challenge>('geetest/challenge', JSON.stringify({ scene }));
  if (rule.captcha_id !== result.captcha_id || result.mode !== rule.mode ||
    (result.mode !== 'smart' && !result.risk_type)) throw new Error('验证配置已改变，请重试');
  const json = JSON.stringify({
    mode: result.mode,
    options: {
      captchaId: result.captcha_id, product: 'bind', protocol: 'https://',
      riskType: result.mode === 'smart' ? undefined : result.risk_type,
      language: config.language !== 'auto' ? config.language : undefined,
      timeout: clamp(config.timeout_ms ?? 10000, 1000, 60000),
      hideSuccess: result.mode === 'invisible' || !!config.hide_success,
      mask: { outside: config.outside_close !== false }
    }
  }).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
  return template.replace('__CHALLENGE__', () => json);
}

export class AccountForm {
  name = '';
  password = '';
  confirmation = '';
  invite = '';
  email = '';
  emailCode = '';
  recovery = '';
  telegram = '';
}

export async function submitAccount(api: PublicSite, site: Site, mode: string, form: AccountForm,
  proof?: CaptchaProof): Promise<void> {
  const reset = mode === 'recover';
  const mail = mode === 'registration_code';
  if (!mail) {
    if (!form.name.trim()) throw new Error('请填写用户名');
    if (Array.from(form.password).length < (reset ? 9 : 6)) throw new Error(reset ? '新密码至少 9 个字符' : '密码至少 6 个字符');
    if (form.password !== form.confirmation) throw new Error('两次输入的密码不一致');
  }
  if (reset && !/^[A-Za-z0-9_-]{43}$/.test(form.recovery.trim())) throw new Error('请填写完整的恢复码');
  if (!reset && site.registration === 'invite' && !form.invite.trim()) throw new Error('请填写邀请码');
  const verifyEmail = !reset && !!site.registration_email_required;
  if (verifyEmail && !form.email.includes('@')) throw new Error('请填写邮箱');
  if (verifyEmail && !mail && !/^\d{6}$/.test(form.emailCode.trim())) throw new Error('请填写六位邮箱验证码');
  const body = {
    username: mail ? undefined : form.name.trim(), password: mail ? undefined : form.password,
    code: reset ? form.recovery.trim() : undefined, invite: reset ? undefined : form.invite.trim() || undefined,
    email: verifyEmail ? form.email.trim() : undefined, email_code: verifyEmail && !mail ? form.emailCode.trim() : undefined,
    telegram: !reset && site.telegram_bot ? { code: bindingCode(form.telegram) } : undefined,
    geetest: proof
  };
  await api.submit<object>(mail ? 'auth/registration-code' : reset ? 'auth/recover' : 'auth/join', JSON.stringify(body));
}

// Normalise before truncating, including input from full-width IMEs.
export function emailDigits(text: string): string {
  const zero = [48, 0xff10, 0x660, 0x6f0, 0x966, 0x9e6, 0xe50];
  let code = '';
  for (let i = 0; i < Math.min(text.length, 4096) && code.length < 6; i++) {
    const value = text.charCodeAt(i);
    for (const first of zero) {
      if (value >= first && value < first + 10) {
        code += String(value - first);
        break;
      }
    }
  }
  return code;
}

export function pasteEmailCode(value: string, start: number, end: number, text: string): string {
  const incoming = emailDigits(text);
  if (incoming.length === 6) return incoming;
  if (!incoming) return value;
  const left = value.slice(0, Math.min(start, end));
  const right = value.slice(Math.max(start, end));
  return left + incoming.slice(0, Math.max(0, 6 - left.length - right.length)) + right;
}

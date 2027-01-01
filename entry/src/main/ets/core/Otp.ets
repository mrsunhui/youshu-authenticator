export enum TotpAlgorithm {
  SHA1 = 'SHA1',
  SHA256 = 'SHA256',
  SHA512 = 'SHA512'
}

export interface TotpAccount {
  issuer: string;
  name: string;
  secret: string;
  algorithm: TotpAlgorithm;
  digits: number;
  period: number;
}

export type SignMac = (algorithm: TotpAlgorithm, secret: Uint8Array, message: Uint8Array) => Promise<Uint8Array>;

export class OtpInputError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'OtpInputError';
  }
}

const BASE32_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const MAX_SECRET_BYTES = 128;
const MAX_URI_LENGTH = 4096;
const INVALID_SECRET_MESSAGE = '请输入有效的 Base32 设置密钥。';
const FORBIDDEN_LABEL_CHARACTERS = /[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]/;

function decodeUriPart(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch (_) {
    throw new OtpInputError('设置链接包含无效编码。');
  }
}

export function parseQueryFields(query: string): Map<string, string> {
  const fields = new Map<string, string>();
  for (const part of query.split('&')) {
    if (part.length === 0) {
      continue;
    }
    const separator = part.indexOf('=');
    if (separator < 0) {
      continue;
    }
    const key = decodeUriPart(part.slice(0, separator));
    if (fields.has(key)) {
      throw new OtpInputError('设置链接包含重复参数。');
    }
    fields.set(key, decodeUriPart(part.slice(separator + 1)));
  }
  return fields;
}

export function decodeBase32(value: string): Uint8Array {
  const compact = value.replace(/\s/g, '');
  const parts = /^([A-Za-z2-7]+)(=*)$/.exec(compact);
  if (parts === null) {
    throw new OtpInputError(INVALID_SECRET_MESSAGE);
  }
  const encoded = parts[1].toUpperCase();
  const padding = parts[2].length;
  const expectedPadding = (8 - encoded.length % 8) % 8;
  const byteCount = Math.floor(encoded.length * 5 / 8);
  if ((padding !== 0 && padding !== expectedPadding) ||
    byteCount < 1 || byteCount > MAX_SECRET_BYTES ||
    Math.ceil(byteCount * 8 / 5) !== encoded.length) {
    throw new OtpInputError(INVALID_SECRET_MESSAGE);
  }

  const bytes = new Uint8Array(byteCount);
  let buffer = 0;
  let bits = 0;
  let position = 0;
  for (let index = 0; index < encoded.length; index++) {
    buffer = (buffer << 5) | BASE32_ALPHABET.indexOf(encoded.charAt(index));
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes[position++] = (buffer >>> bits) & 0xff;
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer !== 0) {
    throw new OtpInputError(INVALID_SECRET_MESSAGE);
  }
  return bytes;
}

export function encodeBase32(bytes: Uint8Array): string {
  let output = '';
  let buffer = 0;
  let bits = 0;
  for (let index = 0; index < bytes.length; index++) {
    buffer = (buffer << 8) | bytes[index];
    bits += 8;
    while (bits >= 5) {
      bits -= 5;
      output += BASE32_ALPHABET.charAt((buffer >>> bits) & 31);
    }
    buffer &= (1 << bits) - 1;
  }
  if (bits > 0) {
    output += BASE32_ALPHABET.charAt((buffer << (5 - bits)) & 31);
  }
  return output;
}

export function normalizeTotpAccount(account: TotpAccount): TotpAccount {
  const issuer = account.issuer.trim();
  const name = account.name.trim();
  if (name.length < 1 || name.length > 80 || issuer.length > 60 ||
    FORBIDDEN_LABEL_CHARACTERS.test(issuer + name)) {
    throw new OtpInputError('请输入 1 至 80 字符的账户名称，服务商最多 60 字符。');
  }
  if (account.algorithm !== TotpAlgorithm.SHA1 && account.algorithm !== TotpAlgorithm.SHA256 &&
    account.algorithm !== TotpAlgorithm.SHA512) {
    throw new OtpInputError('此验证码的算法不受支持。');
  }
  if (account.digits !== 6 && account.digits !== 8) {
    throw new OtpInputError('验证码长度必须为 6 位或 8 位。');
  }
  if (!Number.isInteger(account.period) || account.period < 1 || account.period > 3600) {
    throw new OtpInputError('验证码刷新周期必须是 1 至 3600 秒。');
  }
  return {
    issuer,
    name,
    secret: encodeBase32(decodeBase32(account.secret)),
    algorithm: account.algorithm,
    digits: account.digits,
    period: account.period
  };
}

export function createManualTotpAccount(issuer: string, name: string, secret: string): TotpAccount {
  return normalizeTotpAccount({
    issuer,
    name,
    secret,
    algorithm: TotpAlgorithm.SHA1,
    digits: 6,
    period: 30
  });
}

export function parseOtpAuthUri(input: string): TotpAccount {
  const uri = input.trim();
  if (/^phonefactor:/i.test(uri)) {
    throw new OtpInputError('这是微软专用激活码。请在账户安全设置中选择其他验证器应用。');
  }
  if (/^otpauth:\/\/hotp\//i.test(uri)) {
    throw new OtpInputError('这个账户使用计数器验证码（HOTP）。请选择基于时间的验证码。');
  }
  const parts = uri.length <= MAX_URI_LENGTH ? /^otpauth:\/\/totp\/([^/?#]+)\?([^#]+)$/i.exec(uri) : null;
  if (parts === null) {
    throw new OtpInputError('请使用验证器应用的设置二维码，或输入 Base32 设置密钥。');
  }

  const label = decodeUriPart(parts[1]).trim();
  const fields = parseQueryFields(parts[2]);
  const separator = label.indexOf(':');
  const labelIssuer = separator < 0 ? '' : label.slice(0, separator).trim();
  const queryIssuer = (fields.get('issuer') ?? '').trim();
  if (labelIssuer.length > 0 && queryIssuer.length > 0 && labelIssuer !== queryIssuer) {
    throw new OtpInputError('二维码中的服务商名称不一致。');
  }
  const secret = fields.get('secret');
  if (!secret) {
    throw new OtpInputError('二维码中缺少设置密钥。');
  }
  const digits = fields.get('digits') ?? '6';
  const period = fields.get('period') ?? '30';
  if (!/^\d+$/.test(digits) || !/^\d+$/.test(period)) {
    throw new OtpInputError('二维码中的验证码长度或刷新周期无效。');
  }
  return normalizeTotpAccount({
    issuer: queryIssuer || labelIssuer,
    name: separator < 0 ? label : label.slice(separator + 1),
    secret,
    algorithm: (fields.get('algorithm') ?? 'SHA1').toUpperCase() as TotpAlgorithm,
    digits: Number(digits),
    period: Number(period)
  });
}

export function totpTimeStep(timeMs: number, period: number): number {
  return Math.floor(timeMs / 1000 / period);
}

export function secondsUntilNextStep(timeMs: number, period: number): number {
  return period - Math.floor(timeMs / 1000) % period;
}

export async function generateTotp(account: TotpAccount, timeMs: number, sign: SignMac): Promise<string> {
  let counter = totpTimeStep(timeMs, account.period);
  if (!Number.isSafeInteger(counter) || counter < 0) {
    throw new Error('设备时间无效。');
  }
  const message = new Uint8Array(8);
  for (let index = 7; index >= 0; index--) {
    message[index] = counter % 256;
    counter = Math.floor(counter / 256);
  }

  const secret = decodeBase32(account.secret);
  try {
    const digest = await sign(account.algorithm, secret, message);
    if (digest.length < 20) {
      throw new Error('验证码计算失败。');
    }
    const offset = digest[digest.length - 1] & 15;
    const value = ((digest[offset] & 127) << 24) |
      (digest[offset + 1] << 16) |
      (digest[offset + 2] << 8) |
      digest[offset + 3];
    return (value % Math.pow(10, account.digits)).toString().padStart(account.digits, '0');
  } finally {
    secret.fill(0);
  }
}

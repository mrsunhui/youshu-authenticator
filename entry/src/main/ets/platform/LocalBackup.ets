import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { parseBackupAccounts } from '../core/Backup';
import { OtpInputError } from '../core/Otp';
import type { TotpAccount } from '../core/Otp';
import { decodeUtf8 } from './DeviceOtp';

const encoder = util.TextEncoder.create('utf-8');
const MAGIC = encoder.encodeInto('YOUSHU2FA');
const FORMAT_VERSION = 1;
const SALT_BYTES = 16;
const IV_BYTES = 12;
const TAG_BYTES = 16;
const VERSION_OFFSET = MAGIC.length;
const SALT_OFFSET = VERSION_OFFSET + 1;
const IV_OFFSET = SALT_OFFSET + SALT_BYTES;
const HEADER_BYTES = IV_OFFSET + IV_BYTES;
const MAX_BACKUP_BYTES = 4 * 1024 * 1024;
const PBKDF2_ITERATIONS = 600000;
const MIN_PASSWORD_LENGTH = 12;
const BACKUP_PREFERENCES_NAME = 'youshu_backup';
const LAST_BACKUP_AT_KEY = 'last_backup_at';

export async function loadLastBackupAt(context: common.Context): Promise<number> {
  const store = await preferences.getPreferences(context, BACKUP_PREFERENCES_NAME);
  const stored = await store.get(LAST_BACKUP_AT_KEY, 0) as number;
  return stored > 0 ? stored : 0;
}

export async function persistLastBackupAt(context: common.Context, timestamp: number): Promise<void> {
  const store = await preferences.getPreferences(context, BACKUP_PREFERENCES_NAME);
  await store.put(LAST_BACKUP_AT_KEY, timestamp);
  await store.flush();
}

async function deriveBackupKey(password: string, salt: Uint8Array): Promise<cryptoFramework.SymKey> {
  const passwordBytes = encoder.encodeInto(password);
  try {
    const derived = await cryptoFramework.createKdf('PBKDF2|SHA256').generateSecret({
      algName: 'PBKDF2',
      password: passwordBytes,
      salt,
      iterations: PBKDF2_ITERATIONS,
      keySize: 32
    } as cryptoFramework.PBKDF2Spec);
    try {
      return await cryptoFramework.createSymKeyGenerator('AES256').convertKey(derived);
    } finally {
      derived.data.fill(0);
    }
  } finally {
    passwordBytes.fill(0);
  }
}

function gcmParams(header: Uint8Array, tag: Uint8Array): cryptoFramework.GcmParamsSpec {
  return {
    algName: 'GcmParamsSpec',
    iv: { data: header.subarray(IV_OFFSET) },
    aad: { data: header },
    authTag: { data: tag }
  };
}

function hasValidHeader(bytes: Uint8Array): boolean {
  if (bytes.length <= HEADER_BYTES + TAG_BYTES) {
    return false;
  }
  for (let index = 0; index < MAGIC.length; index++) {
    if (bytes[index] !== MAGIC[index]) {
      return false;
    }
  }
  return bytes[VERSION_OFFSET] === FORMAT_VERSION;
}

async function encryptBackup(accounts: TotpAccount[], password: string): Promise<Uint8Array> {
  if (password.trim().length < MIN_PASSWORD_LENGTH) {
    throw new OtpInputError('备份密码至少需要 12 个字符。');
  }
  const plaintext = encoder.encodeInto(JSON.stringify(accounts));
  try {
    if (plaintext.length + HEADER_BYTES + TAG_BYTES > MAX_BACKUP_BYTES) {
      throw new OtpInputError('令牌数据超过 4 MB，无法导出为单个备份。');
    }
    const random = await cryptoFramework.createRandom().generateRandom(SALT_BYTES + IV_BYTES);
    const header = new Uint8Array(HEADER_BYTES);
    header.set(MAGIC);
    header[VERSION_OFFSET] = FORMAT_VERSION;
    header.set(random.data, SALT_OFFSET);
    const key = await deriveBackupKey(password, header.subarray(SALT_OFFSET, IV_OFFSET));
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, gcmParams(header, new Uint8Array(TAG_BYTES)));
    const encrypted = await cipher.doFinal({ data: plaintext });
    const bytes = new Uint8Array(header.length + encrypted.data.length);
    bytes.set(header);
    // CryptoFramework appends the authentication tag to the ciphertext.
    bytes.set(encrypted.data, header.length);
    return bytes;
  } finally {
    plaintext.fill(0);
  }
}

export async function decryptBackup(bytes: Uint8Array, password: string): Promise<TotpAccount[]> {
  if (!hasValidHeader(bytes)) {
    throw new OtpInputError('文件不是受支持的有数令牌备份，或备份已损坏。');
  }
  const header = bytes.subarray(0, HEADER_BYTES);
  const tagStart = bytes.length - TAG_BYTES;
  let plaintext: cryptoFramework.DataBlob;
  try {
    const key = await deriveBackupKey(password, header.subarray(SALT_OFFSET, IV_OFFSET));
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, gcmParams(header, bytes.subarray(tagStart)));
    plaintext = await cipher.doFinal({ data: bytes.subarray(HEADER_BYTES, tagStart) });
  } catch (error) {
    const failure = error as BusinessError;
    hilog.info(0x0000, 'YoushuAuth',
      'Backup decryption failed in crypto: code=%{public}d, message=%{public}s',
      failure.code, failure.message);
    throw new OtpInputError('无法解密备份。请检查密码，或确认文件是否完整。');
  }
  try {
    return parseBackupAccounts(decodeUtf8(plaintext.data));
  } finally {
    plaintext.data.fill(0);
  }
}

export async function selectBackup(context: common.Context): Promise<Uint8Array | undefined> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = 1;
  const uris = await new picker.DocumentViewPicker(context).select(options);
  if (uris.length === 0) {
    return undefined;
  }

  const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_ONLY);
  try {
    const info = await fileIo.stat(file.fd);
    if (!info.isFile() || info.size > MAX_BACKUP_BYTES || info.size <= HEADER_BYTES + TAG_BYTES) {
      throw new OtpInputError('请选择一个完整的备份文件，文件大小须小于或等于 4 MB。');
    }
    const bytes = new Uint8Array(info.size);
    const chunk = new ArrayBuffer(Math.min(info.size, 65536));
    for (let position = 0; position < bytes.length;) {
      const length = Math.min(chunk.byteLength, bytes.length - position);
      const read = await fileIo.read(file.fd, chunk, { length });
      if (read === 0) {
        throw new OtpInputError('备份文件读取不完整。');
      }
      bytes.set(new Uint8Array(chunk, 0, read), position);
      position += read;
    }
    if (await fileIo.read(file.fd, chunk, { length: 1 }) !== 0) {
      throw new OtpInputError('备份文件在读取时发生变化，请重新选择。');
    }
    if (!hasValidHeader(bytes)) {
      throw new OtpInputError('文件不是受支持的有数令牌备份，或备份已损坏。');
    }
    return bytes;
  } finally {
    await fileIo.close(file);
  }
}

export async function saveBackup(context: common.Context, accounts: TotpAccount[], password: string): Promise<boolean> {
  const bytes = await encryptBackup(accounts, password);
  const options = new picker.DocumentSaveOptions();
  const date = new Date().toISOString().replace(/[:.]/g, '-');
  options.newFileNames = [`youshu-authenticator-${date}.ys2fa`];
  const uris = await new picker.DocumentViewPicker(context).save(options);
  if (uris.length === 0) {
    return false;
  }

  const file = await fileIo.open(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    const buffer = bytes.buffer as ArrayBuffer;
    for (let position = 0; position < buffer.byteLength;) {
      const written = await fileIo.write(file.fd, position === 0 ? buffer : buffer.slice(position));
      if (written === 0) {
        throw new Error('备份文件写入不完整。');
      }
      position += written;
    }
    await fileIo.fsync(file.fd);
  } finally {
    await fileIo.close(file);
  }
  return true;
}

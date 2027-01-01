import { encodeBase32, normalizeTotpAccount, OtpInputError, parseQueryFields, TotpAlgorithm } from './Otp';
import type { TotpAccount } from './Otp';

export interface GoogleMigrationBatch {
  accounts: TotpAccount[];
  skipped: number;
  page: number;
  pages: number;
}

type DecodeUtf8 = (bytes: Uint8Array) => string;

const BASE64_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const MAX_URI_LENGTH = 16384;
const MIGRATION_VERSION = 1;
const OTP_TYPE_TOTP = 2;
const TAG_OTP_PARAMETERS = 10;
const TAG_VERSION = 16;
const TAG_BATCH_SIZE = 24;
const TAG_BATCH_INDEX = 32;
const TAG_ENTRY_SECRET = 10;
const TAG_ENTRY_NAME = 18;
const TAG_ENTRY_ISSUER = 26;
const TAG_ENTRY_ALGORITHM = 32;
const TAG_ENTRY_DIGITS = 40;
const TAG_ENTRY_TYPE = 48;

function invalidMigration(): OtpInputError {
  return new OtpInputError('Google Authenticator 迁移码已损坏或格式不受支持。');
}

function decodeBase64(value: string): Uint8Array {
  const normalized = value.replace(/-/g, '+').replace(/_/g, '/');
  const encoded = normalized.replace(/=+$/, '');
  const padding = normalized.length - encoded.length;
  if (!/^[A-Za-z0-9+/]+$/.test(encoded) || encoded.length % 4 === 1 ||
    (padding !== 0 && padding !== (4 - encoded.length % 4) % 4)) {
    throw invalidMigration();
  }

  const output = new Uint8Array(Math.floor(encoded.length * 6 / 8));
  let buffer = 0;
  let bits = 0;
  let position = 0;
  for (let index = 0; index < encoded.length; index++) {
    buffer = (buffer << 6) | BASE64_ALPHABET.indexOf(encoded.charAt(index));
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      output[position++] = (buffer >>> bits) & 0xff;
      buffer &= (1 << bits) - 1;
    }
  }
  if (buffer !== 0) {
    throw invalidMigration();
  }
  return output;
}

class ProtoReader {
  private data: Uint8Array;
  private offset: number = 0;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  hasNext(): boolean {
    return this.offset < this.data.length;
  }

  uint32(): number {
    let value = 0;
    for (let index = 0; index < 5; index++) {
      const byte = this.nextByte();
      value += (byte & 127) * Math.pow(128, index);
      if (byte < 128) {
        if (value > 0xffffffff) {
          throw invalidMigration();
        }
        return value;
      }
    }
    throw invalidMigration();
  }

  bytes(): Uint8Array {
    const length = this.uint32();
    const start = this.offset;
    this.advance(length);
    return this.data.subarray(start, this.offset);
  }

  skip(wire: number): void {
    switch (wire) {
      case 0:
        for (let index = 0; index < 10; index++) {
          if (this.nextByte() < 128) {
            return;
          }
        }
        break;
      case 1:
        this.advance(8);
        return;
      case 2:
        this.advance(this.uint32());
        return;
      case 5:
        this.advance(4);
        return;
    }
    throw invalidMigration();
  }

  private nextByte(): number {
    if (!this.hasNext()) {
      throw invalidMigration();
    }
    return this.data[this.offset++];
  }

  private advance(length: number): void {
    if (length > this.data.length - this.offset) {
      throw invalidMigration();
    }
    this.offset += length;
  }
}

function readAccount(bytes: Uint8Array, decodeUtf8: DecodeUtf8): TotpAccount | undefined {
  const reader = new ProtoReader(bytes);
  let secret = new Uint8Array(0);
  let name = '';
  let issuer = '';
  let algorithm = 0;
  let digits = 0;
  let type = 0;
  while (reader.hasNext()) {
    const tag = reader.uint32();
    if (tag < 8) {
      throw invalidMigration();
    }
    switch (tag) {
      case TAG_ENTRY_SECRET:
        secret = reader.bytes();
        break;
      case TAG_ENTRY_NAME:
        name = decodeUtf8(reader.bytes());
        break;
      case TAG_ENTRY_ISSUER:
        issuer = decodeUtf8(reader.bytes()).trim();
        break;
      case TAG_ENTRY_ALGORITHM:
        algorithm = reader.uint32();
        break;
      case TAG_ENTRY_DIGITS:
        digits = reader.uint32();
        break;
      case TAG_ENTRY_TYPE:
        type = reader.uint32();
        break;
      default:
        reader.skip(tag & 7);
    }
  }

  if (type !== OTP_TYPE_TOTP || algorithm > 3 || digits > 2) {
    return undefined;
  }
  const separator = name.indexOf(':');
  if (separator > 0) {
    const prefix = name.slice(0, separator).trim();
    if (issuer.length === 0 || prefix === issuer) {
      issuer = prefix;
      name = name.slice(separator + 1);
    }
  }
  return normalizeTotpAccount({
    issuer,
    name,
    secret: encodeBase32(secret),
    period: 30,
    digits: digits === 2 ? 8 : 6,
    algorithm: algorithm === 3 ? TotpAlgorithm.SHA512 :
      algorithm === 2 ? TotpAlgorithm.SHA256 : TotpAlgorithm.SHA1
  });
}

export function parseGoogleMigration(input: string, decodeUtf8: DecodeUtf8): GoogleMigrationBatch {
  const uri = input.trim();
  const parts = uri.length <= MAX_URI_LENGTH ?
    /^otpauth-migration:\/\/offline\?([^#]+)$/i.exec(uri) : null;
  if (parts === null) {
    throw invalidMigration();
  }
  const fields = parseQueryFields(parts[1]);
  const data = fields.get('data');
  if (!data) {
    throw invalidMigration();
  }

  const payload = decodeBase64(data);
  try {
    const reader = new ProtoReader(payload);
    const accounts: TotpAccount[] = [];
    let skipped = 0;
    let version = 0;
    let pages = 1;
    let index = 0;
    while (reader.hasNext()) {
      const tag = reader.uint32();
      if (tag < 8) {
        throw invalidMigration();
      }
      switch (tag) {
        case TAG_OTP_PARAMETERS: {
          const entry = reader.bytes();
          try {
            const account = readAccount(entry, decodeUtf8);
            if (account === undefined) {
              skipped++;
            } else {
              accounts.push(account);
            }
          } catch (_) {
            // One malformed entry must not discard valid accounts in the same batch.
            skipped++;
          }
          break;
        }
        case TAG_VERSION:
          version = reader.uint32();
          break;
        case TAG_BATCH_SIZE:
          pages = reader.uint32();
          break;
        case TAG_BATCH_INDEX:
          index = reader.uint32();
          break;
        default:
          reader.skip(tag & 7);
      }
    }
    if (version !== MIGRATION_VERSION || pages < 1 || index >= pages ||
      accounts.length + skipped === 0) {
      throw invalidMigration();
    }
    return { accounts, skipped, page: index + 1, pages };
  } finally {
    payload.fill(0);
  }
}

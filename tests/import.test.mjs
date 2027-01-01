import assert from 'node:assert/strict';
import { test } from 'node:test';

import * as otp from '../entry/src/main/ets/core/Otp.ets';
import { parseBackupAccounts } from '../entry/src/main/ets/core/Backup.ets';
import { parseGoogleMigration } from '../entry/src/main/ets/core/GoogleMigration.ets';

const decodeUtf8 = (bytes) => new TextDecoder('utf-8', { fatal: true }).decode(bytes);

const varint = (value) => {
  const bytes = [];
  let remaining = value;
  while (remaining >= 128) {
    bytes.push((remaining % 128) | 128);
    remaining = Math.floor(remaining / 128);
  }
  bytes.push(remaining);
  return bytes;
};

const lengthDelimited = (fieldNumber, payload) => [
  ...varint((fieldNumber << 3) | 2),
  ...varint(payload.length),
  ...payload
];
const textField = (fieldNumber, value) => lengthDelimited(fieldNumber, [...Buffer.from(value)]);
const numberField = (fieldNumber, value) => [...varint(fieldNumber << 3), ...varint(value)];

const makeOtpEntry = (options = {}) => Uint8Array.from([
  ...lengthDelimited(1, [...Buffer.from(options.secret ?? 'Hello!')]),
  ...(options.rawName === undefined ? textField(2, options.name ?? 'Account') :
    lengthDelimited(2, options.rawName)),
  ...textField(3, options.issuer ?? ''),
  ...numberField(4, options.algorithm ?? 1),
  ...numberField(5, options.digits ?? 1),
  ...numberField(6, options.type ?? 2)
]);

const makeMigrationPayload = (entries, metadata = {}) => {
  const bytes = [];
  for (const entry of entries) {
    bytes.push(...lengthDelimited(1, entry));
  }
  if (metadata.version !== undefined) {
    bytes.push(...numberField(2, metadata.version));
  }
  if (metadata.pages !== undefined) {
    bytes.push(...numberField(3, metadata.pages));
  }
  if (metadata.index !== undefined) {
    bytes.push(...numberField(4, metadata.index));
  }
  if (metadata.batchId !== undefined) {
    bytes.push(...numberField(5, metadata.batchId));
  }
  return Uint8Array.from(bytes);
};

const migrationUri = (payload) =>
  'otpauth-migration://offline?data=' + encodeURIComponent(Buffer.from(payload).toString('base64'));

test('Google migration decodes a TOTP account and batch metadata', () => {
  const payload = makeMigrationPayload(
    [makeOtpEntry({ name: 'Google:张三@example.com', issuer: 'Google' })],
    { version: 1, pages: 3, index: 1, batchId: 42 }
  );
  const result = parseGoogleMigration(migrationUri(payload), decodeUtf8);
  assert.deepEqual(result, {
    accounts: [{
      issuer: 'Google',
      name: '张三@example.com',
      secret: otp.encodeBase32(Uint8Array.from(Buffer.from('Hello!'))),
      algorithm: 'SHA1',
      digits: 6,
      period: 30
    }],
    skipped: 0,
    page: 2,
    pages: 3
  });
});

test('Google migration applies defaults, merges issuer prefixes and maps algorithms', () => {
  const payload = makeMigrationPayload([
    makeOtpEntry({ name: 'Alice', algorithm: 0, digits: 0 }),
    makeOtpEntry({ name: 'Issuer2:Bob', issuer: 'Issuer2', algorithm: 2, digits: 2 }),
    makeOtpEntry({ name: 'Issuer3:Carol', issuer: 'Other', algorithm: 3, digits: 1 })
  ], { version: 1 });
  const result = parseGoogleMigration(migrationUri(payload), decodeUtf8);
  assert.equal(result.accounts.length, 3);
  assert.deepEqual(result.accounts[0], {
    issuer: '',
    name: 'Alice',
    secret: otp.encodeBase32(Uint8Array.from(Buffer.from('Hello!'))),
    algorithm: 'SHA1',
    digits: 6,
    period: 30
  });
  assert.equal(result.accounts[1].issuer, 'Issuer2');
  assert.equal(result.accounts[1].name, 'Bob');
  assert.equal(result.accounts[1].algorithm, 'SHA256');
  assert.equal(result.accounts[1].digits, 8);
  assert.equal(result.accounts[2].issuer, 'Other');
  assert.equal(result.accounts[2].name, 'Issuer3:Carol');
  assert.equal(result.accounts[2].algorithm, 'SHA512');
  assert.equal(result.accounts[2].digits, 6);
  assert.equal(result.page, 1);
  assert.equal(result.pages, 1);
});

test('Google migration skips HOTP, unsupported parameters and malformed entries', () => {
  const payload = makeMigrationPayload([
    makeOtpEntry({ name: 'TOTP' }),
    makeOtpEntry({ name: 'HOTP', type: 1 }),
    makeOtpEntry({ name: 'MD5', algorithm: 4 }),
    makeOtpEntry({ name: 'Seven digits', digits: 3 }),
    makeOtpEntry({ rawName: [0xff] }),
    makeOtpEntry({ name: '' }),
    makeOtpEntry({ secret: '' })
  ], { version: 1 });
  const result = parseGoogleMigration(migrationUri(payload), decodeUtf8);
  assert.equal(result.accounts.length, 1);
  assert.equal(result.accounts[0].name, 'TOTP');
  assert.equal(result.skipped, 6);
});

test('Malformed Google migration data is rejected without partial results', () => {
  const validEntry = makeOtpEntry();
  for (const uri of [
    'https://example.com/?data=AAAA',
    'otpauth-migration://offline',
    'otpauth-migration://offline?data=',
    'otpauth-migration://offline?data=invalid!',
    'otpauth-migration://offline?data=A',
    'otpauth-migration://offline?data=AA=',
    'otpauth-migration://offline?data=AB==',
    'otpauth-migration://offline?data=AAAA&data=BBBB',
    migrationUri(Uint8Array.from([10, 10, 42])),
    migrationUri(makeMigrationPayload([validEntry])),
    migrationUri(makeMigrationPayload([validEntry], { version: 2 })),
    migrationUri(makeMigrationPayload([validEntry], { version: 1, pages: 2, index: 2 })),
    migrationUri(makeMigrationPayload([], { version: 1 }))
  ]) {
    assert.throws(() => parseGoogleMigration(uri, decodeUtf8), { name: 'OtpInputError' });
  }
});

test('Backup restores normalized TOTP accounts', () => {
  const accounts = [
    otp.parseOtpAuthUri('otpauth://totp/Alice?secret=JBSWY3DPEE&algorithm=SHA512&digits=8&period=45'),
    otp.createManualTotpAccount(' 示例服务 ', ' 张三+工作@example.com ', 'JBSWY3DPEE')
  ];
  assert.deepEqual(parseBackupAccounts(JSON.stringify(accounts)), accounts);
});

test('Backup rejects malformed or partially invalid data as a whole', () => {
  const valid = otp.createManualTotpAccount('Example', 'Alice', 'JBSWY3DPEE');
  for (const input of [
    '[', '{}', 'null', '[]', JSON.stringify([null]),
    JSON.stringify([valid, { ...valid, period: 0 }]),
    JSON.stringify([valid, { ...valid, secret: null }]),
    JSON.stringify([valid, { ...valid, name: 'A\u202E' }])
  ]) {
    assert.throws(() => parseBackupAccounts(input), { name: 'OtpInputError' });
  }
});

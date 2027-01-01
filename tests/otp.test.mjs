import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { test } from 'node:test';

import * as otp from '../entry/src/main/ets/core/Otp.ets';

const signMac = async (algorithm, secret, message) =>
  createHmac(algorithm, secret).update(message).digest();

const rfcSecret = '1234567890123456789012345678901234567890123456789012345678901234';
const rfcVectors = [
  [59, ['94287082', '46119246', '90693936']],
  [1111111109, ['07081804', '68084774', '25091201']],
  [1111111111, ['14050471', '67062674', '99943326']],
  [1234567890, ['89005924', '91819424', '93441116']],
  [2000000000, ['69279037', '90698825', '38618901']],
  [20000000000, ['65353130', '77737706', '47863826']]
];
const algorithms = ['SHA1', 'SHA256', 'SHA512'];
const keyLengths = [20, 32, 64];

test('TOTP matches all RFC 6238 SHA-1, SHA-256 and SHA-512 vectors', async () => {
  for (const [time, expected] of rfcVectors) {
    for (let index = 0; index < algorithms.length; index++) {
      const secret = rfcSecret.slice(0, keyLengths[index]);
      const account = otp.normalizeTotpAccount({
        issuer: '',
        name: 'RFC 6238',
        secret: otp.encodeBase32(Uint8Array.from(Buffer.from(secret))),
        algorithm: algorithms[index],
        digits: 8,
        period: 30
      });
      assert.equal(await otp.generateTotp(account, time * 1000, signMac), expected[index]);
    }
  }
});

test('Manual accounts default to SHA-1, six digits and 30 seconds', async () => {
  const account = otp.createManualTotpAccount(
    ' Microsoft ',
    ' Alex ',
    'gezd gnbv gy3t qojq gezd gnbv gy3t qojq'
  );
  assert.equal(account.issuer, 'Microsoft');
  assert.equal(account.name, 'Alex');
  assert.equal(account.algorithm, otp.TotpAlgorithm.SHA1);
  assert.equal(account.digits, 6);
  assert.equal(account.period, 30);
  assert.equal(account.secret, 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
  assert.equal(await otp.generateTotp(account, 59000, signMac), '287082');
});

test('Base32 encodes binary keys and accepts lowercase, padding and whitespace', () => {
  const bytes = Uint8Array.from([0, 255, 128, 1]);
  assert.equal(otp.encodeBase32(bytes), 'AD7YAAI');
  assert.deepEqual(otp.decodeBase32('  ad7y aai= '), bytes);
  assert.deepEqual(Array.from(otp.decodeBase32('mzxw6===')), [102, 111, 111]);
  assert.equal(otp.decodeBase32('mzxw6').length, 3);
});

test('Base32 rejects malformed keys, bad padding and non-canonical lengths', () => {
  for (const input of ['', ' ', 'A', 'AAA', 'MZ', 'MY=', 'MZXW6=', 'MZXW6====', '1234', 'ſA']) {
    assert.throws(() => otp.decodeBase32(input), { name: 'OtpInputError' });
  }
});

test('otpauth links apply defaults, trim labels and keep literal plus signs', () => {
  const account = otp.parseOtpAuthUri(
    'otpauth://totp/Google%3Afirst+tag%40example.com?secret=jbswy3dpehpk3pxp&issuer=Google'
  );
  assert.deepEqual(account, {
    issuer: 'Google',
    name: 'first+tag@example.com',
    secret: 'JBSWY3DPEHPK3PXP',
    algorithm: 'SHA1',
    digits: 6,
    period: 30
  });
  assert.equal(otp.parseOtpAuthUri('otpauth://totp/A%2BB?secret=JBSWY3DP&issuer=A%2BB').issuer, 'A+B');
  assert.equal(otp.parseOtpAuthUri('otpauth://totp/Example:Alice%3AWork?secret=JBSWY3DP').name, 'Alice:Work');
  assert.equal(
    otp.parseOtpAuthUri('otpauth://totp/Example?secret=JBSWY3DP&image=https%3A%2F%2Fexample.com%2Ficon.png').name,
    'Example'
  );
});

test('Period, digits and algorithm are honored across time-step boundaries', async () => {
  const account = otp.parseOtpAuthUri(
    'otpauth://totp/Alice?secret=JBSWY3DPEHPK3PXP&algorithm=sha256&digits=8&period=45'
  );
  assert.equal(account.algorithm, 'SHA256');
  assert.equal(account.digits, 8);
  assert.equal(account.period, 45);
  assert.equal(otp.totpTimeStep(44999, account.period), 0);
  assert.equal(otp.totpTimeStep(45000, account.period), 1);
  assert.equal(otp.secondsUntilNextStep(44999, account.period), 1);
  assert.equal(otp.secondsUntilNextStep(45000, account.period), 45);
  assert.notEqual(
    await otp.generateTotp(account, 44999, signMac),
    await otp.generateTotp(account, 45000, signMac)
  );
});

test('Enrollment links with malformed or unsupported data are rejected', () => {
  for (const uri of [
    'https://example.com/?secret=JBSWY3DP',
    'phonefactor://activate_account',
    'otpauth://hotp/Account?secret=JBSWY3DP&counter=0',
    'otpauth://totp/Account',
    'otpauth://totp/X?secret=JBSWY3DP#frag',
    'otpauth://totp/X?secret=JBSWY3DP&secret=JBSWY3DP',
    'otpauth://totp/X?secret=MZ',
    'otpauth://totp/X?secret=JBSWY3DP=',
    'otpauth://totp/X?secret=JBSWY3DP&algorithm=MD5',
    'otpauth://totp/X?secret=JBSWY3DP&digits=7',
    'otpauth://totp/X?secret=JBSWY3DP&period=0',
    'otpauth://totp/X?secret=JBSWY3DP&period=3e1',
    'otpauth://totp/Google:Alice?secret=JBSWY3DP&issuer=Other',
    'otpauth://totp/%FF?secret=JBSWY3DP',
    `otpauth://totp/${'A'.repeat(4097)}?secret=JBSWY3DP`
  ]) {
    assert.throws(() => otp.parseOtpAuthUri(uri), { name: 'OtpInputError' });
  }
});

test('Account validation rejects invalid labels and TOTP parameters', () => {
  const valid = otp.createManualTotpAccount('Example', 'Alice', 'JBSWY3DPEHPK3PXP');
  for (const account of [
    { ...valid, name: '' },
    { ...valid, name: 'x'.repeat(81) },
    { ...valid, issuer: 'x'.repeat(61) },
    { ...valid, name: 'Ali\u202Ece' },
    { ...valid, algorithm: 'MD5' },
    { ...valid, digits: 7 },
    { ...valid, period: 0 },
    { ...valid, period: 3601 },
    { ...valid, secret: 'MZ' }
  ]) {
    assert.throws(() => otp.normalizeTotpAccount(account), { name: 'OtpInputError' });
  }
});

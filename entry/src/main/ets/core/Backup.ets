import { normalizeTotpAccount, OtpInputError } from './Otp';
import type { TotpAccount } from './Otp';

export function parseBackupAccounts(json: string): TotpAccount[] {
  try {
    const accounts = JSON.parse(json) as TotpAccount[];
    if (!Array.isArray(accounts) || accounts.length === 0) {
      throw new OtpInputError('备份中的令牌数据无效。');
    }
    return accounts.map((account: TotpAccount) => normalizeTotpAccount(account));
  } catch (error) {
    if (error instanceof OtpInputError) {
      throw error;
    }
    throw new OtpInputError('备份中的令牌数据无效。');
  }
}

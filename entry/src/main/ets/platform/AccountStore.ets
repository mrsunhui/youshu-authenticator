import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { normalizeTotpAccount } from '../core/Otp';
import type { TotpAccount } from '../core/Otp';
import { decodeUtf8 } from './DeviceOtp';

export interface StoredAccount {
  id: string;
  account: TotpAccount;
}

const ASSET_ERROR_NOT_FOUND = 24000002;
const PAGE_SIZE = 32;
const encoder = util.TextEncoder.create('utf-8');
const STORE_LABEL = encoder.encodeInto('youshu.authenticator.totp.v1');

function aliasAttributes(id: string): asset.AssetMap {
  const attributes: asset.AssetMap = new Map();
  attributes.set(asset.Tag.ALIAS, encoder.encodeInto(id));
  return attributes;
}

async function queryAssets(query: asset.AssetMap): Promise<asset.AssetMap[]> {
  try {
    return await asset.query(query);
  } catch (error) {
    if ((error as BusinessError).code === ASSET_ERROR_NOT_FOUND) {
      return [];
    }
    throw error as Error;
  }
}

function readStoredAccount(attributes: asset.AssetMap): StoredAccount {
  const alias = attributes.get(asset.Tag.ALIAS);
  const secret = attributes.get(asset.Tag.SECRET);
  if (!(alias instanceof Uint8Array) || !(secret instanceof Uint8Array)) {
    throw new Error('关键资产缺少令牌信息。');
  }
  try {
    const stored = JSON.parse(decodeUtf8(secret)) as TotpAccount;
    return { id: decodeUtf8(alias), account: normalizeTotpAccount(stored) };
  } finally {
    secret.fill(0);
  }
}

export async function loadAccounts(): Promise<StoredAccount[]> {
  const accounts: StoredAccount[] = [];
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.DATA_LABEL_NORMAL_1, STORE_LABEL);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
  query.set(asset.Tag.RETURN_LIMIT, PAGE_SIZE);
  for (let offset = 0;; offset += PAGE_SIZE) {
    if (offset > 0) {
      query.set(asset.Tag.RETURN_OFFSET, offset);
    }
    const page = await queryAssets(query);
    for (const attributes of page) {
      const alias = attributes.get(asset.Tag.ALIAS);
      if (!(alias instanceof Uint8Array)) {
        throw new Error('关键资产缺少令牌标识。');
      }
      // Asset Store only returns decrypted secret data when querying a single alias.
      const lookup: asset.AssetMap = new Map();
      lookup.set(asset.Tag.ALIAS, alias);
      lookup.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const matches = await queryAssets(lookup);
      if (matches.length > 0) {
        accounts.push(readStoredAccount(matches[0]));
      }
    }
    if (page.length < PAGE_SIZE) {
      return accounts;
    }
  }
}

export async function addAccount(account: TotpAccount): Promise<StoredAccount> {
  const normalized = normalizeTotpAccount(account);
  const encoded = encoder.encodeInto(JSON.stringify(normalized));
  try {
    const id = util.generateRandomUUID();
    const attributes = aliasAttributes(id);
    attributes.set(asset.Tag.SECRET, encoded);
    attributes.set(asset.Tag.DATA_LABEL_NORMAL_1, STORE_LABEL);
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    await asset.add(attributes);
    return { id, account: normalized };
  } finally {
    encoded.fill(0);
  }
}

export async function removeAccount(id: string): Promise<void> {
  try {
    await asset.remove(aliasAttributes(id));
  } catch (error) {
    if ((error as BusinessError).code !== ASSET_ERROR_NOT_FOUND) {
      throw error as Error;
    }
  }
}

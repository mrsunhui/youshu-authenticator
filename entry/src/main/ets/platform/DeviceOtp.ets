import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { BusinessError, deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { canAutoClearClipboard, isClipboardClearDue, shouldClearClipboard } from '../core/ClipboardPolicy';
import { TotpAlgorithm } from '../core/Otp';

export const CLIPBOARD_CLEAR_SECONDS = 60;
const CLIPBOARD_CLEAR_DELAY_MS = CLIPBOARD_CLEAR_SECONDS * 1000;

interface ClipboardGuard {
  baseline: number;
  expiresAt: number;
  timerId: number;
}

let clipboardGuard: ClipboardGuard | undefined = undefined;

export function decodeUtf8(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes);
}

export async function signHmac(algorithm: TotpAlgorithm, key: Uint8Array, message: Uint8Array): Promise<Uint8Array> {
  if (!canIUse('SystemCapability.Security.CryptoFramework.Mac') ||
    !canIUse('SystemCapability.Security.CryptoFramework.Key.SymKey')) {
    throw new Error('设备缺少验证码计算所需的系统能力。');
  }
  const signer = cryptoFramework.createMac(algorithm);
  const keyGenerator = cryptoFramework.createSymKeyGenerator('HMAC');
  const signingKey = await keyGenerator.convertKey({ data: key });
  await signer.init(signingKey);
  await signer.update({ data: message });
  return (await signer.doFinal()).data;
}

function clearClipboardGuard(): void {
  if (clipboardGuard === undefined) {
    return;
  }
  clearTimeout(clipboardGuard.timerId);
  clipboardGuard = undefined;
}

async function clearClipboardIfUnchanged(): Promise<void> {
  const guard = clipboardGuard;
  if (guard === undefined) {
    return;
  }
  try {
    const systemPasteboard = pasteboard.getSystemPasteboard();
    if (!shouldClearClipboard(systemPasteboard.getChangeCount(), guard.baseline)) {
      return;
    }
    await systemPasteboard.clearData();
  } catch (error) {
    // The clipboard may be busy or inaccessible; never overwrite a copy we cannot verify.
    const failure = error as BusinessError;
    hilog.warn(0x0000, 'YoushuAuth', 'Clipboard auto-clear failed: code=%{public}d, message=%{public}s',
      failure.code, failure.message);
  } finally {
    if (clipboardGuard === guard) {
      clearClipboardGuard();
    }
  }
}

export async function copyToClipboard(code: string): Promise<boolean> {
  const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
  const property = data.getProperty();
  property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
  data.setProperty(property);
  const systemPasteboard = pasteboard.getSystemPasteboard();
  await systemPasteboard.setData(data);
  clearClipboardGuard();
  if (!canAutoClearClipboard(deviceInfo.sdkApiVersion)) {
    return false;
  }
  let baseline: number;
  try {
    baseline = systemPasteboard.getChangeCount();
  } catch (error) {
    const failure = error as BusinessError;
    hilog.warn(0x0000, 'YoushuAuth',
      'Clipboard change count unavailable; auto-clear disabled: code=%{public}d, message=%{public}s',
      failure.code, failure.message);
    return false;
  }
  const guard: ClipboardGuard = {
    baseline,
    expiresAt: Date.now() + CLIPBOARD_CLEAR_DELAY_MS,
    timerId: -1
  };
  clipboardGuard = guard;
  guard.timerId = setTimeout(() => {
    clearClipboardIfUnchanged();
  }, CLIPBOARD_CLEAR_DELAY_MS);
  return true;
}

export async function settleClipboardClear(): Promise<void> {
  if (clipboardGuard === undefined || !isClipboardClearDue(clipboardGuard.expiresAt, Date.now())) {
    return;
  }
  await clearClipboardIfUnchanged();
}

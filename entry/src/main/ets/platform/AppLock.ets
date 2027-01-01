import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { userAuth } from '@kit.UserAuthenticationKit';
import { shouldUseStrongAuth } from '../core/AuthPolicy';

export const DEFAULT_AUTO_LOCK_SECONDS = 30;
const ALLOWED_AUTO_LOCK_SECONDS: number[] = [0, 30, 60, 300];
const PREFERENCES_NAME = 'youshu_security';
const APP_LOCK_KEY = 'app_lock_enabled';
const AUTO_LOCK_KEY = 'auto_lock_seconds';
const ONBOARDING_KEY = 'onboarding_completed';
const STANDARD_AUTH_TRUST_LEVEL = userAuth.AuthTrustLevel.ATL2;
const STRONG_AUTH_TRUST_LEVEL = userAuth.AuthTrustLevel.ATL3;
const CHALLENGE_BYTES = 16;

export interface AppLockSettings {
  enabled: boolean;
  timeoutSeconds: number;
}

export interface DeviceAuthResult {
  success: boolean;
  message: string;
}

function normalizeAutoLockSeconds(value: number): number {
  return ALLOWED_AUTO_LOCK_SECONDS.includes(value) ? value : DEFAULT_AUTO_LOCK_SECONDS;
}

export async function loadAppLockSettings(context: common.Context): Promise<AppLockSettings> {
  const store = await preferences.getPreferences(context, PREFERENCES_NAME);
  const enabled = await store.get(APP_LOCK_KEY, true) as boolean;
  const storedTimeout = await store.get(AUTO_LOCK_KEY, DEFAULT_AUTO_LOCK_SECONDS) as number;
  return {
    enabled,
    timeoutSeconds: normalizeAutoLockSeconds(storedTimeout)
  };
}

export async function persistAppLockSettings(context: common.Context, settings: AppLockSettings): Promise<void> {
  const store = await preferences.getPreferences(context, PREFERENCES_NAME);
  await store.put(APP_LOCK_KEY, settings.enabled);
  await store.put(AUTO_LOCK_KEY, normalizeAutoLockSeconds(settings.timeoutSeconds));
  await store.flush();
}

export async function loadOnboardingCompleted(context: common.Context): Promise<boolean> {
  const store = await preferences.getPreferences(context, PREFERENCES_NAME);
  return await store.get(ONBOARDING_KEY, false) as boolean;
}

export async function markOnboardingCompleted(context: common.Context): Promise<void> {
  const store = await preferences.getPreferences(context, PREFERENCES_NAME);
  await store.put(ONBOARDING_KEY, true);
  await store.flush();
}

function isAuthTypeAvailable(type: userAuth.UserAuthType, level: userAuth.AuthTrustLevel): boolean {
  try {
    userAuth.getAvailableStatus(type, level);
    return true;
  } catch (error) {
    const failure = error as BusinessError;
    hilog.debug(0x0000, 'YoushuAuth',
      'Authentication capability unavailable: type=%{public}d level=%{public}d code=%{public}d message=%{public}s',
      type, level, failure.code, failure.message);
    return false;
  }
}

function availableAuthTypes(level: userAuth.AuthTrustLevel): userAuth.UserAuthType[] {
  const candidates: userAuth.UserAuthType[] = [
    userAuth.UserAuthType.FINGERPRINT,
    userAuth.UserAuthType.FACE,
    userAuth.UserAuthType.PIN
  ];
  const available: userAuth.UserAuthType[] = [];
  for (const candidate of candidates) {
    if (isAuthTypeAvailable(candidate, level)) {
      available.push(candidate);
    }
  }
  return available;
}

function authResultMessage(code: number): string {
  switch (code) {
    case userAuth.UserAuthResultCode.CANCELED:
    case userAuth.UserAuthResultCode.CANCELED_FROM_WIDGET:
      return '已取消身份验证。';
    case userAuth.UserAuthResultCode.TIMEOUT:
      return '身份验证超时，请重试。';
    case userAuth.UserAuthResultCode.LOCKED:
      return '验证尝试次数过多，请稍后再试。';
    case userAuth.UserAuthResultCode.NOT_ENROLLED:
      return '请先在系统设置中设置锁屏密码，或录入指纹、面容。';
    case userAuth.UserAuthResultCode.PIN_EXPIRED:
      return '锁屏密码已过期，请先在系统设置中更新。';
    case userAuth.UserAuthResultCode.BUSY:
      return '系统身份验证暂时不可用，请稍后重试。';
    case userAuth.UserAuthResultCode.TYPE_NOT_SUPPORT:
    case userAuth.UserAuthResultCode.TRUST_LEVEL_NOT_SUPPORT:
      return '当前设备不支持所需的身份验证方式。';
    case userAuth.UserAuthResultCode.FAIL:
      return '身份验证未通过，请重试。';
    default:
      return '暂时无法完成身份验证，请重试。';
  }
}

function startError(error: BusinessError): DeviceAuthResult {
  const code = error.code;
  if (code === 201) {
    return { success: false, message: '应用缺少使用系统身份验证的权限。' };
  }
  return { success: false, message: authResultMessage(code) };
}

export async function authenticateDevice(title: string): Promise<DeviceAuthResult> {
  if (!canIUse('SystemCapability.UserIAM.UserAuth.Core')) {
    return { success: false, message: '当前设备不支持系统身份验证。' };
  }
  const standardAuthTypes = availableAuthTypes(STANDARD_AUTH_TRUST_LEVEL);
  if (standardAuthTypes.length === 0) {
    return { success: false, message: '请先在系统设置中设置锁屏密码，或录入指纹、面容。' };
  }
  const strongAuthTypes = availableAuthTypes(STRONG_AUTH_TRUST_LEVEL)
    .filter((type: userAuth.UserAuthType): boolean => standardAuthTypes.includes(type));
  const useStrongAuth = shouldUseStrongAuth(standardAuthTypes, strongAuthTypes);
  const authTypes = useStrongAuth ? strongAuthTypes : standardAuthTypes;
  const authTrustLevel = useStrongAuth ? STRONG_AUTH_TRUST_LEVEL : STANDARD_AUTH_TRUST_LEVEL;

  let challenge: Uint8Array;
  try {
    challenge = (await cryptoFramework.createRandom().generateRandom(CHALLENGE_BYTES)).data;
  } catch (error) {
    const failure = error as BusinessError;
    hilog.error(0x0000, 'YoushuAuth',
      'Authentication challenge generation failed: code=%{public}d, message=%{public}s',
      failure.code, failure.message);
    return { success: false, message: '暂时无法发起身份验证，请重试。' };
  }

  try {
    const authParam: userAuth.AuthParam = {
      challenge,
      authType: authTypes,
      authTrustLevel
    };
    const widgetParam: userAuth.WidgetParam = {
      title
    };
    const instance = userAuth.getUserAuthInstance(authParam, widgetParam);
    return await new Promise<DeviceAuthResult>((resolve) => {
      let settled = false;
      instance.on('result', {
        onResult(result: userAuth.UserAuthResult): void {
          if (settled) {
            return;
          }
          settled = true;
          if (result.result === userAuth.UserAuthResultCode.SUCCESS) {
            resolve({ success: true, message: '' });
          } else {
            resolve({ success: false, message: authResultMessage(result.result) });
          }
        }
      });
      try {
        instance.start();
      } catch (error) {
        const failure = error as BusinessError;
        hilog.warn(0x0000, 'YoushuAuth',
          'Authentication prompt failed to start: code=%{public}d, message=%{public}s',
          failure.code, failure.message);
        if (!settled) {
          settled = true;
          resolve(startError(failure));
        }
      }
    });
  } catch (error) {
    const failure = error as BusinessError;
    hilog.warn(0x0000, 'YoushuAuth',
      'Authentication failed before prompt start: code=%{public}d, message=%{public}s',
      failure.code, failure.message);
    return startError(failure);
  }
}

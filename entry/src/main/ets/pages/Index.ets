import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { privacyManager } from '@kit.AppGalleryKit';
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { parseGoogleMigration } from '../core/GoogleMigration';
import {
  createManualTotpAccount, generateTotp, OtpInputError, parseOtpAuthUri, secondsUntilNextStep, totpTimeStep
} from '../core/Otp';
import type { TotpAccount } from '../core/Otp';
import { addAccount, loadAccounts, removeAccount } from '../platform/AccountStore';
import type { StoredAccount } from '../platform/AccountStore';
import {
  authenticateDevice, DEFAULT_AUTO_LOCK_SECONDS, loadAppLockSettings, loadOnboardingCompleted,
  markOnboardingCompleted, persistAppLockSettings
} from '../platform/AppLock';
import type { DeviceAuthResult } from '../platform/AppLock';
import { APPEARANCE_STORAGE_KEY, persistColorMode } from '../platform/AppTheme';
import { CLIPBOARD_CLEAR_SECONDS, copyToClipboard, decodeUtf8, settleClipboardClear, signHmac } from '../platform/DeviceOtp';
import {
  decryptBackup, loadLastBackupAt, persistLastBackupAt, saveBackup, selectBackup
} from '../platform/LocalBackup';

const SCAN_CANCELLED_CODE = 1000500002;
const PRIVACY_NOT_CONFIGURED_CODE = 1006700003;

enum PageName {
  Home,
  Library,
  TokenDetail,
  AddMethod,
  Settings,
  GoogleImport,
  BackupImport,
  BackupExport,
  Manual,
  Review
}

interface CodeRow {
  id: string;
  issuer: string;
  name: string;
  period: number;
  algorithm: string;
  digits: number;
  step: number;
  code: string;
}

interface AutoLockOption {
  label: string;
  seconds: number;
}

const AUTO_LOCK_OPTIONS: AutoLockOption[] = [
  { label: '立即', seconds: 0 },
  { label: '30 秒', seconds: 30 },
  { label: '1 分钟', seconds: 60 },
  { label: '5 分钟', seconds: 300 }
];

function failureMessage(error: Error): string {
  const failure = error as BusinessError;
  const message = failure.message ?? 'unknown error';
  return failure.code === undefined ? message : `code=${failure.code}, message=${message}`;
}

@Extend(Button)
function buttonShape(background: Resource, foreground: Resource, height: number) {
  .type(ButtonType.Normal)
  .borderRadius(10)
  .height(height)
  .backgroundColor(background)
  .fontColor(foreground)
  .fontSize(14)
  .fontWeight(FontWeight.Medium)
  .padding({ left: 14, right: 14 })
  .responseRegion({
    x: 0, y: -(Math.max(48, height) - height) / 2, width: '100%', height: Math.max(48, height)
  })
}

@Extend(TextInput)
function inputShape() {
  .width('100%')
  .height(44)
  .backgroundColor($r('app.color.page_background'))
  .fontColor($r('app.color.ink'))
  .placeholderColor($r('app.color.muted'))
  .border({ width: 1, color: $r('app.color.border') })
  .borderRadius(10)
  .enableAutoFill(false)
  .responseRegion({ x: 0, y: -2, width: '100%', height: 48 })
}

@Styles
function cardShape() {
  .width('100%')
  .padding(14)
  .backgroundColor($r('app.color.surface'))
  .border({ width: 1, color: $r('app.color.border') })
  .borderRadius(16)
}

@Entry
@Component
struct Index {
  @StorageProp(APPEARANCE_STORAGE_KEY) private appearance: ConfigurationConstant.ColorMode =
    ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  @State private screen: PageName = PageName.Home;
  @State private activeId: string = '';
  @State private rows: CodeRow[] = [];
  @State private now: number = Date.now();
  @State private isLoaded: boolean = false;
  @State private isBusy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private searchText: string = '';
  @State private issuerInput: string = '';
  @State private nameInput: string = '';
  @State private secretInput: string = '';
  @State private backupPassword: string = '';
  @State private backupConfirmation: string = '';
  @State private hasBackupFile: boolean = false;
  @State private reviewLabels: string[] = [];
  @State private reviewSkipped: number = 0;
  @State private reviewNote: string = '';
  @State private privacyWithdrawn: boolean = false;
  @State private isSecurityReady: boolean = false;
  @State private appLockEnabled: boolean = true;
  @State private appLockSwitchOn: boolean = true;
  @State private autoLockSeconds: number = DEFAULT_AUTO_LOCK_SECONDS;
  @State private isLocked: boolean = true;
  @State private isAuthenticating: boolean = false;
  @State private lockMessage: string = '';
  @State private isOnboardingComplete: boolean = false;
  @State private lastBackupAt: number = 0;

  private accountRecords: StoredAccount[] = [];
  private pendingAccounts: TotpAccount[] = [];
  private backupBytes: Uint8Array | undefined = undefined;
  private returnScreen: PageName = PageName.Home;
  private addMethodOrigin: PageName = PageName.Home;
  private manageId: string = '';
  private pendingScrollId: string = '';
  private pageScroller: Scroller = new Scroller();
  private rowCache: Map<string, CodeRow> = new Map();
  private timerId: number = -1;
  private isPageVisible: boolean = false;
  private isRefreshing: boolean = false;
  private revision: number = 0;
  private securityLoading: boolean = false;
  private lastHiddenAt: number = 0;
  private systemPickerActive: boolean = false;
  private screenLockSubscriber: commonEventManager.CommonEventSubscriber | undefined = undefined;

  aboutToAppear(): void {
    this.subscribeScreenLock();
  }

  private subscribeScreenLock(): void {
    if (this.screenLockSubscriber !== undefined) {
      return;
    }
    let subscriber: commonEventManager.CommonEventSubscriber;
    try {
      subscriber = commonEventManager.createSubscriberSync({
        events: [commonEventManager.Support.COMMON_EVENT_SCREEN_LOCKED]
      });
      this.screenLockSubscriber = subscriber;
      commonEventManager.subscribe(subscriber, (error: BusinessError) => {
        if (error) {
          hilog.error(0x0000, 'YoushuAuth', 'Screen-lock listener failed: %{public}s',
            failureMessage(error as Error));
          this.unsubscribeScreenLock();
          return;
        }
        if (!this.appLockEnabled || !this.isSecurityReady || !this.isOnboardingComplete) {
          return;
        }
        this.lockNow();
      });
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Screen-lock subscription failed: %{public}s',
        failureMessage(error as Error));
      this.unsubscribeScreenLock();
    }
  }

  private unsubscribeScreenLock(): void {
    const subscriber = this.screenLockSubscriber;
    this.screenLockSubscriber = undefined;
    if (subscriber === undefined) {
      return;
    }
    try {
      commonEventManager.unsubscribe(subscriber);
    } catch (error) {
      // The subscription may already have been released by a failed subscribe callback.
      hilog.warn(0x0000, 'YoushuAuth', 'Screen-lock unsubscribe failed: %{public}s',
        failureMessage(error as Error));
    }
  }

  onPageShow(): void {
    this.isPageVisible = true;
    settleClipboardClear();
    if (this.privacyWithdrawn) {
      return;
    }
    if (!this.isSecurityReady) {
      this.restoreSecuritySettings();
      return;
    }
    this.handleForeground();
  }

  onPageHide(): void {
    this.isPageVisible = false;
    // The in-app scanner and file pickers are part of the current task, so their time does not count toward auto-lock.
    if (this.appLockEnabled && !this.systemPickerActive) {
      this.lastHiddenAt = Date.now();
    }
    this.stopUpdates();
  }

  aboutToDisappear(): void {
    this.unsubscribeScreenLock();
    this.onPageHide();
  }

  onBackPress(): boolean {
    if (this.privacyWithdrawn || this.screen === PageName.Home) {
      return false;
    }
    if (!this.isBusy) {
      this.goBack();
    }
    return true;
  }

  private abilityContext(): common.UIAbilityContext | undefined {
    return this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
  }

  private async restoreSecuritySettings(): Promise<void> {
    if (this.securityLoading) {
      return;
    }
    this.securityLoading = true;
    try {
      const context = this.abilityContext();
      if (context) {
        const settings = await loadAppLockSettings(context);
        this.isOnboardingComplete = await loadOnboardingCompleted(context);
        this.appLockEnabled = settings.enabled;
        this.appLockSwitchOn = settings.enabled;
        this.autoLockSeconds = settings.timeoutSeconds;
        try {
          this.lastBackupAt = await loadLastBackupAt(context);
        } catch (error) {
          hilog.warn(0x0000, 'YoushuAuth', 'Failed to load last backup time: %{public}s',
            failureMessage(error as Error));
          this.lastBackupAt = 0;
        }
      } else {
        this.isOnboardingComplete = true;
      }
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to load security settings: %{public}s',
        failureMessage(error as Error));
      this.isOnboardingComplete = true;
      this.appLockEnabled = true;
      this.appLockSwitchOn = true;
      this.autoLockSeconds = DEFAULT_AUTO_LOCK_SECONDS;
    } finally {
      this.securityLoading = false;
      this.isSecurityReady = true;
    }
    if (this.isPageVisible) {
      this.handleForeground();
    }
  }

  private async finishOnboarding(): Promise<void> {
    if (this.isBusy || !this.isSecurityReady || this.isOnboardingComplete) {
      return;
    }
    const context = this.abilityContext();
    if (!context) {
      this.lockMessage = '暂时无法保存首次使用设置，请重试。';
      return;
    }
    this.isBusy = true;
    this.lockMessage = '';
    try {
      await markOnboardingCompleted(context);
      this.isOnboardingComplete = true;
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to save onboarding completion: %{public}s',
        failureMessage(error as Error));
      this.lockMessage = '暂时无法保存首次使用设置，请重试。';
    } finally {
      this.isBusy = false;
    }
    if (this.isOnboardingComplete && this.isPageVisible) {
      this.handleForeground();
    }
  }

  private handleForeground(): void {
    if (this.privacyWithdrawn || !this.isPageVisible || !this.isSecurityReady || !this.isOnboardingComplete) {
      return;
    }
    if (this.systemPickerActive) {
      this.lastHiddenAt = 0;
    }
    if (!this.appLockEnabled) {
      this.isLocked = false;
      this.lastHiddenAt = 0;
      this.startUpdates();
      return;
    }
    if (this.isLocked) {
      this.requestUnlock();
      return;
    }
    if (this.lastHiddenAt > 0) {
      const elapsed = Date.now() - this.lastHiddenAt;
      this.lastHiddenAt = 0;
      if (elapsed >= this.autoLockSeconds * 1000) {
        this.lockNow();
        this.requestUnlock();
        return;
      }
    }
    this.startUpdates();
  }

  private async requestUnlock(): Promise<void> {
    if (this.privacyWithdrawn || this.isAuthenticating || !this.isPageVisible ||
      !this.appLockEnabled || !this.isLocked) {
      return;
    }
    this.isAuthenticating = true;
    this.lockMessage = '';
    try {
      const result: DeviceAuthResult = await authenticateDevice('验证身份以查看令牌');
      if (!result.success) {
        this.lockMessage = result.message;
        return;
      }
      if (!this.appLockEnabled) {
        return;
      }
      this.isLocked = false;
      this.lastHiddenAt = this.isPageVisible ? 0 : Date.now();
      this.startUpdates();
    } catch (error) {
      hilog.warn(0x0000, 'YoushuAuth', 'Unlock authentication failed: %{public}s',
        failureMessage(error as Error));
      this.lockMessage = '暂时无法完成身份验证，请重试。';
    } finally {
      this.isAuthenticating = false;
    }
  }

  private lockNow(): void {
    if (!this.appLockEnabled) {
      return;
    }
    this.isLocked = true;
    this.lockMessage = '';
    this.accountRecords = [];
    this.pendingAccounts = [];
    this.backupBytes = undefined;
    this.isLoaded = false;
    this.screen = PageName.Home;
    this.activeId = '';
    this.searchText = '';
    this.issuerInput = '';
    this.nameInput = '';
    this.hasBackupFile = false;
    this.reviewLabels = [];
    this.reviewSkipped = 0;
    this.reviewNote = '';
    this.manageId = '';
    this.returnScreen = PageName.Home;
    this.addMethodOrigin = PageName.Home;
    this.error = '';
    this.notice = '';
    this.stopUpdates();
  }

  private showToast(message: string): void {
    if (message.length === 0) {
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message, duration: 1800 });
  }

  private async changeAppLock(enabled: boolean): Promise<void> {
    if (!this.isSecurityReady || this.isBusy || this.isAuthenticating) {
      return;
    }
    if (enabled === this.appLockEnabled) {
      this.appLockSwitchOn = this.appLockEnabled;
      return;
    }
    const previous = this.appLockEnabled;
    this.error = '';
    this.notice = '';
    this.appLockSwitchOn = enabled;
    this.isAuthenticating = true;
    try {
      const result: DeviceAuthResult = await authenticateDevice(
        enabled ? '验证身份以开启应用锁' : '验证身份以关闭应用锁');
      if (!result.success) {
        this.appLockSwitchOn = previous;
        this.showToast(result.message);
        return;
      }
    } catch (error) {
      hilog.warn(0x0000, 'YoushuAuth', 'App-lock authentication failed: %{public}s',
        failureMessage(error as Error));
      this.appLockSwitchOn = previous;
      this.showToast('暂时无法完成身份验证，请重试。');
      return;
    } finally {
      this.isAuthenticating = false;
    }
    const context = this.abilityContext();
    if (!context) {
      this.appLockSwitchOn = previous;
      this.error = '暂时无法保存应用锁设置，请重试。';
      return;
    }
    this.isBusy = true;
    try {
      await persistAppLockSettings(context, { enabled, timeoutSeconds: this.autoLockSeconds });
      this.appLockEnabled = enabled;
      this.appLockSwitchOn = enabled;
      if (!enabled) {
        const wasLocked = this.isLocked;
        this.isLocked = false;
        this.lastHiddenAt = 0;
        if (wasLocked && this.isPageVisible) {
          this.startUpdates();
        }
      }
      this.showToast(enabled ? '应用锁已开启' : '应用锁已关闭');
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to save app-lock setting: %{public}s',
        failureMessage(error as Error));
      this.appLockSwitchOn = previous;
      this.error = '暂时无法保存应用锁设置，请重试。';
    } finally {
      this.isBusy = false;
    }
  }

  private async setAutoLockSeconds(seconds: number): Promise<void> {
    if (!this.appLockEnabled || seconds === this.autoLockSeconds || this.isBusy || this.isAuthenticating) {
      return;
    }
    const context = this.abilityContext();
    if (!context) {
      this.error = '暂时无法保存自动锁定设置，请重试。';
      return;
    }
    const previous = this.autoLockSeconds;
    this.isBusy = true;
    this.error = '';
    this.autoLockSeconds = seconds;
    try {
      await persistAppLockSettings(context, { enabled: this.appLockEnabled, timeoutSeconds: seconds });
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to save auto-lock timeout: %{public}s',
        failureMessage(error as Error));
      this.autoLockSeconds = previous;
      this.error = '暂时无法保存自动锁定设置，请重试。';
    } finally {
      this.isBusy = false;
    }
  }

  private autoLockSummary(): string {
    if (!this.appLockEnabled) {
      return '开启应用锁后生效';
    }
    if (this.autoLockSeconds === 0) {
      return '离开应用后立即重新验证';
    }
    if (this.autoLockSeconds < 60) {
      return `离开应用 ${this.autoLockSeconds} 秒后重新验证`;
    }
    return `离开应用 ${this.autoLockSeconds / 60} 分钟后重新验证`;
  }

  private backupStatusSummary(): string {
    if (this.lastBackupAt <= 0) {
      return '尚未导出过备份';
    }
    const date = new Date(this.lastBackupAt);
    const month = (date.getMonth() + 1).toString().padStart(2, '0');
    const day = date.getDate().toString().padStart(2, '0');
    const hour = date.getHours().toString().padStart(2, '0');
    const minute = date.getMinutes().toString().padStart(2, '0');
    return `上次导出：${date.getFullYear()}-${month}-${day} ${hour}:${minute}`;
  }

  private scrollToPendingHomeToken(): void {
    if (this.pendingScrollId.length === 0 || this.screen !== PageName.Home) {
      return;
    }
    const target = this.rows.find((row: CodeRow): boolean => row.id === this.pendingScrollId);
    if (target === undefined) {
      return;
    }
    this.pendingScrollId = '';
    this.pageScroller.scrollEdge(Edge.Bottom);
  }

  private startUpdates(): void {
    if (this.privacyWithdrawn || !this.isPageVisible || !this.isSecurityReady ||
      (this.appLockEnabled && this.isLocked)) {
      return;
    }
    this.tick();
    if (this.timerId < 0) {
      this.timerId = setInterval(() => this.tick(), 250);
    }
    if (!this.isLoaded) {
      this.requestAccounts();
    }
  }

  private stopUpdates(): void {
    this.revision++;
    this.rows = [];
    this.rowCache.clear();
    this.secretInput = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private async requestAccounts(): Promise<void> {
    if (this.privacyWithdrawn || this.isBusy || !this.isSecurityReady ||
      (this.appLockEnabled && this.isLocked)) {
      return;
    }
    this.isBusy = true;
    this.error = '';
    try {
      const accounts = await loadAccounts();
      if (this.appLockEnabled && this.isLocked) {
        return;
      }
      this.accountRecords = accounts;
      this.isLoaded = true;
      this.tick();
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to load accounts: %{public}s',
        failureMessage(error as Error));
      this.error = '暂时无法读取安全存储。请解锁设备后重试。';
    } finally {
      this.isBusy = false;
    }
  }

  private tick(): void {
    const time = Date.now();
    if (Math.floor(time / 1000) !== Math.floor(this.now / 1000)) {
      this.now = time;
    }
    if (this.isLoaded && this.isPageVisible && (this.screen === PageName.Home || this.screen === PageName.Library) && !this.isRefreshing &&
      this.accountRecords.some((record: StoredAccount) =>
        this.rowCache.get(record.id)?.step !== totpTimeStep(time, record.account.period))) {
      this.refreshRows(time);
    }
  }

  private async buildRow(record: StoredAccount, time: number): Promise<CodeRow> {
    const step = totpTimeStep(time, record.account.period);
    const cached = this.rowCache.get(record.id);
    if (cached !== undefined && cached.step === step) {
      return cached;
    }
    let code = '';
    try {
      code = await generateTotp(record.account, time, signHmac);
    } catch (error) {
      // A failed calculation must never be displayed as a usable code.
      hilog.error(0x0000, 'YoushuAuth', 'TOTP generation failed for token %{public}s: %{public}s',
        record.id, failureMessage(error as Error));
      code = '';
    }
    return {
      id: record.id,
      issuer: record.account.issuer,
      name: record.account.name,
      period: record.account.period,
      algorithm: record.account.algorithm,
      digits: record.account.digits,
      step,
      code
    };
  }

  private async refreshRows(time: number): Promise<void> {
    this.isRefreshing = true;
    const requestedRevision = this.revision;
    try {
      const rows = await Promise.all(
        this.accountRecords.map((record: StoredAccount) => this.buildRow(record, time))
      );
      if (this.isPageVisible && requestedRevision === this.revision) {
        this.rowCache.clear();
        for (const row of rows) {
          this.rowCache.set(row.id, row);
        }
        this.rows = rows;
      }
    } finally {
      this.isRefreshing = false;
    }
  }

  private visibleRows(): CodeRow[] {
    const term = this.searchText.trim().toLowerCase();
    return this.rows.filter((row: CodeRow) =>
      (row.issuer + ' ' + row.name).toLowerCase().includes(term));
  }

  private activeRowId(): string {
    const selected = this.rows.find((row: CodeRow): boolean => row.id === this.activeId);
    if (selected !== undefined) {
      return selected.id;
    }
    return this.rows.length > 0 ? this.rows[0].id : '';
  }

  private openTokenDetail(id: string): void {
    this.manageId = id;
    this.openScreen(PageName.TokenDetail);
  }

  private managedRows(): CodeRow[] {
    return this.rows.filter((row: CodeRow): boolean => row.id === this.manageId);
  }

  private gaugeSegments(row: CodeRow): boolean[] {
    const active = Math.ceil(secondsUntilNextStep(this.now, row.period) / row.period * 24);
    const segments: boolean[] = [];
    for (let index = 0; index < 24; index++) {
      segments.push(index < active);
    }
    return segments;
  }

  private openScreen(target: PageName): void {
    this.issuerInput = '';
    this.nameInput = '';
    this.secretInput = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    this.backupBytes = undefined;
    this.hasBackupFile = false;
    this.pendingAccounts = [];
    this.reviewLabels = [];
    this.reviewSkipped = 0;
    this.reviewNote = '';
    this.error = '';
    this.notice = '';
    this.pendingScrollId = '';
    this.screen = target;
    this.tick();
  }

  private goBack(): void {
    if (this.screen === PageName.Review) {
      this.openScreen(this.returnScreen);
    } else if (this.screen === PageName.BackupImport || this.screen === PageName.BackupExport) {
      this.openScreen(PageName.Settings);
    } else if (this.screen === PageName.Manual) {
      this.openScreen(PageName.AddMethod);
    } else if (this.screen === PageName.AddMethod) {
      this.openScreen(this.addMethodOrigin);
    } else if (this.screen === PageName.TokenDetail) {
      this.openScreen(PageName.Library);
    } else if (this.screen === PageName.Library) {
      this.openScreen(PageName.Home);
    } else {
      this.openScreen(PageName.Home);
    }
  }

  private showReview(accounts: TotpAccount[], backTo: PageName, skipped: number = 0, note: string = ''): void {
    this.pendingAccounts = accounts;
    this.returnScreen = backTo;
    this.reviewSkipped = skipped;
    this.reviewNote = note;
    this.reviewLabels = accounts.map((account: TotpAccount): string =>
      account.issuer.length > 0 ? `${account.issuer} · ${account.name}` : account.name);
    this.error = '';
    this.secretInput = '';
    this.screen = PageName.Review;
  }

  private handleScannedUri(value: string, backTo: PageName, migrationOnly: boolean): void {
    const uri = value.trim();
    if (/^otpauth-migration:/i.test(uri)) {
      const batch = parseGoogleMigration(uri, decodeUtf8);
      const note = batch.pages > 1 ?
        `第 ${batch.page}/${batch.pages} 张迁移二维码，请逐张扫描并确认导入。` : '';
      this.showReview(batch.accounts, backTo, batch.skipped, note);
      return;
    }
    if (migrationOnly) {
      throw new OtpInputError('请扫描 Google Authenticator 的迁移二维码。');
    }
    this.showReview([parseOtpAuthUri(uri)], backTo);
  }

  private async scanCode(backTo: PageName, migrationOnly: boolean): Promise<void> {
    const context = this.abilityContext();
    if (!context || this.isBusy) {
      return;
    }
    this.isBusy = true;
    this.notice = '';
    this.error = '';
    this.systemPickerActive = true;
    try {
      const result = await scanBarcode.startScanForResult(context, {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableAlbum: true,
        enableMultiMode: false
      });
      this.systemPickerActive = false;
      this.handleScannedUri(result.originalValue, backTo, migrationOnly);
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
        hilog.info(0x0000, 'YoushuAuth', 'Scanned code rejected: %{public}s', error.message);
      } else if ((error as BusinessError).code !== SCAN_CANCELLED_CODE) {
        this.error = migrationOnly ?
          '无法完成扫码，请重试或从相册选择迁移二维码。' : '无法完成扫码。你也可以手动输入设置密钥。';
        hilog.warn(0x0000, 'YoushuAuth', 'QR scan failed: %{public}s',
          failureMessage(error as Error));
      }
    } finally {
      this.systemPickerActive = false;
      this.isBusy = false;
    }
  }

  private async submitManual(): Promise<void> {
    const input = this.secretInput.trim();
    try {
      if (/^(otpauth|otpauth-migration|phonefactor):/i.test(input)) {
        this.handleScannedUri(input, PageName.AddMethod, false);
      } else {
        await this.saveAccounts([createManualTotpAccount(this.issuerInput, this.nameInput, input)]);
      }
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
        hilog.info(0x0000, 'YoushuAuth', 'Manual token rejected: %{public}s', error.message);
      } else {
        this.error = '无法读取设置密钥。';
        hilog.warn(0x0000, 'YoushuAuth', 'Manual token failed: %{public}s',
          failureMessage(error as Error));
      }
    }
  }

  private async setTheme(mode: ConfigurationConstant.ColorMode): Promise<void> {
    const context = this.abilityContext();
    if (!context || this.isBusy) {
      return;
    }
    this.isBusy = true;
    this.error = '';
    try {
      await persistColorMode(context, mode);
    } catch (error) {
      hilog.warn(0x0000, 'YoushuAuth', 'Theme persistence failed: %{public}s',
        failureMessage(error as Error));
      this.error = '暂时无法切换主题，请重试。';
    } finally {
      this.isBusy = false;
    }
  }

  private async openBackupExport(): Promise<void> {
    if (this.isBusy || this.isAuthenticating || !this.isLoaded || this.accountRecords.length === 0) {
      return;
    }
    this.error = '';
    this.notice = '';
    this.isAuthenticating = true;
    try {
      const result: DeviceAuthResult = await authenticateDevice('验证身份以导出备份');
      if (!result.success) {
        this.showToast(result.message);
        return;
      }
    } catch (error) {
      hilog.warn(0x0000, 'YoushuAuth', 'Backup export authentication failed: %{public}s',
        failureMessage(error as Error));
      this.showToast('暂时无法完成身份验证，请重试。');
      return;
    } finally {
      this.isAuthenticating = false;
    }
    this.openScreen(PageName.BackupExport);
  }

  private async chooseBackupFile(): Promise<void> {
    const context = this.abilityContext();
    if (!context || this.isBusy || !this.isLoaded) {
      return;
    }
    this.isBusy = true;
    this.error = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    this.backupBytes = undefined;
    this.hasBackupFile = false;
    this.systemPickerActive = true;
    try {
      this.backupBytes = await selectBackup(context);
      this.hasBackupFile = this.backupBytes !== undefined;
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
        hilog.info(0x0000, 'YoushuAuth', 'Backup file rejected: %{public}s', error.message);
      } else {
        this.error = '无法读取备份文件，请重新选择。';
        hilog.warn(0x0000, 'YoushuAuth', 'Backup file selection failed: %{public}s',
          failureMessage(error as Error));
      }
    } finally {
      this.systemPickerActive = false;
      this.isBusy = false;
    }
  }

  private async decryptSelectedBackup(): Promise<void> {
    const bytes = this.backupBytes;
    if (!bytes || this.backupPassword.length === 0 || this.isBusy || !this.isLoaded) {
      return;
    }
    const password = this.backupPassword;
    this.isBusy = true;
    this.error = '';
    this.backupPassword = '';
    try {
      const accounts = await decryptBackup(bytes, password);
      this.backupBytes = undefined;
      this.hasBackupFile = false;
      this.showReview(accounts, PageName.Settings);
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
        hilog.info(0x0000, 'YoushuAuth', 'Backup decryption rejected: %{public}s', error.message);
      } else {
        this.error = '无法读取备份中的令牌。';
        hilog.error(0x0000, 'YoushuAuth', 'Backup decryption failed: %{public}s',
          failureMessage(error as Error));
      }
    } finally {
      this.isBusy = false;
    }
  }

  private async exportAccounts(): Promise<void> {
    const context = this.abilityContext();
    if (!context || this.isBusy || !this.isLoaded || this.accountRecords.length === 0) {
      return;
    }
    if (this.backupPassword !== this.backupConfirmation) {
      this.error = '两次输入的密码不一致。';
      return;
    }
    if (this.backupPassword.trim().length < 12) {
      this.error = '请输入至少 12 个字符的备份密码。';
      return;
    }
    const password = this.backupPassword;
    this.isBusy = true;
    this.error = '';
    this.notice = '';
    this.backupPassword = '';
    this.backupConfirmation = '';
    try {
      const accounts = this.accountRecords.map((record: StoredAccount): TotpAccount => record.account);
      let saved = false;
      this.systemPickerActive = true;
      try {
        saved = await saveBackup(context, accounts, password);
      } finally {
        this.systemPickerActive = false;
      }
      if (saved) {
        const exportedAt = Date.now();
        let backupTimeRecorded = true;
        try {
          await persistLastBackupAt(context, exportedAt);
          this.lastBackupAt = exportedAt;
        } catch (error) {
          hilog.warn(0x0000, 'YoushuAuth', 'Failed to record backup export time: %{public}s',
            failureMessage(error as Error));
          backupTimeRecorded = false;
        }
        this.openScreen(PageName.Settings);
        this.notice = `已导出 ${accounts.length} 枚令牌。`;
        if (!backupTimeRecorded) {
          this.error = '备份已保存，但无法记录备份时间。';
        }
      }
    } catch (error) {
      if (error instanceof OtpInputError) {
        this.error = error.message;
        hilog.info(0x0000, 'YoushuAuth', 'Backup export rejected: %{public}s', error.message);
      } else {
        this.error = '无法保存备份，请检查文件保存位置后重试。';
        hilog.error(0x0000, 'YoushuAuth', 'Backup export failed: %{public}s',
          failureMessage(error as Error));
      }
    } finally {
      this.isBusy = false;
    }
  }

  private isDuplicate(account: TotpAccount): boolean {
    return this.accountRecords.some((record: StoredAccount) =>
      record.account.issuer === account.issuer && record.account.name === account.name &&
      record.account.secret === account.secret && record.account.period === account.period &&
      record.account.algorithm === account.algorithm && record.account.digits === account.digits);
  }

  private async saveAccounts(accounts: TotpAccount[]): Promise<void> {
    if (this.isBusy || !this.isLoaded || accounts.length === 0) {
      return;
    }
    const initialCount = this.accountRecords.length;
    this.isBusy = true;
    this.error = '';
    let added = 0;
    let duplicates = 0;
    let failed = false;
    let lastSavedId = '';
    try {
      for (const account of accounts) {
        if (this.isDuplicate(account)) {
          duplicates++;
        } else {
          const saved = await addAccount(account);
          this.accountRecords.push(saved);
          added++;
          lastSavedId = saved.id;
        }
      }
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to save token: %{public}s',
        failureMessage(error as Error));
      failed = true;
    } finally {
      this.isBusy = false;
    }

    this.revision++;
    if (failed) {
      this.error = `已保存 ${added} 枚令牌。安全存储写入中断，请解锁设备后重试。`;
      return;
    }
    this.searchText = '';
    const skipped = this.screen === PageName.Review ? this.reviewSkipped : 0;
    const destination = this.screen === PageName.Review && this.returnScreen === PageName.GoogleImport ?
      PageName.GoogleImport : PageName.Home;
    if (lastSavedId.length > 0) {
      this.activeId = lastSavedId;
    }
    this.openScreen(destination);
    if (lastSavedId.length > 0 && destination === PageName.Home) {
      this.pendingScrollId = lastSavedId;
    }
    let message = `已添加 ${added} 枚令牌`;
    if (duplicates > 0) {
      message += `，跳过 ${duplicates} 枚重复令牌`;
    }
    if (skipped > 0) {
      message += `，另有 ${skipped} 枚令牌无法导入`;
    }
    this.notice = message + '。';
    if (initialCount === 0 && added > 0) {
      this.notice += '建议前往设置导出加密备份，备份密码无法找回。';
    }
  }

  private async copyCode(id: string): Promise<void> {
    if (this.isBusy) {
      return;
    }
    const record = this.accountRecords.find((candidate: StoredAccount) => candidate.id === id);
    if (record === undefined) {
      return;
    }
    this.isBusy = true;
    this.error = '';
    this.notice = '';
    try {
      const time = Date.now();
      if (secondsUntilNextStep(time, record.account.period) < 2 && record.account.period > 1) {
        this.notice = '验证码即将刷新，请在下一轮复制。';
        return;
      }
      const row = await this.buildRow(record, time);
      if (row.code.length === 0 || row.step !== totpTimeStep(Date.now(), record.account.period)) {
        this.error = '当前验证码无法复制，请稍后重试。';
        return;
      }
      const autoClear = await copyToClipboard(row.code);
      this.getUIContext().getPromptAction().showToast({
        message: autoClear ? `已复制验证码，${CLIPBOARD_CLEAR_SECONDS} 秒后自动清除` : '已复制验证码',
        duration: 1800
      });
    } catch (error) {
      hilog.warn(0x0000, 'YoushuAuth', 'Copy verification code failed: %{public}s',
        failureMessage(error as Error));
      this.error = '复制失败，请手动输入验证码。';
    } finally {
      this.isBusy = false;
    }
  }

  private confirmDelete(row: CodeRow): void {
    this.getUIContext().showAlertDialog({
      title: '删除令牌',
      message: `确认删除「${row.name}」的本地密钥？请先确认你持有该服务的恢复码或其他验证方式。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => this.deleteRow(row.id) }
    });
  }

  private async deleteRow(id: string): Promise<void> {
    if (this.isBusy) {
      return;
    }
    this.isBusy = true;
    this.error = '';
    this.notice = '';
    try {
      await removeAccount(id);
      this.revision++;
      this.accountRecords = this.accountRecords.filter((record: StoredAccount) => record.id !== id);
      this.rows = this.rows.filter((row: CodeRow) => row.id !== id);
      this.rowCache.delete(id);
      if (this.activeId === id) {
        this.activeId = '';
      }
      this.openScreen(PageName.Library);
      this.notice = '令牌已删除。';
    } catch (error) {
      hilog.error(0x0000, 'YoushuAuth', 'Failed to delete token: %{public}s',
        failureMessage(error as Error));
      this.error = '暂时无法删除令牌，请重试。';
    } finally {
      this.isBusy = false;
    }
  }

  private async openPrivacyPolicy(): Promise<void> {
    const context = this.abilityContext();
    if (!context || this.isBusy) {
      return;
    }
    this.isBusy = true;
    this.error = '';
    try {
      if (canIUse('SystemCapability.AppGalleryService.PrivacyManager')) {
        const link = privacyManager.getAppPrivacyMgmtInfo().privacyInfo.find(
          (entry: privacyManager.AppPrivacyLink) =>
            entry.type === privacyManager.AppPrivacyLinkType.PRIVACY_STATEMENT_LINK);
        if (link?.url.startsWith('https://')) {
          await context.openLink(link.url, { appLinkingOnly: false });
          return;
        }
      }
      this.error = '此版本暂时无法查看华为托管的隐私声明。';
    } catch (error) {
      this.error = (error as BusinessError).code === PRIVACY_NOT_CONFIGURED_CODE ?
        '当前安装版本未启用华为隐私托管。' : '暂时无法打开华为托管的隐私声明，请稍后重试。';
      hilog.warn(0x0000, 'YoushuAuth', 'Privacy policy unavailable: %{public}s',
        failureMessage(error as Error));
    } finally {
      this.isBusy = false;
    }
  }

  private confirmPrivacyWithdrawal(): void {
    this.getUIContext().showAlertDialog({
      title: '撤回隐私同意',
      message: '撤回后应用将退出，本机令牌会保留。再次打开时，系统会重新提示阅读隐私声明。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '撤回同意', action: () => this.withdrawPrivacy() }
    });
  }

  private async withdrawPrivacy(): Promise<void> {
    if (this.isBusy || this.privacyWithdrawn) {
      return;
    }
    this.error = '';
    try {
      if (!canIUse('SystemCapability.AppGalleryService.PrivacyManager')) {
        this.error = '当前设备无法使用华为隐私管理服务。';
        return;
      }
      privacyManager.disableService();
    } catch (error) {
      this.error = (error as BusinessError).code === PRIVACY_NOT_CONFIGURED_CODE ?
        '当前安装版本未启用华为隐私托管。' : '暂时无法撤回隐私同意，请稍后重试。';
      hilog.warn(0x0000, 'YoushuAuth', 'Failed to withdraw privacy consent: %{public}s',
        failureMessage(error as Error));
      return;
    }

    this.privacyWithdrawn = true;
    this.stopUpdates();
    this.accountRecords = [];
    await this.closeAfterWithdrawal();
  }

  private async closeAfterWithdrawal(): Promise<void> {
    const context = this.abilityContext();
    try {
      await context?.terminateSelf();
    } catch (error) {
      hilog.warn(0x0000, 'YoushuAuth', 'Failed to close app after privacy withdrawal: %{public}s',
        failureMessage(error as Error));
      this.error = '暂时无法退出。你可以使用系统返回操作关闭应用。';
    }
  }

  @Builder
  private feedback() {
    if (this.error.length > 0) {
      Row({ space: 8 }) {
        Text('!')
          .fontFamily('monospace')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.danger'))
        Text(this.error)
          .fontSize(13)
          .lineHeight(20)
          .fontColor($r('app.color.danger'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 9, bottom: 9 })
      .backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.danger') })
      .borderRadius(12)
    }
    if (this.notice.length > 0) {
      Row({ space: 8 }) {
        Text('i')
          .fontFamily('monospace')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.accent_text'))
        Text(this.notice)
          .fontSize(13)
          .lineHeight(20)
          .fontColor($r('app.color.accent_text'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 9, bottom: 9 })
      .backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.accent') })
      .borderRadius(12)
    }
  }

  @Builder
  private pageHeader(title: string) {
    Row({ space: 10 }) {
      Button('返回')
        .buttonShape($r('app.color.accent_soft'), $r('app.color.accent_text'), 36)
        .enabled(!this.isBusy)
        .accessibilityText('返回')
        .onClick(() => this.goBack())
      Text(title)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
    }
    .width('100%')
  }

  @Builder
  private sectionLabel(title: string) {
    Text(title)
      .fontSize(11)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.muted'))
      .letterSpacing(1.3)
      .width('100%')
  }

  @Builder
  private codeDigitCell(digit: string, accent: boolean) {
    Row() {
      Text(digit)
        .fontFamily('monospace')
        .fontSize(32)
        .fontWeight(FontWeight.Medium)
        .fontColor(accent ? $r('app.color.accent_text') : $r('app.color.ink'))
    }
    .layoutWeight(1)
    .constraintSize({ minHeight: 58 })
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor($r('app.color.page_background'))
    .border({ width: 1, color: $r('app.color.border') })
    .borderRadius(10)
    .accessibilityLevel('no')
  }

  @Builder
  private focusPanel(row: CodeRow) {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Row() {
          Text((row.issuer || row.name).substring(0, 1).toUpperCase())
            .fontFamily('monospace')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_text'))
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.accent_soft'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius(11)

        Column({ space: 2 }) {
          Text(row.issuer || row.name)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (row.issuer.length > 0) {
            Text(row.name)
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Text('TOTP')
              .fontFamily('monospace')
              .fontSize(11)
              .fontColor($r('app.color.muted'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.rows.length > 1) {
          Text('当前')
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.accent_text'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .backgroundColor($r('app.color.accent_soft'))
            .borderRadius(6)
        }
      }
      .width('100%')

      if (row.step === totpTimeStep(this.now, row.period) && row.code.length > 0) {
        Row({ space: 12 }) {
          Row({ space: 4 }) {
            ForEach(row.code.slice(0, row.code.length / 2).split(''), (digit: string) => {
              this.codeDigitCell(digit, false)
            }, (digit: string, index: number): string => `left:${index}:${digit}`)
          }
          .layoutWeight(1)

          Row({ space: 4 }) {
            ForEach(row.code.slice(row.code.length / 2).split(''), (digit: string) => {
              this.codeDigitCell(digit, true)
            }, (digit: string, index: number): string => `right:${index}:${digit}`)
          }
          .layoutWeight(1)
        }
        .width('100%')
        .accessibilityGroup(true)
        .accessibilityLevel('yes')
        .accessibilityText(`验证码 ${row.code.split('').join(' ')}`)
      } else {
        Row() {
          Text('正在更新验证码…')
            .fontSize(13)
            .fontColor($r('app.color.muted'))
        }
        .width('100%')
        .height(58)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.page_background'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius(10)
      }

      Row({ space: 3 }) {
        ForEach(this.gaugeSegments(row), (active: boolean, index: number) => {
          Row()
            .layoutWeight(1)
            .height(6)
            .borderRadius(3)
            .backgroundColor(active ?
              (secondsUntilNextStep(this.now, row.period) <= 5 ?
                $r('app.color.danger') : $r('app.color.accent')) :
              $r('app.color.border'))
        }, (active: boolean, index: number): string => `${index}:${active}`)
      }
      .width('100%')

      Row({ space: 10 }) {
        Text(`TOTP · ${row.period} 秒周期`)
          .fontFamily('monospace')
          .fontSize(10)
          .fontColor($r('app.color.muted'))
          .letterSpacing(0.4)
          .layoutWeight(1)
        Text(`${secondsUntilNextStep(this.now, row.period)} 秒`)
          .fontFamily('monospace')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(secondsUntilNextStep(this.now, row.period) <= 5 ?
            $r('app.color.danger') : $r('app.color.accent_text'))
      }
      .width('100%')

      Button('复制验证码')
        .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
        .width('100%')
        .enabled(!this.isBusy && row.step === totpTimeStep(this.now, row.period) &&
          row.code.length > 0)
        .onClick(() => this.copyCode(row.id))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
  }

  @Builder
  private maskedTokenRow(row: CodeRow) {
    Button() {
      Row({ space: 10 }) {
        Row() {
          Text((row.issuer || row.name).substring(0, 1).toUpperCase())
            .fontFamily('monospace')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_text'))
        }
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.accent_soft'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius(9)

        Column({ space: 2 }) {
          Text(row.issuer || row.name)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (row.issuer.length > 0) {
            Text(row.name)
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Text('TOTP')
              .fontFamily('monospace')
              .fontSize(10)
              .fontColor($r('app.color.muted'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text('••• •••')
            .fontFamily('monospace')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
            .letterSpacing(1)
          Text('点按显示')
            .fontSize(10)
            .fontColor($r('app.color.accent_text'))
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
    }
    .type(ButtonType.Normal)
    .width('100%')
    .padding({ top: 10, bottom: 10, left: 14, right: 14 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(0)
    .enabled(!this.isBusy)
    .accessibilityText(row.issuer.length > 0 ?
      `${row.issuer}，${row.name}，验证码已隐藏` : `${row.name}，验证码已隐藏`)
    .accessibilityDescription('点按显示验证码')
    .onClick(() => { this.activeId = row.id; })
  }

  @Builder
  private onboardingScreen() {
    Column({ space: 16 }) {
      Row() {
        Image($r('app.media.start_icon'))
          .width(62)
          .height(62)
          .accessibilityLevel('no')
      }
      .width(92)
      .height(92)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .backgroundColor($r('app.color.accent_soft'))
      .border({ width: 1, color: $r('app.color.border') })
      .borderRadius(22)

      Column({ space: 4 }) {
        Text($r('app.string.app_name'))
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text('离线验证器')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Center)

      Text('动态验证码离线生成，密钥只保存在本机。\n启动时由系统验证指纹、面容或锁屏密码。\n无需注册账号，也不支持云同步。')
        .width('100%')
        .fontSize(14)
        .lineHeight('24vp')
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .maxFontScale(1.15)
        .constraintSize({ maxWidth: 340 })

      Column({ space: 6 }) {
        Text('重要提醒')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_text'))
          .textAlign(TextAlign.Center)
        Text('卸载或更换设备前，请先导出加密备份。\n备份密码无法找回。\n各服务的恢复码请另行保管。\n若设备与备份同时丢失，令牌将无法恢复。')
          .width('100%')
          .fontSize(13)
          .lineHeight('22vp')
          .fontColor($r('app.color.muted'))
          .textAlign(TextAlign.Center)
          .maxFontScale(1.15)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({ left: 8, right: 8, top: 12, bottom: 12 })
      .backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.border') })
      .borderRadius(16)

      Button(this.isBusy ? '正在准备…' : '开始使用')
        .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 46)
        .width(220)
        .enabled(!this.isBusy)
        .onClick(() => { this.finishOnboarding(); })

      if (this.lockMessage.length > 0) {
        Text(this.lockMessage)
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.danger'))
          .textAlign(TextAlign.Center)
          .constraintSize({ maxWidth: 320 })
      }
    }
    .width('100%')
    .flexGrow(1)
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 24, right: 24, bottom: 24 })
  }

  @Builder
  private lockScreen() {
    Column({ space: 12 }) {
      Row() {
        Image($r('app.media.start_icon'))
          .width(58)
          .height(58)
          .accessibilityLevel('no')
      }
      .width(86)
      .height(86)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .backgroundColor($r('app.color.accent_soft'))
      .border({ width: 1, color: $r('app.color.border') })
      .borderRadius(20)

      Text($r('app.string.app_name'))
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
      if (!this.isSecurityReady) {
        Text('正在准备应用…')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
      } else {
        Text('应用已锁定')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_text'))
        Text('使用系统指纹、面容或锁屏密码验证身份。\n验证通过后才能查看本机令牌。')
          .fontSize(14)
          .lineHeight('22vp')
          .fontColor($r('app.color.muted'))
          .textAlign(TextAlign.Center)
          .maxFontScale(1.15)
          .constraintSize({ maxWidth: 320 })
        Button(this.isAuthenticating ? '正在验证…' : '验证身份')
          .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 46)
          .width(220)
          .enabled(!this.isAuthenticating)
          .onClick(() => { this.requestUnlock(); })
        if (this.lockMessage.length > 0) {
          Text(this.lockMessage)
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.danger'))
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 320 })
        }
      }
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 24, right: 24, bottom: 40 })
  }

  @Builder
  private emptyHome() {
    Column({ space: 12 }) {
      Text('还没有令牌')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
      Text('添加令牌，离线生成验证码。\n密钥只保存在本机。')
        .fontSize(14)
        .lineHeight(22)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
      Button('添加令牌')
        .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 46)
        .width(220)
        .margin({ top: 8 })
        .fontSize(15)
        .enabled(!this.isBusy)
        .onClick(() => {
          this.addMethodOrigin = PageName.Home;
          this.openScreen(PageName.AddMethod);
        })
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    // 页头在顶部占重，底部多留空间，避免整组落点视觉偏下。
    .padding({ left: 16, right: 16, bottom: 88 })
  }

  @Builder
  private homeScreen() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      Row({ space: 10 }) {
        Row() {
          Image($r('app.media.start_icon'))
            .width(30)
            .height(30)
            .accessibilityLevel('no')
        }
        .width(42)
        .height(42)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.accent_soft'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius(11)

        Column({ space: 1 }) {
          Text($r('app.string.app_name'))
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('离线验证器')
            .fontFamily('monospace')
            .fontSize(10)
            .fontColor($r('app.color.muted'))
            .letterSpacing(0.8)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
      }
      .flexGrow(1)
      .flexShrink(0)
      .alignItems(VerticalAlign.Center)
      .margin({ right: 10 })

      Row({ space: 10 }) {
        if (this.rows.length > 0) {
          Button('令牌库')
            .buttonShape($r('app.color.accent_soft'), $r('app.color.accent_text'), 38)
            .enabled(this.isLoaded && !this.isBusy)
            .accessibilityText('打开令牌库管理')
            .onClick(() => this.openScreen(PageName.Library))
        }
        Button('设置')
          .buttonShape($r('app.color.accent_soft'), $r('app.color.accent_text'), 38)
          .enabled(!this.isBusy)
          .accessibilityText('设置')
          .onClick(() => this.openScreen(PageName.Settings))
      }
      .flexGrow(1)
      .flexShrink(0)
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')

    this.feedback()

    if (!this.isLoaded) {
      Row({ space: 8 }) {
        Text('正在读取安全存储…')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        if (!this.isBusy) {
          Button('重试')
            .buttonShape($r('app.color.accent_soft'), $r('app.color.accent_text'), 34)
            .onClick(() => this.requestAccounts())
        }
      }
      .width('100%')
    } else if (this.rows.length === 0) {
      if (this.accountRecords.length === 0) {
        this.emptyHome()
      } else {
        Text('正在准备验证码…')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
      }
    } else {
      Column() {
        ForEach(this.rows, (row: CodeRow, index: number) => {
          Column() {
            if (index > 0) {
              Divider().color($r('app.color.border')).margin({ left: 14, right: 14 })
            }
            if (row.id === this.activeRowId()) {
              this.focusPanel(row)
            } else {
              this.maskedTokenRow(row)
            }
          }
          .width('100%')
        }, (row: CodeRow): string => row.id === this.activeRowId() ?
          `${row.id}:${row.step}:${row.code}` : `${row.id}:hidden`)
      }
      .width('100%')
      .backgroundColor($r('app.color.surface'))
      .border({ width: 1, color: $r('app.color.border') })
      .borderRadius(16)
      .onAreaChange((_oldValue: Area, _newValue: Area) => {
        this.scrollToPendingHomeToken();
      })
    }
  }

  @Builder
  private tokenRow(row: CodeRow) {
    Button() {
      Row({ space: 10 }) {
        Row() {
          Text((row.issuer || row.name).substring(0, 1).toUpperCase())
            .fontFamily('monospace')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_text'))
        }
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.accent_soft'))
        .borderRadius(9)
        .border({ width: 1, color: $r('app.color.border') })

        Column({ space: 2 }) {
          Text(row.issuer || row.name)
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (row.issuer.length > 0) {
            Text(row.name)
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          } else {
            Text('TOTP')
              .fontFamily('monospace')
              .fontSize(10)
              .fontColor($r('app.color.muted'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(`${row.period}s`)
          .fontFamily('monospace')
          .fontSize(10)
          .fontColor($r('app.color.muted'))

        Text('›')
          .fontSize(20)
          .fontColor($r('app.color.muted'))
      }
      .width('100%')
    }
    .type(ButtonType.Normal)
    .width('100%')
    .padding({ top: 9, bottom: 9, left: 0, right: 0 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(8)
    .onClick(() => this.openTokenDetail(row.id))
    .accessibilityText(`管理令牌 ${row.issuer || row.name}`)
  }

  @Builder
  private libraryScreen() {
    this.pageHeader('令牌库')
    Row({ space: 8 }) {
      Search({ placeholder: '搜索服务商或名称', value: this.searchText })
        .layoutWeight(1)
        .height(42)
        .backgroundColor($r('app.color.surface'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius(11)
        .fontColor($r('app.color.ink'))
        .placeholderColor($r('app.color.muted'))
        .textFont({ size: 14 })
        .accessibilityText('搜索服务商或名称')
        .id('tokenSearch')
        .responseRegion({ x: 0, y: -3, width: '100%', height: 48 })
        .onChange((value: string) => this.searchText = value)
      Button('添加')
        .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 42)
        .enabled(this.isLoaded && !this.isBusy)
        .accessibilityText('添加令牌')
        .onClick(() => {
          this.addMethodOrigin = PageName.Library;
          this.openScreen(PageName.AddMethod);
        })
    }
    .width('100%')

    this.feedback()

    if (!this.isLoaded) {
      Text('正在读取安全存储…')
        .fontSize(14)
        .fontColor($r('app.color.muted'))
    } else if (this.rows.length === 0) {
      Text('令牌库为空。')
        .fontSize(14)
        .fontColor($r('app.color.muted'))
    } else {
      this.sectionLabel('全部令牌')
      if (this.visibleRows().length === 0) {
        Text('没有匹配的令牌。')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
      }
      if (this.visibleRows().length > 0) {
        Column() {
          ForEach(this.visibleRows(), (row: CodeRow, index: number) => {
            Column() {
              this.tokenRow(row)
              if (index < this.visibleRows().length - 1) {
                Divider().color($r('app.color.border')).margin({ left: 44 })
              }
            }
            .width('100%')
          }, (row: CodeRow): string => row.id)
        }
        .cardShape()
      }
    }
  }

  @Builder
  private detailRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text(value)
        .fontFamily('monospace')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
    }
    .width('100%')
  }

  @Builder
  private tokenDetailScreen() {
    this.pageHeader('令牌详情')
    this.feedback()
    ForEach(this.managedRows(), (row: CodeRow) => {
      Column({ space: 12 }) {
        Column({ space: 12 }) {
          Row({ space: 10 }) {
            Row() {
              Text((row.issuer || row.name).substring(0, 1).toUpperCase())
                .fontFamily('monospace')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.accent_text'))
            }
            .width(40)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .alignItems(VerticalAlign.Center)
            .backgroundColor($r('app.color.accent_soft'))
            .border({ width: 1, color: $r('app.color.border') })
            .borderRadius(11)

            Column({ space: 2 }) {
              Text(row.issuer || row.name)
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (row.issuer.length > 0) {
                Text(row.name)
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              } else {
                Text('TOTP')
                  .fontFamily('monospace')
                  .fontSize(11)
                  .fontColor($r('app.color.muted'))
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          Divider().color($r('app.color.border'))

          this.detailRow('类型', 'TOTP')
          this.detailRow('算法', row.algorithm)
          this.detailRow('验证码位数', `${row.digits} 位`)
          this.detailRow('刷新周期', `${row.period} 秒`)
        }
        .alignItems(HorizontalAlign.Start)
        .cardShape()

        Text('删除后将从本机安全存储中移除该令牌的密钥，服务端账户不受影响。请确认你仍持有恢复码或其他验证方式。')
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.muted'))

        Button('删除令牌')
          .buttonShape($r('app.color.surface'), $r('app.color.danger'), 44)
          .border({ width: 1, color: $r('app.color.danger') })
          .width('100%')
          .enabled(!this.isBusy)
          .onClick(() => { this.confirmDelete(row); })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }, (row: CodeRow): string => row.id)

    if (this.managedRows().length === 0) {
      Text('令牌不存在或已被删除。')
        .fontSize(14)
        .fontColor($r('app.color.muted'))
    }
  }

  @Builder
  private settingsRow(title: string, subtitle: string, enabled: boolean, action: () => void) {
    Button() {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text(subtitle)
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('›')
          .fontSize(20)
          .fontColor($r('app.color.muted'))
      }
      .width('100%')
    }
    .type(ButtonType.Normal)
    .width('100%')
    .constraintSize({ minHeight: 46 })
    .padding({ top: 5, bottom: 5, left: 0, right: 0 })
    .backgroundColor($r('app.color.surface'))
    .borderRadius(8)
    .opacity(enabled && !this.isBusy ? 1 : 0.45)
    .enabled(enabled && !this.isBusy)
    .accessibilityText(title)
    .accessibilityDescription(subtitle)
    .onClick(action)
  }

  @Builder
  private methodCard(tag: string, title: string, subtitle: string, action: () => void) {
    Button() {
      Row({ space: 12 }) {
        Row() {
          Text(tag)
            .fontFamily('monospace')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_text'))
            .letterSpacing(0.6)
        }
        .width(42)
        .height(42)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .backgroundColor($r('app.color.accent_soft'))
        .border({ width: 1, color: $r('app.color.border') })
        .borderRadius(11)

        Column({ space: 3 }) {
          Text(title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(subtitle)
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(20)
          .fontColor($r('app.color.muted'))
      }
      .width('100%')
    }
    .type(ButtonType.Normal)
    .width('100%')
    .padding({ top: 12, bottom: 12, left: 14, right: 12 })
    .backgroundColor($r('app.color.surface'))
    .border({ width: 1, color: $r('app.color.border') })
    .borderRadius(16)
    .opacity(this.isLoaded && !this.isBusy ? 1 : 0.45)
    .enabled(this.isLoaded && !this.isBusy)
    .accessibilityText(title)
    .accessibilityDescription(subtitle)
    .onClick(action)
  }

  @Builder
  private addMethodScreen() {
    this.pageHeader('添加令牌')
    this.feedback()
    Column({ space: 16 }) {
      Column({ space: 10 }) {
        this.methodCard('QR', '扫描二维码', '用相机扫描验证器二维码，或从相册选择',
          () => { this.scanCode(PageName.AddMethod, false); })
        this.methodCard('KEY', '手动输入密钥', '输入 Base32 密钥或 otpauth 链接',
          () => { this.openScreen(PageName.Manual); })
        this.methodCard('GA', 'Google Authenticator 迁移', '扫描迁移二维码批量导入 TOTP 令牌',
          () => { this.openScreen(PageName.GoogleImport); })
      }
      .width('100%')

      Text('不使用网络，不支持 HOTP、推送批准或无密码登录。')
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    // 页头在顶部占重，底部多留白，让选择卡落在整屏视觉中心。
    .padding({ bottom: 64 })
  }

  @Builder
  private settingsScreen() {
    this.pageHeader('设置')
    this.feedback()

    this.sectionLabel('外观')
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text('界面外观')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text(this.appearance === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
            '当前使用深色界面' : '当前使用浅色界面')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text(this.appearance === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ? 'DARK' : 'LIGHT')
          .fontFamily('monospace')
          .fontSize(10)
          .fontColor($r('app.color.muted'))
          .letterSpacing(0.8)
      }
      .width('100%')

      Row({ space: 8 }) {
        Button('浅色')
          .layoutWeight(1)
          .type(ButtonType.Normal)
          .height(42)
          .responseRegion({ x: 0, y: -3, width: '100%', height: 48 })
          .borderRadius(10)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(this.appearance === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
            $r('app.color.page_background') : $r('app.color.primary_button'))
          .fontColor(this.appearance === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
            $r('app.color.ink') : $r('app.color.on_accent'))
          .enabled(!this.isBusy)
          .onClick(() => { this.setTheme(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT); })
        Button('深色')
          .layoutWeight(1)
          .type(ButtonType.Normal)
          .height(42)
          .responseRegion({ x: 0, y: -3, width: '100%', height: 48 })
          .borderRadius(10)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(this.appearance === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
            $r('app.color.primary_button') : $r('app.color.page_background'))
          .fontColor(this.appearance === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ?
            $r('app.color.on_accent') : $r('app.color.ink'))
          .enabled(!this.isBusy)
          .onClick(() => { this.setTheme(ConfigurationConstant.ColorMode.COLOR_MODE_DARK); })
      }
      .width('100%')
    }
    .cardShape()

    this.sectionLabel('访问保护')
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text('应用锁')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text('启动或自动锁定后验证身份')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appLockSwitchOn })
          .selectedColor($r('app.color.primary_button'))
          .switchPointColor($r('app.color.on_accent'))
          .margin({ left: 0, right: 0 })
          .responseRegion({ x: -6, y: -14, width: 48, height: 48 })
          .enabled(this.isSecurityReady && !this.isBusy && !this.isAuthenticating)
          .accessibilityText('应用锁')
          .onChange((isOn: boolean) => { this.changeAppLock(isOn); })
      }
      .width('100%')

      Divider().color($r('app.color.border'))

      Column({ space: 10 }) {
        Column({ space: 2 }) {
          Text('自动锁定')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text(this.autoLockSummary())
            .fontSize(12)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)

        Row({ space: 6 }) {
          ForEach(AUTO_LOCK_OPTIONS, (option: AutoLockOption) => {
            Button(option.label)
              .layoutWeight(1)
              .type(ButtonType.Normal)
              .height(38)
              .responseRegion({ x: 0, y: -5, width: '100%', height: 48 })
              .borderRadius(10)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .padding({ left: 4, right: 4 })
              .backgroundColor(this.autoLockSeconds === option.seconds ?
                $r('app.color.primary_button') : $r('app.color.page_background'))
              .fontColor(this.autoLockSeconds === option.seconds ?
                $r('app.color.on_accent') : $r('app.color.ink'))
              .enabled(this.appLockEnabled && !this.isBusy && !this.isAuthenticating)
              .onClick(() => { this.setAutoLockSeconds(option.seconds); })
          }, (option: AutoLockOption): string => `${option.seconds}`)
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .opacity(this.appLockEnabled ? 1 : 0.45)
    }
    .cardShape()

    this.sectionLabel('数据')
    Column() {
      this.settingsRow('导入本地备份', '选择 .ys2fa 加密备份恢复令牌', this.isLoaded,
        () => { this.openScreen(PageName.BackupImport); })
      Divider().color($r('app.color.border'))
      this.settingsRow('导出本地备份', this.backupStatusSummary(),
        this.isLoaded && this.accountRecords.length > 0 && !this.isAuthenticating,
        () => { this.openBackupExport(); })
    }
    .cardShape()

    this.sectionLabel('隐私与安全')
    Column() {
      this.settingsRow('隐私政策', '查看华为托管的隐私声明', true, () => { this.openPrivacyPolicy(); })
      Divider().color($r('app.color.border'))
      this.settingsRow('撤回隐私同意', '撤回后退出应用，本机令牌会保留', true,
        () => { this.confirmPrivacyWithdrawal(); })
    }
    .cardShape()
  }

  @Builder
  private googleScreen() {
    this.pageHeader('Google 迁移')
    Column({ space: 8 }) {
      Text('在旧版 Google Authenticator 中选择「转移账号」→「导出账号」，选中账户并生成二维码。')
        .fontSize(15)
        .lineHeight(22)
        .fontColor($r('app.color.ink'))
      Text('多张二维码请逐张扫描确认。仅支持基于时间的 TOTP 令牌。')
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.muted'))
    }
    .alignItems(HorizontalAlign.Start)
    .cardShape()
    this.feedback()
    Button('扫描迁移二维码')
      .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
      .width('100%')
      .enabled(!this.isBusy)
      .onClick(() => this.scanCode(PageName.GoogleImport, true))
    Button('完成，返回首页')
      .buttonShape($r('app.color.accent_soft'), $r('app.color.accent_text'), 44)
      .width('100%')
      .enabled(!this.isBusy)
      .onClick(() => {
        const active = this.activeId;
        this.openScreen(PageName.Home);
        if (active.length > 0) {
          this.pendingScrollId = active;
        }
      })
  }

  @Builder
  private backupScreen(exporting: boolean) {
    this.pageHeader(exporting ? '导出备份' : '导入备份')
    Column({ space: 8 }) {
      Text(exporting ? '备份包含所有令牌的设置密钥。请设置至少 12 个字符的密码并妥善保管，恢复时需要此密码。' :
        this.hasBackupFile ? '已选择备份文件。请输入导出时设置的密码。' :
          '选择通过本应用导出的 .ys2fa 文件。输入原备份密码后，可核对令牌并确认导入。')
        .fontSize(15)
        .lineHeight(22)
        .fontColor($r('app.color.ink'))
      if (!exporting) {
        Button(this.hasBackupFile ? '重新选择文件' : '选择备份文件')
          .buttonShape($r('app.color.accent_soft'), $r('app.color.accent_text'), 42)
          .width('100%')
          .enabled(!this.isBusy)
          .onClick(() => this.chooseBackupFile())
      }
      if (exporting || this.hasBackupFile) {
        TextInput({ placeholder: '备份密码', text: this.backupPassword })
          .inputShape()
          .type(InputType.Password)
          .id('backupPassword')
          .maxLength(128)
          .accessibilityText('备份密码')
          .enabled(!this.isBusy)
          .onChange((value: string) => this.backupPassword = value)
      }
      if (exporting) {
        TextInput({ placeholder: '再次输入密码', text: this.backupConfirmation })
          .inputShape()
          .type(InputType.Password)
          .maxLength(128)
          .accessibilityText('再次输入密码')
          .enabled(!this.isBusy)
          .onChange((value: string) => this.backupConfirmation = value)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .cardShape()
    this.feedback()
    if (exporting || this.hasBackupFile) {
      Button(exporting ? '选择保存位置' : '解密并继续')
        .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
        .width('100%')
        .enabled(!this.isBusy && this.backupPassword.length > 0 &&
          (!exporting || this.backupConfirmation.length > 0))
        .onClick(() => {
          if (exporting) {
            this.exportAccounts();
          } else {
            this.decryptSelectedBackup();
          }
        })
    }
  }

  @Builder
  private manualScreen() {
    this.pageHeader('手动添加')
    Column({ space: 8 }) {
      Text('服务商（选填）')
        .fontSize(13)
        .fontColor($r('app.color.ink'))
      TextInput({ placeholder: '例如 Google 或 Microsoft', text: this.issuerInput })
        .inputShape()
        .id('manualIssuer')
        .maxLength(60)
        .accessibilityText('服务商，可选')
        .onChange((value: string) => this.issuerInput = value)
      Text('账户名称')
        .fontSize(13)
        .fontColor($r('app.color.ink'))
      TextInput({ placeholder: '邮箱或便于识别的名称', text: this.nameInput })
        .inputShape()
        .id('manualName')
        .maxLength(80)
        .accessibilityText('账户名称')
        .onChange((value: string) => this.nameInput = value)
      Text('设置密钥或设置链接')
        .fontSize(13)
        .fontColor($r('app.color.ink'))
      TextInput({ placeholder: 'Base32 密钥或 otpauth 链接', text: this.secretInput })
        .type(InputType.Password)
        .inputShape()
        .id('manualSecret')
        .maxLength(16384)
        .accessibilityText('设置密钥或设置链接')
        .onChange((value: string) => this.secretInput = value)
    }
    .alignItems(HorizontalAlign.Start)
    .cardShape()
    Text('手动输入密钥时使用 6 位验证码、每 30 秒刷新；设置链接会自动读取参数。')
      .fontSize(12)
      .lineHeight(18)
      .fontColor($r('app.color.muted'))
    this.feedback()
    Button(this.isBusy ? '正在保存…' : '继续')
      .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
      .width('100%')
      .enabled(!this.isBusy && this.isLoaded && this.secretInput.trim().length > 0)
      .onClick(() => { this.submitManual(); })
  }

  @Builder
  private reviewScreen() {
    this.pageHeader('确认导入')
    if (this.reviewNote.length > 0) {
      Text(this.reviewNote)
        .fontSize(14)
        .fontColor($r('app.color.muted'))
    }
    if (this.reviewSkipped > 0) {
      Text(`${this.reviewSkipped} 枚令牌无法导入，可能使用计数器验证码或不支持的参数。`)
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.muted'))
    }
    if (this.reviewLabels.length > 0) {
      Column({ space: 8 }) {
        ForEach(this.reviewLabels, (accountLabel: string, index: number) => {
          Column({ space: 8 }) {
            if (index > 0) {
              Divider().color($r('app.color.border'))
            }
            Text(accountLabel)
              .width('100%')
              .fontSize(15)
              .fontColor($r('app.color.ink'))
          }
          .width('100%')
        }, (accountLabel: string, index: number): string => `${index}:${accountLabel}`)
      }
      .cardShape()
    }
    this.feedback()
    if (this.reviewLabels.length > 0) {
      Button(this.isBusy ? '正在保存…' : `导入 ${this.reviewLabels.length} 枚令牌`)
        .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
        .width('100%')
        .enabled(!this.isBusy)
        .onClick(() => { this.saveAccounts(this.pendingAccounts); })
    }
  }

  build() {
    Scroll(this.pageScroller) {
      Column({ space: 12 }) {
        if (this.privacyWithdrawn) {
          Text('隐私同意已撤回')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          this.feedback()
          Button('退出应用')
            .buttonShape($r('app.color.primary_button'), $r('app.color.on_accent'), 44)
            .width('100%')
            .onClick(() => this.closeAfterWithdrawal())
        } else if (!this.isSecurityReady) {
          this.lockScreen()
        } else if (!this.isOnboardingComplete) {
          this.onboardingScreen()
        } else if (this.appLockEnabled && this.isLocked) {
          this.lockScreen()
        } else if (this.screen === PageName.Home) {
          this.homeScreen()
        } else if (this.screen === PageName.Library) {
          this.libraryScreen()
        } else if (this.screen === PageName.TokenDetail) {
          this.tokenDetailScreen()
        } else if (this.screen === PageName.AddMethod) {
          this.addMethodScreen()
        } else if (this.screen === PageName.Settings) {
          this.settingsScreen()
        } else if (this.screen === PageName.GoogleImport) {
          this.googleScreen()
        } else if (this.screen === PageName.BackupImport || this.screen === PageName.BackupExport) {
          this.backupScreen(this.screen === PageName.BackupExport)
        } else if (this.screen === PageName.Manual) {
          this.manualScreen()
        } else if (this.screen === PageName.Review) {
          this.reviewScreen()
        }
      }
      .padding({ left: 16, right: 16, top: 16, bottom: 24 })
      .width('100%')
      .constraintSize({ maxWidth: 600, minHeight: '100%' })
      .alignItems(HorizontalAlign.Start)
    }
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_background'))
  }
}

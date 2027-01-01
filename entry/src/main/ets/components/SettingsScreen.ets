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

@Styles
function settingsCard() {
  .width('100%')
  .padding(14)
  .backgroundColor($r('app.color.surface'))
  .border({ width: 1, color: $r('app.color.border') })
  .borderRadius(16)
}

@Component
export struct SettingsScreen {
  @Prop isDark: boolean = false;
  @Prop appLockEnabled: boolean = true;
  @Prop appLockSwitchOn: boolean = true;
  @Prop autoLockSeconds: number = 30;
  @Prop isSecurityReady: boolean = false;
  @Prop isBusy: boolean = false;
  @Prop isAuthenticating: boolean = false;
  @Prop isLoaded: boolean = false;
  @Prop hasAccounts: boolean = false;
  @Prop lastBackupAt: number = 0;
  @Prop error: string = '';
  @Prop notice: string = '';

  onBack: () => void = () => {};
  onSetTheme: (dark: boolean) => void = () => {};
  onChangeAppLock: (enabled: boolean) => void = () => {};
  onSetAutoLockSeconds: (seconds: number) => void = () => {};
  onOpenBackupImport: () => void = () => {};
  onOpenBackupExport: () => void = () => {};
  onOpenPrivacyPolicy: () => void = () => {};
  onConfirmPrivacyWithdrawal: () => void = () => {};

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
        .type(ButtonType.Normal)
        .borderRadius(10)
        .height(36)
        .backgroundColor($r('app.color.accent_soft'))
        .fontColor($r('app.color.accent_text'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .padding({ left: 14, right: 14 })
        .responseRegion({ x: 0, y: -6, width: '100%', height: 48 })
        .enabled(!this.isBusy)
        .accessibilityText('返回')
        .onClick(() => this.onBack())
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

  build() {
    Column({ space: 12 }) {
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
            Text(this.isDark ? '当前使用深色界面' : '当前使用浅色界面')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text(this.isDark ? 'DARK' : 'LIGHT')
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
            .backgroundColor(this.isDark ? $r('app.color.page_background') : $r('app.color.primary_button'))
            .fontColor(this.isDark ? $r('app.color.ink') : $r('app.color.on_accent'))
            .enabled(!this.isBusy)
            .onClick(() => { this.onSetTheme(false); })
          Button('深色')
            .layoutWeight(1)
            .type(ButtonType.Normal)
            .height(42)
            .responseRegion({ x: 0, y: -3, width: '100%', height: 48 })
            .borderRadius(10)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(this.isDark ? $r('app.color.primary_button') : $r('app.color.page_background'))
            .fontColor(this.isDark ? $r('app.color.on_accent') : $r('app.color.ink'))
            .enabled(!this.isBusy)
            .onClick(() => { this.onSetTheme(true); })
        }
        .width('100%')
      }
      .settingsCard()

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
            .onChange((isOn: boolean) => { this.onChangeAppLock(isOn); })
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
                .onClick(() => { this.onSetAutoLockSeconds(option.seconds); })
            }, (option: AutoLockOption): string => `${option.seconds}`)
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .opacity(this.appLockEnabled ? 1 : 0.45)
      }
      .settingsCard()

      this.sectionLabel('数据')
      Column() {
        this.settingsRow('导入本地备份', '选择 .ys2fa 加密备份恢复令牌', this.isLoaded,
          () => { this.onOpenBackupImport(); })
        Divider().color($r('app.color.border'))
        this.settingsRow('导出本地备份', this.backupStatusSummary(),
          this.isLoaded && this.hasAccounts && !this.isAuthenticating,
          () => { this.onOpenBackupExport(); })
      }
      .settingsCard()

      this.sectionLabel('隐私与安全')
      Column() {
        this.settingsRow('隐私政策', '查看华为托管的隐私声明', true, () => { this.onOpenPrivacyPolicy(); })
        Divider().color($r('app.color.border'))
        this.settingsRow('撤回隐私同意', '撤回后退出应用，本机令牌会保留', true,
          () => { this.onConfirmPrivacyWithdrawal(); })
      }
      .settingsCard()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

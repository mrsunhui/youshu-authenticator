@Component
export struct OnboardingScreen {
  @Prop isBusy: boolean = false;
  @Prop statusMessage: string = '';

  onStart: () => void = () => {};

  build() {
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
        .type(ButtonType.Normal)
        .borderRadius(10)
        .height(46)
        .backgroundColor($r('app.color.primary_button'))
        .fontColor($r('app.color.on_accent'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .padding({ left: 14, right: 14 })
        .responseRegion({ x: 0, y: -1, width: '100%', height: 48 })
        .width(220)
        .enabled(!this.isBusy)
        .onClick(() => { this.onStart(); })

      if (this.statusMessage.length > 0) {
        Text(this.statusMessage)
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
}

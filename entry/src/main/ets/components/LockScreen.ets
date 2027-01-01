@Component
export struct LockScreen {
  @Prop isSecurityReady: boolean = false;
  @Prop isAuthenticating: boolean = false;
  @Prop statusMessage: string = '';

  onAuthenticate: () => void = () => {};

  build() {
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
          .enabled(!this.isAuthenticating)
          .onClick(() => { this.onAuthenticate(); })
        if (this.statusMessage.length > 0) {
          Text(this.statusMessage)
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
}

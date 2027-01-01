@Component
export struct PageHeader {
  @Prop title: string = '';
  @Prop isBusy: boolean = false;

  onBack: () => void = () => {};

  build() {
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
      Text(this.title)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
    }
    .width('100%')
  }
}

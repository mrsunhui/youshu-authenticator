@Component
export struct SectionLabel {
  @Prop title: string = '';

  build() {
    Text(this.title)
      .fontSize(11)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.muted'))
      .letterSpacing(1.3)
      .width('100%')
  }
}

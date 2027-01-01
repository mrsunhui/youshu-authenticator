@Component
export struct FeedbackBanner {
  @Prop error: string = '';
  @Prop notice: string = '';

  build() {
    Column({ space: 12 }) {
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
    .width('100%')
  }
}

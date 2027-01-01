@Entry
@Component
struct Index {
  build() {
    Column() {
      Text('有数令牌 UI 自动化测试')
        .fontSize(20)
        .fontColor('#1D2B28')
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor('#F5F6F0')
  }
}

// 测试桩页面（TestAbility loadContent 需要）。
@Entry
@Component
struct TestIndex {
  @State message: string = 'AegisHarmony core tests running...';

  build() {
    Column() {
      Text(this.message)
        .fontSize(20)
        .margin({ top: 24 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}

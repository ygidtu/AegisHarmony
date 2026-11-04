/**
 * 二级页面顶栏：返回胶囊 + 标题 + 右侧留白。
 *
 * 收敛前有五种写法：BackupSettings 用 `Text('‹')`（26 号字），其余四处用
 * `Button('返回')` 胶囊，字号与圆角各写各的。同一个 App 的返回控件出现两种
 * 长相，用户能直接看见，所以这里统一为胶囊形态。
 */
import { Rad, H, Sp } from './Tokens';

@Component
export struct TopBar {
  @Prop pageTitle: ResourceStr = '';
  /** 返回动作由页面决定：多数是 router.back()，少数需要先落盘 */
  onBack: () => void = (): void => {};
  /** 右侧尾部内容（如分组管理页的「+ 新建」）；不传则不渲染 */
  @BuilderParam tail: () => void = this.noTail;

  @Builder
  noTail() {
  }

  build() {
    Row({ space: Sp.SM }) {
      Button($r('app.string.back'))
        .fontSize(13)
        .height(H.CHIP_LG)
        .padding({ left: Sp.MD, right: Sp.MD })
        .backgroundColor($r('app.color.card_background'))
        .fontColor($r('app.color.accent'))
        .borderRadius(Rad.PILL)
        .borderWidth(1)
        .borderColor($r('app.color.divider'))
        .onClick(() => {
          this.onBack();
        })
      Text(this.pageTitle)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Blank()
      this.tail()
    }
    .width('100%')
  }
}

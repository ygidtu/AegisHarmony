/**
 * 设计令牌：间距与圆角。
 *
 * 收敛前各页面的取值是 14/16/18/20（padding）与 10/12/16（radius）——四档间距
 * 之间没有语义差别，只是各页面各写各的。这里按 4pt 阶梯收敛成五档，并给出
 * 语义映射，让「行内 / 卡片 / 对话框」三种容器有确定的取值来源。
 *
 * 用法：`.padding(Sp.LG)`、`.padding({ left: Sp.LG, right: Sp.LG })`。
 * 不要在这里加「某个页面专用」的数值——令牌表一旦有例外就失效了。
 */

/** 间距：4pt 阶梯 */
export class Sp {
  static readonly XS: number = 4;
  static readonly SM: number = 8;
  static readonly MD: number = 12;
  static readonly LG: number = 16;
  static readonly XL: number = 20;
}

/** 圆角：按容器语义取值，不按像素记忆 */
export class Rad {
  /** 小标签（剩余秒数这类微元素） */
  static readonly TAG: number = 8;
  /** 输入框、次级按钮 */
  static readonly INPUT: number = 10;
  /** 列表行、图标块 */
  static readonly ROW: number = 12;
  /** 卡片、标签块 */
  static readonly CARD: number = 16;
  /** 对话框：比卡片更圆，观感更轻 */
  static readonly DIALOG: number = 20;
  /**
   * 胶囊：不能写具体半径。胶囊的语义是「圆角 = 高度的一半」，
   * 写死 15 只在高度 30 时成立；给一个超过任何控件高度的值，
   * 系统会裁到半高，高度怎么改都还是胶囊。
   */
  static readonly PILL: number = 999;
}

/** 控件高度：列表工具条与顶栏复用同一套，避免 28/30/32 三档混用 */
export class H {
  static readonly CHIP_SM: number = 28;
  static readonly CHIP: number = 30;
  static readonly CHIP_LG: number = 32;
  /** 输入框与主按钮 */
  static readonly FIELD: number = 42;
}
